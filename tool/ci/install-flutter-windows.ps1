param(
    [ValidateSet('stable', 'beta')][string]$Channel = 'stable',
    [string]$Version = $env:FLUTTER_VERSION
)

$ErrorActionPreference = 'Stop'
$mirror = 'https://storage.googleapis.com/flutter_infra_release/releases'
$manifest = Invoke-RestMethod "$mirror/releases_windows.json"
$archive = "$Channel/windows/flutter_windows_${Version}-$Channel.zip"
$sdk = @($manifest.releases | Where-Object { $_.archive -eq $archive -and $_.channel -eq $Channel -and $_.version -eq $Version })
if ($sdk.Count -ne 1 -or $sdk[0].sha256 -notmatch '^[0-9a-f]{64}$') { throw 'Pinned official SDK unavailable' }
$zip = Join-Path $env:RUNNER_TEMP 'flclash-flutter.zip'
$dir = Join-Path $env:RUNNER_TEMP 'flclash-flutter'
Invoke-WebRequest "$mirror/$archive" -OutFile $zip -MaximumRetryCount 3 -RetryIntervalSec 5
if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $sdk[0].sha256) { throw 'Flutter SDK checksum mismatch' }
Expand-Archive -LiteralPath $zip -DestinationPath $dir
$bin = Join-Path $dir 'flutter/bin'
if (!(Test-Path (Join-Path $bin 'flutter.bat') -PathType Leaf)) { throw 'SDK extraction incomplete' }
$bin | Out-File -FilePath $env:GITHUB_PATH -Encoding utf8 -Append
