[CmdletBinding()]
param([ValidateRange(0,60)][int]$SampleSeconds = 0)

$ErrorActionPreference = 'Stop'
$app = Get-AppxPackage -Name OpenAI.Codex | Sort-Object Version -Descending | Select-Object -First 1
if (!$app) { throw 'The OpenAI.Codex package is not installed for this user.' }
Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography;

public static class FlClashWfpIdentity {
    [StructLayout(LayoutKind.Sequential)]
    struct Blob { public uint Size; public IntPtr Data; }
    [DllImport("fwpuclnt.dll", CharSet=CharSet.Unicode)]
    static extern uint FwpmGetAppIdFromFileName0(string fileName, out IntPtr id);
    [DllImport("fwpuclnt.dll")]
    static extern void FwpmFreeMemory0(ref IntPtr memory);

    public static string Hash(string path) {
        IntPtr id;
        uint result = FwpmGetAppIdFromFileName0(path, out id);
        if (result != 0) throw new Win32Exception(unchecked((int)result));
        try {
            Blob blob = (Blob)Marshal.PtrToStructure(id, typeof(Blob));
            if (blob.Size == 0 || blob.Size > 65536) throw new InvalidOperationException("Invalid WFP app id");
            byte[] bytes = new byte[blob.Size];
            Marshal.Copy(blob.Data, bytes, 0, bytes.Length);
            using (var sha=SHA256.Create()) return BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-", "").ToLowerInvariant();
        } finally { FwpmFreeMemory0(ref id); }
    }
}
'@
$root = $app.InstallLocation.TrimEnd('\') + '\'
$rows = @{}
$manifest = Get-AppxPackageManifest -Package $app.PackageFullName
foreach ($entry in $manifest.Package.Applications.Application) {
    if (!$entry.Executable) { continue }
    $candidate = [IO.Path]::GetFullPath((Join-Path $root $entry.Executable))
    if ($candidate.StartsWith($root,[StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
        $rows[$candidate] = 'manifest'
    }
}
function Get-PackageProcessImages {
    $result = @{}
    foreach ($process in Get-CimInstance Win32_Process -Property ProcessId,ExecutablePath) {
        $image = $process.ExecutablePath
        if ($image -and $image.StartsWith($root,[StringComparison]::OrdinalIgnoreCase)) {
            $result[[uint32]$process.ProcessId] = $image
        }
    }
    return $result
}
foreach ($image in (Get-PackageProcessImages).Values) { $rows[$image] = 'running' }
$observed = @{}
if ($SampleSeconds) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        $images = Get-PackageProcessImages
        if ($images.Count -gt 0) {
            $connections = Get-NetTCPConnection -ErrorAction Stop
            foreach ($connection in $connections) {
                $image = $images[[uint32]$connection.OwningProcess]
                if (!$image -or $connection.State -ne 'Established') { continue }
                $address = [Net.IPAddress]::Parse($connection.RemoteAddress)
                if ($address.IsIPv4MappedToIPv6) { $address = $address.MapToIPv4() }
                $scope = if ([Net.IPAddress]::IsLoopback($address)) { 'loopback' } else { 'nonloopback' }
                $endpoint = "$scope`:$($connection.RemotePort)"
                $observed[($image + '|' + $endpoint)] = [pscustomobject]@{
                    RelativeImage = $image.Substring($root.Length)
                    RemoteScope = $scope
                    RemotePort = $connection.RemotePort
                }
                $rows[$image] = 'running'
            }
        }
        if ($timer.Elapsed.TotalSeconds -lt $SampleSeconds) { Start-Sleep -Milliseconds 400 }
    } while ($timer.Elapsed.TotalSeconds -lt $SampleSeconds)
}
$candidates = foreach ($image in ($rows.Keys | Sort-Object)) {
    [pscustomobject]@{ RelativeImage=$image.Substring($root.Length); Evidence=$rows[$image]; AppIdSha256=[FlClashWfpIdentity]::Hash($image) }
}
[pscustomobject]@{
    PackageFamilyName = $app.PackageFamilyName
    Version = $app.Version.ToString()
    Candidates = @($candidates)
    SampleSeconds = $SampleSeconds
    EstablishedTcp = @($observed.Values | Sort-Object RelativeImage,RemoteScope,RemotePort)
    FiltersChanged = $false
}
