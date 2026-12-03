param([Parameter(Mandatory=$true)][string]$InstallerPath)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw 'Installer smoke test is restricted to a disposable GitHub-hosted runner'
}

$installer = (Resolve-Path -LiteralPath $InstallerPath).Path
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$leaf = 'flclash-inno-fixture-' + [Guid]::NewGuid().ToString('N')
$fixture = [IO.Path]::GetFullPath((Join-Path $temp $leaf))
$installDir = Join-Path $fixture 'installed'
$otherDir = Join-Path $fixture 'other'
$serviceName = 'FlClashHelperService'
if (Get-Service -Name $serviceName -ErrorAction SilentlyContinue) { throw 'Runner is not a clean install fixture' }

function Invoke-Setup([string]$Suffix, [string]$LogName) {
    $log = Join-Path $fixture $LogName
    $arguments = "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /DIR=`"$installDir`" /LOG=`"$log`" $Suffix"
    $process = Start-Process -FilePath $installer -ArgumentList $arguments -WindowStyle Hidden -Wait -PassThru
    return $process.ExitCode
}

function Invoke-FixtureProgram([string]$Path, [string]$Arguments) {
    $process = Start-Process -FilePath $Path -ArgumentList $Arguments -WindowStyle Hidden -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "Fixture command failed: $($process.ExitCode)" }
}

function Stop-FixtureProcess($Process) {
    if ($null -ne $Process -and !$Process.HasExited) {
        $Process.Kill()
        if (!$Process.WaitForExit(10000)) { throw 'Fixture process did not exit' }
    }
}

$other = $null
$target = $null
$complete = $false
try {
    New-Item -ItemType Directory -Path $otherDir -Force | Out-Null
    if ((Invoke-Setup '' 'fresh.log') -ne 0) { throw 'Fresh installer failed' }
    $app = Join-Path $installDir 'FlClash.exe'
    $helper = Join-Path $installDir "$serviceName.exe"
    $uninstaller = Join-Path $installDir 'unins000.exe'
    foreach ($file in @($app,$helper,(Join-Path $installDir 'FlClashCore.exe'),$uninstaller)) {
        if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "Installed file missing: $file" }
    }
    $installedHash = (Get-FileHash -LiteralPath $app).Hash
    Write-Output 'PASS real installer: fresh installation'

    $otherApp = Join-Path $otherDir 'FlClash.exe'
    Add-Type -TypeDefinition 'public class App { public static void Main() { System.Threading.Thread.Sleep(System.Threading.Timeout.Infinite); } }' `
        -OutputType ConsoleApplication -OutputAssembly $otherApp
    $other = Start-Process -FilePath $otherApp -WindowStyle Hidden -PassThru
    Invoke-FixtureProgram $helper "install --owner-pid $($other.Id)"
    (Get-Service $serviceName).WaitForStatus('Running',[TimeSpan]::FromSeconds(15))
    $servicePid = (Get-CimInstance Win32_Service -Filter "Name='$serviceName'").ProcessId
    if (!$servicePid) { throw 'Installed Helper did not report a PID' }

    if ((Invoke-Setup "/updatefrom=$($other.Id)" 'wrong-owner.log') -eq 0 -or $other.HasExited) {
        throw 'Installer did not reject an unrelated process with the same image name'
    }
    if ((Get-CimInstance Win32_Service -Filter "Name='$serviceName'").ProcessId -ne $servicePid) { throw 'PID mismatch disturbed the Helper' }
    Write-Output 'PASS real installer: exact update process identity'

    $savedApp = Join-Path $fixture 'packaged-app.exe'
    Move-Item -LiteralPath $app -Destination $savedApp
    Copy-Item -LiteralPath $otherApp -Destination $app
    $target = Start-Process -FilePath $app -WindowStyle Hidden -PassThru
    if ((Invoke-Setup '' 'target-busy.log') -eq 0 -or $target.HasExited -or $other.HasExited) {
        throw 'Installer did not retain the running target and unrelated instance'
    }
    if ((Get-CimInstance Win32_Service -Filter "Name='$serviceName'").ProcessId -ne $servicePid) { throw 'Busy target disturbed the Helper' }
    Stop-FixtureProcess $target
    Move-Item -LiteralPath $savedApp -Destination $app -Force
    Write-Output 'PASS real installer: loaded application retained without a forced close'

    if ((Invoke-Setup '' 'replace.log') -ne 0 -or $other.HasExited) { throw 'Closed-target reinstall failed' }
    if ((Get-FileHash -LiteralPath $app).Hash -ne $installedHash -or (Get-Service $serviceName -ErrorAction SilentlyContinue)) {
        throw 'Reinstall did not preserve app integrity and verify Helper shutdown'
    }
    $core = Join-Path $installDir 'FlClashCore.exe'
    $savedCore = Join-Path $fixture 'packaged-core.exe'
    Move-Item -LiteralPath $core -Destination $savedCore
    Copy-Item -LiteralPath $otherApp -Destination $core
    $target = Start-Process -FilePath $core -WindowStyle Hidden -PassThru
    $busyCoreHash = (Get-FileHash -LiteralPath $core).Hash
    if ((Invoke-Setup '' 'core-busy.log') -eq 0 -or $target.HasExited -or
        (Get-FileHash -LiteralPath $core).Hash -ne $busyCoreHash -or
        (Get-FileHash -LiteralPath $app).Hash -ne $installedHash) {
        throw 'Installer replaced files or killed a residual running Core'
    }
    if (-not (Select-String -LiteralPath (Join-Path $fixture 'core-busy.log') -SimpleMatch 'its Core/Helper still has files open' -Quiet)) {
        throw 'Busy Core did not report the installer preflight error'
    }
    Stop-FixtureProcess $target
    Move-Item -LiteralPath $savedCore -Destination $core -Force
    Write-Output 'PASS real installer: orphan Core preflight protects the installation'
    Invoke-FixtureProgram $uninstaller '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'
    if (Test-Path -LiteralPath $app) { throw 'Fixture uninstall left the application executable in place' }
    Write-Output 'PASS real installer: qualified Helper stop, reinstall and uninstall'
    $complete = $true
} finally {
    Stop-FixtureProcess $target
    Stop-FixtureProcess $other
    if ($complete -and $fixture -eq (Join-Path $temp $leaf) -and $leaf -match '^flclash-inno-fixture-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $fixture -Recurse -Force
    } elseif (!$complete) {
        foreach ($log in Get-ChildItem -LiteralPath $fixture -Filter '*.log' -ErrorAction SilentlyContinue) {
            Get-Content -LiteralPath $log.FullName -Tail 25
        }
    }
}
