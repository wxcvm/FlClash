[CmdletBinding()]
param([switch]$Check, [switch]$Endpoint)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$configPath = Join-Path $root 'codex-egress.json'
$corePath = Join-Path $root 'sing-box.exe'
$digestPath = Join-Path $root 'sing-box.exe.sha256'

function Get-ListenerOwner([int]$Port) {
    $connections = @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)
    if (!$connections.Count) { return $null }
    if ($connections.Count -ne 1 -or $connections[0].LocalAddress -ne '127.0.0.1') {
        throw 'The selected port is not a private loopback endpoint.'
    }
    $id = $connections[0].OwningProcess
    $process = Get-CimInstance Win32_Process -Filter "ProcessId=$id"
    if ($process.ExecutablePath -ne $corePath -or
        !$process.CommandLine -or
        $process.CommandLine.IndexOf($configPath, [StringComparison]::OrdinalIgnoreCase) -lt 0) {
        throw 'The Codex proxy port is owned by another process. No connections were redirected.'
    }
    return $id
}

function Start-PrivateCore([int]$Port) {
    $current = Get-ListenerOwner $Port
    if ($current) { return $current }
    $expected = (Get-Content -Raw -LiteralPath $digestPath).Trim()
    if ($expected -notmatch '^[0-9a-f]{64}$' -or (Get-FileHash -LiteralPath $corePath).Hash -ne $expected) {
        throw 'The independent core does not match its installed SHA-256.'
    }
    & $corePath check -c $configPath 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'The independent core rejected the Codex proxy configuration.' }
    $worker = Start-Process -FilePath $corePath -ArgumentList ('run -c "' + $configPath + '"') `
        -WorkingDirectory $root -WindowStyle Hidden -PassThru
    $expires = [DateTime]::UtcNow.AddSeconds(6)
    do {
        $worker.Refresh()
        if ($worker.HasExited) { throw 'The independent core exited during startup.' }
        $current = Get-ListenerOwner $Port
        if ($current -eq $worker.Id) { return $current }
        Start-Sleep -Milliseconds 150
    } while ([DateTime]::UtcNow -lt $expires)
    throw 'The independent core did not open its private loopback listener.'
}

function Test-CodexTransport([string]$Proxy) {
    $curl = Join-Path $env:WINDIR 'System32\curl.exe'
    for ($attempt = 0; $attempt -lt 3; $attempt++) {
        $code = & $curl --silent --head --output NUL --write-out '%{http_code}' --max-time 5 `
            --proxy $Proxy --noproxy 'localhost,127.0.0.1,::1' 'https://chatgpt.com/'
        if ($LASTEXITCODE -eq 0 -and $code -match '^[234][0-9][0-9]$' -and $code -ne '407') { return $code }
        Start-Sleep -Milliseconds 400
    }
    throw 'The private proxy could not complete a TLS/HTTP request to ChatGPT.'
}

$lock = New-Object Threading.Mutex($false, 'Local\CodexEgressLauncher-v1')
$ownsLock = $false
try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Open the Codex shortcut as a normal user, not as administrator.'
    }
    try { $ownsLock = $lock.WaitOne(15000) }
    catch [Threading.AbandonedMutexException] { $ownsLock = $true }
    if (!$ownsLock) { throw 'Another Codex proxy launch is still in progress.' }
    $settings = Get-Content -Raw -LiteralPath $configPath | ConvertFrom-Json
    $inbound = @($settings.inbounds)
    if ($inbound.Count -ne 1 -or $inbound[0].type -ne 'http' -or $inbound[0].listen -ne '127.0.0.1' -or
        $inbound[0].listen_port -lt 1024 -or $inbound[0].listen_port -gt 65535 -or
        $settings.route.auto_detect_interface -or $settings.experimental) {
        throw 'Expected a single HTTP listener on 127.0.0.1 and no system integration.'
    }
    $port = [int]$inbound[0].listen_port
    $proxy = "http://127.0.0.1:$port"
    if ($Endpoint) {
        $null = Start-PrivateCore $port
        Write-Output $port
        return
    }
    $app = Get-AppxPackage -Name OpenAI.Codex | Sort-Object Version -Descending | Select-Object -First 1
    $aliasPath = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\chatgpt-desktop.exe'
    if (!$app -or !(Test-Path -LiteralPath $aliasPath)) { throw 'The normal Windows Codex execution alias is unavailable.' }
    $pinnedProfile = Join-Path $env:APPDATA 'Codex\web\Codex'
    $familySuffix = [regex]::Escape(($app.PackageFamilyName -split '_')[-1])
    $main = @(Get-CimInstance Win32_Process -Filter "Name='ChatGPT.exe'" | Where-Object {
        $_.ExecutablePath -match "\\OpenAI\.Codex_[^\\]+__$familySuffix\\app\\ChatGPT\.exe$" -and
        $_.CommandLine -notmatch '(?:^|\s)--type='
    })
    $usingProxy = $main.Count -eq 1 -and
        $main[0].CommandLine -match ('(?:^|\s)--proxy-server=' + [regex]::Escape($proxy) + '(?:\s|$)') -and
        $main[0].CommandLine.IndexOf($pinnedProfile, [StringComparison]::OrdinalIgnoreCase) -ge 0
    if (!$Check -and $main.Count -gt 0 -and !$usingProxy) {
        throw 'Codex is already open with another network configuration. Exit Codex normally, then reopen this shortcut. The running session was not stopped.'
    }
    $owner = Start-PrivateCore $port
    $code = Test-CodexTransport $proxy
    if ($Check) {
        [pscustomobject]@{ Proxy = $proxy; CorePid = $owner; ChatGPTHttp = $code; ExistingCodexUsesProxy = $usingProxy }
        return
    }
    if ($usingProxy) {
        $shell = New-Object -ComObject WScript.Shell
        [void]$shell.AppActivate([int]$main[0].ProcessId)
        return
    }
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $aliasPath
    $start.Arguments = "--proxy-server=$proxy --proxy-bypass-list=localhost;127.0.0.1;[::1] --user-data-dir=`"$pinnedProfile`""
    $start.UseShellExecute = $false
    foreach ($name in @('HTTP_PROXY','HTTPS_PROXY','ALL_PROXY')) { $start.EnvironmentVariables[$name] = $proxy }
    $start.EnvironmentVariables['NO_PROXY'] = 'localhost,127.0.0.1,::1'
    [Diagnostics.Process]::Start($start).Dispose()
} catch {
    if ($Check -or $Endpoint) { throw }
    Add-Type -AssemblyName System.Windows.Forms
    [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Codex - Private proxy')
    exit 1
} finally {
    if ($ownsLock) { $lock.ReleaseMutex() }
    $lock.Dispose()
}
