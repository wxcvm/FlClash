param([Parameter(Mandatory=$true)][string]$TransactionId)
$ErrorActionPreference = 'Stop'

function Get-ContainedPath([string]$Root, [string]$Relative) {
    if ([IO.Path]::IsPathRooted($Relative)) { throw 'Rooted transaction entry' }
    $base = [IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
    $path = [IO.Path]::GetFullPath((Join-Path $base $Relative))
    if (!$path.StartsWith($base, [StringComparison]::OrdinalIgnoreCase)) { throw 'Transaction entry escaped root' }
    return $path
}

function Assert-OrdinaryPath([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force
    while ($null -ne $item) {
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Reparse point in update path' }
        $parent = Split-Path -Path $item.FullName -Parent
        if (!$parent -or $parent -eq $item.FullName) { break }
        $item = Get-Item -LiteralPath $parent -Force
    }
}

function Write-UpdateStatus([string]$Root, [string]$State, [string]$Phase='') {
    $path = Join-Path $Root 'status.json'
    $tmp = Join-Path $Root 'status.tmp'
    $json = @{state=$State; phase=$Phase; timestamp=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()} | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($tmp,$json,(New-Object Text.UTF8Encoding($false)))
    if (Test-Path -LiteralPath $path) { [IO.File]::Replace($tmp,$path,[System.Management.Automation.Language.NullString]::Value) } else { [IO.File]::Move($tmp,$path) }
}

function Copy-UpdateTree([string]$Source, [string]$Destination, [string[]]$Skip=@()) {
    Assert-OrdinaryPath $Source
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    foreach ($item in Get-ChildItem -LiteralPath $Source -Force) {
        if ($item.Name -in $Skip) { continue }
        Assert-OrdinaryPath $item.FullName
        $target = Get-ContainedPath $Destination $item.Name
        if ($item.PSIsContainer) { Copy-UpdateTree $item.FullName $target $Skip }
        else { [IO.File]::Copy($item.FullName,$target,$true) }
    }
}

function Get-UpdateTreeHashes([string]$Root) {
    $hashes = @{}
    $base = [IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
    foreach ($file in Get-ChildItem -LiteralPath $Root -File -Recurse -Force) {
        Assert-OrdinaryPath $file.FullName
        $relative = $file.FullName.Substring($base.Length)
        $hashes[$relative] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
    }
    return $hashes
}

function Assert-UpdateTree([string]$Root, [hashtable]$Hashes) {
    $actual = Get-UpdateTreeHashes $Root
    if ($actual.Count -ne $Hashes.Count) { throw 'Snapshot entry count changed' }
    foreach ($relative in $Hashes.Keys) {
        $path = Get-ContainedPath $Root $relative
        Assert-OrdinaryPath $path
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $Hashes[$relative]) { throw 'Snapshot integrity failed' }
    }
}

function Restore-UpdateTree([string]$Source, [string]$Destination, [hashtable]$Hashes) {
    Assert-OrdinaryPath $Destination
    Assert-UpdateTree $Source $Hashes
    $base = [IO.Path]::GetFullPath($Destination).TrimEnd('\') + '\'
    foreach ($item in Get-ChildItem -LiteralPath $Destination -Recurse -Force) {
        Assert-OrdinaryPath $item.FullName
        if ($item.PSIsContainer) { continue }
        $relative = $item.FullName.Substring($base.Length)
        $path = Get-ContainedPath $Destination $relative
        if (!$Hashes.ContainsKey($relative)) { Remove-Item -LiteralPath $path -Force }
    }
    Copy-UpdateTree $Source $Destination
}

function Wait-UpdateProcess($Process, [int]$Seconds) {
    if (!$Process.WaitForExit($Seconds * 1000)) { return $false }
    return $true
}

function Invoke-UpdateProcess([string]$Path, [string]$Arguments) {
    Assert-OrdinaryPath $Path
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $Path
    $start.Arguments = $Arguments
    $start.WorkingDirectory = Split-Path -Path $Path -Parent
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    return [Diagnostics.Process]::Start($start)
}

function Stop-TransactionChild($Process) {
    if ($null -eq $Process -or $Process.HasExited) { return }
    $closing = $Process.CloseMainWindow()
    if (!$closing -or !$Process.WaitForExit(10000)) {
        $Process.Kill()
        if (!$Process.WaitForExit(10000)) { throw 'Owned child did not exit' }
    }
}

function Remove-UpdateHelper([string]$InstallDir) {
    $service = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\FlClashHelperService' -ErrorAction SilentlyContinue
    if ($null -eq $service) { return }
    $helper = Get-ContainedPath $InstallDir 'FlClashHelperService.exe'
    $image = $service.ImagePath.Trim()
    $expected = '"' + $helper + '"'
    if (!$image.Equals($expected,[StringComparison]::OrdinalIgnoreCase) -and
        !$image.StartsWith($expected + ' ',[StringComparison]::OrdinalIgnoreCase)) { throw 'Helper belongs to another installation' }
    $process = Invoke-UpdateProcess $helper 'uninstall'
    if (!(Wait-UpdateProcess $process 15) -or $process.ExitCode -ne 0) { throw 'Helper stop failed' }
}

function Start-UpdateApplication([string]$Root, $Transaction, [string]$Phase) {
    Write-UpdateStatus $Root 'starting' $Phase
    $receipt = Join-Path $Root "receipt-$Phase.json"
    if (Test-Path -LiteralPath $receipt) { Remove-Item -LiteralPath $receipt }
    $app = Get-ContainedPath $Transaction.installDir 'FlClash.exe'
    $child = Invoke-UpdateProcess $app "--resume-update=$($Transaction.id) --update-phase=$Phase"
    try {
        $helper = Get-ContainedPath $Transaction.installDir 'FlClashHelperService.exe'
        $service = Invoke-UpdateProcess $helper "install --owner-pid $($child.Id)"
        if (!(Wait-UpdateProcess $service 15) -or $service.ExitCode -ne 0) { throw 'Helper installation failed' }
        Set-Content -LiteralPath (Join-Path $Root "service-ready-$Phase") -Value $child.Id -Encoding ASCII
        $deadline = [DateTime]::UtcNow.AddSeconds(60)
        while ([DateTime]::UtcNow -lt $deadline -and !$child.HasExited) {
            if (Test-Path -LiteralPath $receipt) {
                try { $result = Get-Content -LiteralPath $receipt -Raw | ConvertFrom-Json } catch { Start-Sleep -Milliseconds 250; continue }
                if ($result.id -eq $Transaction.id -and $result.pid -eq $child.Id -and $result.phase -eq $Phase) {
                    if ($result.state -eq 'cancelled' -or
                        ($Transaction.running -and $result.state -eq 'connected') -or
                        (!$Transaction.running -and $result.state -eq 'stopped')) { return $result.state }
                    if ($result.state -eq 'failed') { throw 'Application connectivity validation failed' }
                }
            }
            Start-Sleep -Milliseconds 250
        }
        throw 'Application reconnect deadline exceeded'
    } catch {
        Stop-TransactionChild $child
        throw
    }
}

function Invoke-UpdateTransaction([string]$Id) {
    if ($Id -cnotmatch '^[a-f0-9]{32}$') { throw 'Invalid update transaction ID' }
    $root = Join-Path $env:LOCALAPPDATA "com.follow\clash\update-recovery\$Id"
    Assert-OrdinaryPath $root
    $transaction = Get-Content -LiteralPath (Join-Path $root 'transaction.json') -Raw | ConvertFrom-Json
    if ($transaction.id -ne $Id -or $transaction.version -ne 1) { throw 'Invalid transaction manifest' }
    $dataDir = [IO.Path]::GetFullPath((Join-Path $env:APPDATA 'com.follow\clash'))
    if (![IO.Path]::GetFullPath($transaction.dataDir).Equals($dataDir,[StringComparison]::OrdinalIgnoreCase)) { throw 'Unexpected application data directory' }
    Assert-OrdinaryPath $transaction.installDir
    Assert-OrdinaryPath $dataDir
    $parent = [Diagnostics.Process]::GetProcessById([int]$transaction.parentPid)
    $expectedApp = Get-ContainedPath $transaction.installDir 'FlClash.exe'
    if (!$parent.MainModule.FileName.Equals($expectedApp,[StringComparison]::OrdinalIgnoreCase)) { throw 'Updating process identity mismatch' }
    $null = $parent.Handle
    $installer = Get-ContainedPath $root 'installer.exe'
    if ((Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash -ne $transaction.installerSha256) { throw 'Installer checksum mismatch' }
    $oldProgram = Join-Path $root 'program'
    $oldData = Join-Path $root 'config'
    $database = Get-ContainedPath $oldData 'database.sqlite'
    Assert-OrdinaryPath $database
    if ((Get-Item -LiteralPath $database).Length -eq 0) { throw 'Consistent database snapshot missing' }
    Copy-UpdateTree $transaction.installDir $oldProgram
    Copy-UpdateTree $dataDir $oldData @('database.sqlite','database.sqlite-wal','database.sqlite-shm','FlClash.lock','cache.db')
    $programHashes = Get-UpdateTreeHashes $oldProgram
    $dataHashes = Get-UpdateTreeHashes $oldData
    Assert-UpdateTree $oldProgram $programHashes
    Assert-UpdateTree $oldData $dataHashes
    Write-UpdateStatus $root 'ready'
    if (!(Wait-UpdateProcess $parent 15)) { Write-UpdateStatus $root 'aborted'; return }
    $changed = $false
    $installerProcess = $null
    try {
        Write-UpdateStatus $root 'installing'
        $changed = $true
        $installerProcess = Invoke-UpdateProcess $installer "/SILENT /SUPPRESSMSGBOXES /NORESTART /SP- /DIR=`"$($transaction.installDir)`" /updatefrom=$($transaction.parentPid) /watchupdate=$Id"
        if (!(Wait-UpdateProcess $installerProcess 120)) { throw 'Installer deadline exceeded' }
        if ($installerProcess.ExitCode -ne 0) { throw 'Installer failed' }
        $result = Start-UpdateApplication $root $transaction 'candidate'
        Write-UpdateStatus $root 'committed' $result
    } catch {
        if (!$changed) { throw }
        Write-UpdateStatus $root 'rolling-back'
        Stop-TransactionChild $installerProcess
        Remove-UpdateHelper $transaction.installDir
        Assert-UpdateTree $oldProgram $programHashes
        Assert-UpdateTree $oldData $dataHashes
        Restore-UpdateTree $oldProgram $transaction.installDir $programHashes
        Restore-UpdateTree $oldData $dataDir $dataHashes
        $result = Start-UpdateApplication $root $transaction 'rollback'
        Write-UpdateStatus $root 'rolled-back' $result
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    try { Invoke-UpdateTransaction $TransactionId }
    catch {
        if ($TransactionId -cmatch '^[a-f0-9]{32}$') {
            $root = Join-Path $env:LOCALAPPDATA "com.follow\clash\update-recovery\$TransactionId"
            if (Test-Path -LiteralPath $root) { Write-UpdateStatus $root 'failed' }
        }
        exit 1
    }
}
