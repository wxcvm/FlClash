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
using System.Text;

public static class FlClashWfpIdentity {
    [StructLayout(LayoutKind.Sequential)]
    struct Blob { public uint Size; public IntPtr Data; }
    [DllImport("fwpuclnt.dll", CharSet=CharSet.Unicode)]
    static extern uint FwpmGetAppIdFromFileName0(string fileName, out IntPtr id);
    [DllImport("fwpuclnt.dll")]
    static extern void FwpmFreeMemory0(ref IntPtr memory);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool QueryFullProcessImageName(IntPtr handle, uint flags, StringBuilder image, ref uint length);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    static extern int GetPackageFamilyName(IntPtr handle, ref uint length, StringBuilder family);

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

    public static string ProcessFamily(uint pid, string expectedImage, out string state, out string imageMatch) {
        imageMatch = null;
        IntPtr process = OpenProcess(0x1000, false, pid); // PROCESS_QUERY_LIMITED_INFORMATION
        if (process == IntPtr.Zero) { state = "open:" + Marshal.GetLastWin32Error(); return null; }
        try {
            uint imageLength = 32768;
            var image = new StringBuilder((int)imageLength);
            if (!QueryFullProcessImageName(process, 0, image, ref imageLength)) {
                state = "query-image:" + Marshal.GetLastWin32Error(); return null;
            }
            string actualImage = image.ToString();
            imageMatch = "path";
            if (!String.Equals(actualImage, expectedImage, StringComparison.OrdinalIgnoreCase)) {
                // A registered MSIX location may be an alias of the running
                // image on another volume. Compare Windows' canonical WFP IDs.
                try {
                    if (Hash(actualImage) != Hash(expectedImage)) {
                        state = "image-mismatch"; imageMatch = null; return null;
                    }
                } catch (Win32Exception ex) {
                    state = "app-id:" + ex.NativeErrorCode; imageMatch = null; return null;
                }
                imageMatch = "canonical-app-id";
            }
            uint length = 0;
            int result = GetPackageFamilyName(process, ref length, null);
            if (result == 15700) { state = "unpackaged"; return null; }
            if (result != 122 || length == 0 || length > 256) {
                state = "query-family-length:" + result; return null;
            }
            var family = new StringBuilder((int)length);
            result = GetPackageFamilyName(process, ref length, family);
            if (result != 0) { state = "query-family:" + result; return null; }
            state = "packaged";
            return family.ToString();
        } finally { CloseHandle(process); }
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
function Get-ProcessIdentity([uint32]$processId, [string]$image) {
    $state = ''
    $match = ''
    $family = [FlClashWfpIdentity]::ProcessFamily($processId, $image, [ref]$state, [ref]$match)
    [pscustomobject]@{
        RelativeImage = $image.Substring($root.Length)
        ProcessIdentity = $state
        ProcessPackageFamilyName = $family
        RuntimeImageMatch = $match
    }
}
$visibleProcesses = Get-PackageProcessImages
$runtimeIdentity = foreach ($processId in $visibleProcesses.Keys) {
    $image = $visibleProcesses[$processId]
    $rows[$image] = 'running'
    Get-ProcessIdentity $processId $image
}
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
                $identity = Get-ProcessIdentity $connection.OwningProcess $image
                $observed[($image + '|' + $endpoint + '|' + $identity.ProcessIdentity + '|' + $identity.ProcessPackageFamilyName)] = [pscustomobject]@{
                    RelativeImage = $identity.RelativeImage
                    RemoteScope = $scope
                    RemotePort = $connection.RemotePort
                    ProcessIdentity = $identity.ProcessIdentity
                    ProcessPackageFamilyName = $identity.ProcessPackageFamilyName
                    RuntimeImageMatch = $identity.RuntimeImageMatch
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
    RuntimeIdentity = @($runtimeIdentity | Sort-Object RelativeImage,ProcessIdentity,ProcessPackageFamilyName,RuntimeImageMatch -Unique)
    SampleSeconds = $SampleSeconds
    EstablishedTcp = @($observed.Values | Sort-Object RelativeImage,RemoteScope,RemotePort,ProcessIdentity,ProcessPackageFamilyName)
    FiltersChanged = $false
}
