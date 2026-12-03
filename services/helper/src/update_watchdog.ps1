param([string]$TransactionId, [string]$InstallerSha256, [int]$ParentPid)
$ErrorActionPreference = 'Stop'
$script:UpdateOwnerToken = $null

function Get-UpdateWorkArea {
    return Join-Path (Split-Path -Parent ([Environment]::SystemDirectory)) 'Temp'
}

function New-UpdateWorkDirectory([string]$Area) {
    Assert-OrdinaryPath $Area
    $path = Get-ContainedPath $Area ('FlClash-Update-' + [Guid]::NewGuid().ToString('N'))
    $security = New-Object Security.AccessControl.DirectorySecurity
    $security.SetSecurityDescriptorSddlForm('D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)')
    return [IO.Directory]::CreateDirectory($path, $security).FullName
}

function Open-UpdateOwner($Parent) {
    if (-not ('FlClash.UpdateProcess' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

namespace FlClash {
  public static class UpdateProcess {
    const int ExtendedLimits = 9, BasicAccounting = 1;
    const uint KillOnClose = 0x2000, SuspendedNoWindow = 0x08000004;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct Startup {
      public int cb;
      public string Reserved, Desktop, Title;
      public int X, Y, Width, Height, XCount, YCount, Fill, Flags;
      public short Show, ReservedSize;
      public IntPtr ReservedBytes, Stdin, Stdout, Stderr;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct ProcessInfo {
      public IntPtr Process, Thread;
      public int Pid, Tid;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct Limits {
      public long ProcessTime, JobTime;
      public uint Flags;
      public UIntPtr MinWorking, MaxWorking;
      public uint ActiveProcesses;
      public UIntPtr Affinity;
      public uint Priority, Scheduling;
      public ulong ReadCount, WriteCount, OtherCount, ReadBytes, WriteBytes, OtherBytes;
      public UIntPtr ProcessMemory, JobMemory, PeakProcess, PeakJob;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct Accounting {
      public long UserTime, KernelTime, PeriodUserTime, PeriodKernelTime;
      public uint Faults, Processes, Active, Terminated;
    }

    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool OpenProcessToken(IntPtr process, uint access, out SafeAccessTokenHandle token);

    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool DuplicateTokenEx(SafeAccessTokenHandle source, uint access, IntPtr security,
      int impersonationLevel, int tokenType, out SafeAccessTokenHandle copy);

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcessWithTokenW(SafeAccessTokenHandle token, uint logon, string path,
      StringBuilder arguments, uint flags, IntPtr env, string directory,
      ref Startup startup, out ProcessInfo info);

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcessAsUserW(SafeAccessTokenHandle token, string path, StringBuilder arguments,
      IntPtr processSecurity, IntPtr threadSecurity, bool inherit, uint flags, IntPtr env, string directory,
      ref Startup startup, out ProcessInfo info);

    [DllImport("userenv.dll", SetLastError = true)]
    static extern bool CreateEnvironmentBlock(out IntPtr environment, SafeAccessTokenHandle token, bool inherit);

    [DllImport("userenv.dll")]
    static extern bool DestroyEnvironmentBlock(IntPtr environment);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcessW(string path, StringBuilder arguments, IntPtr processSecurity,
      IntPtr threadSecurity, bool inherit, uint flags, IntPtr env, string directory,
      ref Startup startup, out ProcessInfo info);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateJobObjectW(IntPtr security, string name);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetInformationJobObject(SafeFileHandle job, int kind, ref Limits data, int size);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool QueryInformationJobObject(SafeFileHandle job, int kind, out Accounting data, int size, IntPtr length);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool AssignProcessToJobObject(SafeFileHandle job, IntPtr process);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool TerminateJobObject(SafeFileHandle job, uint code);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool TerminateProcess(IntPtr process, uint code);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern uint ResumeThread(IntPtr thread);

    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);

    public static SafeAccessTokenHandle OpenOwner(Process parent) {
      SafeAccessTokenHandle source, copy;
      if (!OpenProcessToken(parent.Handle, 0x000A, out source)) throw LastError("OpenProcessToken");
      using (source) {
        if (!DuplicateTokenEx(source, 0x000F, IntPtr.Zero, 2, 1, out copy)) throw LastError("DuplicateTokenEx");
        return copy;
      }
    }

    static Win32Exception LastError(string operation) {
      int code = Marshal.GetLastWin32Error();
      return new Win32Exception(code, operation + " failed (" + code + "): " + new Win32Exception(code).Message);
    }

    static void SetKillOnClose(SafeFileHandle job, bool enable) {
      var limits = new Limits { Flags = enable ? KillOnClose : 0 };
      if (!SetInformationJobObject(job, ExtendedLimits, ref limits, Marshal.SizeOf(typeof(Limits)))) throw LastError("SetInformationJobObject");
    }

    static void CreateOwnerProcess(SafeAccessTokenHandle token, string path, string command, string directory,
      IntPtr environment, ref Startup startup, out ProcessInfo info) {
      const uint flags = SuspendedNoWindow | 0x400;
      if (CreateProcessAsUserW(token, path, new StringBuilder(command), IntPtr.Zero, IntPtr.Zero,
          false, flags, environment, directory, ref startup, out info)) return;
      var primary = LastError("CreateProcessAsUserW");
      if (CreateProcessWithTokenW(token, 0, path, new StringBuilder(command), flags,
          environment, directory, ref startup, out info)) return;
      var secondary = LastError("CreateProcessWithTokenW");
      throw new InvalidOperationException(primary.Message + "; " + secondary.Message, secondary);
    }

    public sealed class Lease : IDisposable {
      readonly SafeFileHandle job;
      public Process Process { get; private set; }

      internal Lease(SafeFileHandle jobHandle, Process process) { job = jobHandle; Process = process; }

      public void KeepRunning() { SetKillOnClose(job, false); }

      bool IsEmpty() {
        Accounting counts;
        if (!QueryInformationJobObject(job, BasicAccounting, out counts, Marshal.SizeOf(typeof(Accounting)), IntPtr.Zero)) throw LastError("QueryInformationJobObject");
        return counts.Active == 0;
      }

      public void Stop() {
        if (IsEmpty()) return;
        if (!TerminateJobObject(job, 1)) throw LastError("TerminateJobObject");
        var timer = Stopwatch.StartNew();
        do {
          if (IsEmpty()) return;
          Thread.Sleep(50);
        } while (timer.ElapsedMilliseconds < 10000);
        throw new TimeoutException("Update process tree did not stop");
      }

      public void Dispose() { job.Dispose(); Process.Dispose(); }
    }

    public static Lease Launch(SafeAccessTokenHandle token, string path, string arguments) {
      var job = CreateJobObjectW(IntPtr.Zero, null);
      if (job.IsInvalid) throw LastError("CreateJobObjectW");
      var startup = new Startup { cb = Marshal.SizeOf(typeof(Startup)) };
      var command = "\"" + path + "\" " + arguments;
      var directory = Path.GetDirectoryName(path);
      var info = new ProcessInfo();
      IntPtr environment = IntPtr.Zero;
      try {
        SetKillOnClose(job, true);
        if (token != null && !CreateEnvironmentBlock(out environment, token, false)) throw LastError("CreateEnvironmentBlock");
        if (token == null) {
          if (!CreateProcessW(path, new StringBuilder(command), IntPtr.Zero, IntPtr.Zero, false,
              SuspendedNoWindow, IntPtr.Zero, directory, ref startup, out info)) throw LastError("CreateProcessW");
        } else {
          CreateOwnerProcess(token, path, command, directory, environment, ref startup, out info);
        }
        if (!AssignProcessToJobObject(job, info.Process)) throw LastError("AssignProcessToJobObject");
        var process = Process.GetProcessById(info.Pid);
        var handle = process.Handle;
        if (ResumeThread(info.Thread) == UInt32.MaxValue) throw LastError("ResumeThread");
        return new Lease(job, process);
      } catch {
        if (info.Process != IntPtr.Zero) TerminateProcess(info.Process, 1);
        job.Dispose();
        throw;
      } finally {
        if (environment != IntPtr.Zero) DestroyEnvironmentBlock(environment);
        if (info.Thread != IntPtr.Zero) CloseHandle(info.Thread);
        if (info.Process != IntPtr.Zero) CloseHandle(info.Process);
      }
    }
  }
}
'@
    }
    $script:UpdateOwnerToken = [FlClash.UpdateProcess]::OpenOwner($Parent)
}

function Invoke-UpdateUser([scriptblock]$Action) {
    $context = [Security.Principal.WindowsIdentity]::Impersonate($script:UpdateOwnerToken.DangerousGetHandle())
    try { & $Action } finally { $context.Dispose() }
}

function Start-UpdateOwnerProcess([string]$Path, [string]$Arguments) {
    Assert-OrdinaryPath $Path
    return [FlClash.UpdateProcess]::Launch($script:UpdateOwnerToken, $Path, $Arguments)
}

function Start-UpdatePrivilegedChild([string]$Path, [string]$Arguments) {
    Assert-OrdinaryPath $Path
    return [FlClash.UpdateProcess]::Launch($null, $Path, $Arguments)
}

function Assert-UpdateOwnerLaunch {
    $probe = Start-UpdateOwnerProcess (Join-Path ([Environment]::SystemDirectory) 'whoami.exe') ''
    try {
        if (!(Wait-UpdateProcess $probe.Process 10) -or $probe.Process.ExitCode -ne 0) { throw 'Original-session launch preflight failed' }
    } finally { $probe.Dispose() }
}

function Invoke-UpdateHelper([string]$Path, [string]$Arguments) {
    $lease = Start-UpdatePrivilegedChild $Path $Arguments
    try {
        if (!(Wait-UpdateProcess $lease.Process 15) -or $lease.Process.ExitCode -ne 0) { throw 'Helper command failed' }
    } finally {
        try { $lease.Stop() } finally { $lease.Dispose() }
    }
}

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
  Invoke-UpdateUser {
    $path = Join-Path $Root 'status.json'
    $tmp = Join-Path $Root 'status.tmp'
    Assert-OrdinaryPath $Root
    foreach ($entry in @($path,$tmp)) { if (Test-Path -LiteralPath $entry) { Assert-OrdinaryPath $entry } }
    $json = @{state=$State; phase=$Phase; timestamp=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()} | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($tmp,$json,(New-Object Text.UTF8Encoding($false)))
    $wait = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
      try {
        Assert-OrdinaryPath $tmp
        if (Test-Path -LiteralPath $path) {
          Assert-OrdinaryPath $path
          [IO.File]::Replace($tmp,$path,[System.Management.Automation.Language.NullString]::Value)
        } else { [IO.File]::Move($tmp,$path) }
        break
      } catch {
        $cause = $_.Exception.GetBaseException()
        if ($cause -isnot [IO.IOException] -or ($cause.HResult -band 0xffff) -notin @(32,33) -or $wait.ElapsedMilliseconds -ge 2000) { throw }
        Start-Sleep -Milliseconds 40
      }
    }
  }
}

function Copy-UpdateTree([string]$Source, [string]$Destination, [string[]]$Skip=@()) {
    Assert-OrdinaryPath $Source
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    Assert-OrdinaryPath $Destination
    foreach ($item in Get-ChildItem -LiteralPath $Source -Force) {
        if ($item.Name -in $Skip) { continue }
        Assert-OrdinaryPath $item.FullName
        $target = Get-ContainedPath $Destination $item.Name
        if (Test-Path -LiteralPath $target) { Assert-OrdinaryPath $target }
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
        if ($actual[$relative] -ne $Hashes[$relative]) { throw 'Snapshot integrity failed' }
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

function Test-UpdateHelperImage([string]$ImagePath, [string]$Helper) {
    $image = $ImagePath.Trim()
    $forms = @('"' + $Helper + '"')
    if ($Helper -notmatch '\s') { $forms += $Helper }
    foreach ($form in $forms) {
        if ($image.Equals($form,[StringComparison]::OrdinalIgnoreCase) -or
            $image.StartsWith($form + ' ',[StringComparison]::OrdinalIgnoreCase) -or
            $image.StartsWith($form + "`t",[StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Get-InstalledUpdateHelper([string]$InstallDir) {
    $service = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\FlClashHelperService' -ErrorAction SilentlyContinue
    if ($null -eq $service) { return }
    $helper = Get-ContainedPath $InstallDir 'FlClashHelperService.exe'
    if (!(Test-UpdateHelperImage $service.ImagePath $helper)) { throw 'Helper belongs to another installation' }
    return $helper
}

function Remove-UpdateHelper([string]$InstallDir) {
    $helper = Get-InstalledUpdateHelper $InstallDir
    if ($helper) { Invoke-UpdateHelper $helper 'uninstall' }
}

function Start-UpdateApplication([string]$Root, $Transaction, [string]$Phase) {
    Write-UpdateStatus $Root 'starting' $Phase
    $receipt = Join-Path $Root "receipt-$Phase.json"
    Invoke-UpdateUser {
        if (Test-Path -LiteralPath $receipt) { Assert-OrdinaryPath $receipt; Remove-Item -LiteralPath $receipt }
    }
    $app = Get-ContainedPath $Transaction.installDir 'FlClash.exe'
    $lease = Start-UpdateOwnerProcess $app "--resume-update=$($Transaction.id) --update-phase=$Phase"
    $child = $lease.Process
    try {
        $helper = Get-ContainedPath $Transaction.installDir 'FlClashHelperService.exe'
        Invoke-UpdateHelper $helper "install --owner-pid $($child.Id)"
        Invoke-UpdateUser {
            $readyPath = Join-Path $Root "service-ready-$Phase"
            if (Test-Path -LiteralPath $readyPath) { Assert-OrdinaryPath $readyPath }
            Set-Content -LiteralPath $readyPath -Value $child.Id -Encoding ASCII
        }
        $deadline = [DateTime]::UtcNow.AddSeconds(60)
        while ([DateTime]::UtcNow -lt $deadline -and !$child.HasExited) {
            try {
                $result = Invoke-UpdateUser {
                    if (Test-Path -LiteralPath $receipt) { Get-UpdateJson $receipt }
                }
            } catch { Start-Sleep -Milliseconds 250; continue }
            if ($null -ne $result) {
                if ($result.id -eq $Transaction.id -and $result.pid -eq $child.Id -and $result.phase -eq $Phase) {
                    if ($result.state -eq 'cancelled' -or
                        ($Transaction.running -and $result.state -eq 'connected') -or
                        (!$Transaction.running -and $result.state -eq 'stopped')) {
                        $lease.KeepRunning()
                        return $result.state
                    }
                    if ($result.state -eq 'failed') { throw 'Application connectivity validation failed' }
                }
            }
            Start-Sleep -Milliseconds 250
        }
        throw 'Application reconnect deadline exceeded'
    } catch {
        if (!$child.HasExited -and $child.CloseMainWindow()) { $null = $child.WaitForExit(10000) }
        $lease.Stop()
        throw
    } finally { $lease.Dispose() }
}

function Get-UpdateJson([string]$Path) {
    Assert-OrdinaryPath $Path
    return Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
}

function Get-UpdateHandoff([string]$Root, [string]$Id, [int]$OwnerPid) {
    $path = Join-Path $Root 'handoff.json'
    if (!(Test-Path -LiteralPath $path)) { return 'none' }
    $handoff = Get-UpdateJson $path
    if ($handoff.id -cne $Id -or $handoff.pid -ne $OwnerPid) { throw 'Invalid update handoff' }
    return $handoff.state
}

function Invoke-UpdateTransaction([string]$Id, [string]$Digest, [int]$OwnerPid) {
    if ($Id -cnotmatch '^[a-f0-9]{32}$' -or $Digest -cnotmatch '^[a-f0-9]{64}$' -or $OwnerPid -le 0) { throw 'Invalid update transaction identity' }
    $parent = [Diagnostics.Process]::GetProcessById($OwnerPid)
    $app = $parent.MainModule.FileName
    $null = $parent.Handle
    $installDir = Split-Path -Parent $app
    if ([IO.Path]::GetFileName($app) -ine 'FlClash.exe' -or
        $env:FLCLASH_UPDATE_HELPER_EXE -ine (Get-ContainedPath $installDir 'FlClashHelperService.exe')) { throw 'Updating process identity mismatch' }
    Assert-OrdinaryPath $installDir
    $area = Get-UpdateWorkArea
    $work = New-UpdateWorkDirectory $area
    $oldTemp, $oldTmp = $env:TEMP, $env:TMP
    $env:TEMP = $work
    $env:TMP = $work
    $resolved = [IO.Path]::GetFullPath($work)
    $preserveWork = $false
    try {
        Open-UpdateOwner $parent
        Assert-UpdateOwnerLaunch
        Invoke-StagedUpdate $Id $Digest $parent $installDir $work ([ref]$preserveWork)
    } finally {
        $env:TEMP, $env:TMP = $oldTemp, $oldTmp
        $leaf = [IO.Path]::GetFileName($resolved)
        if (!$preserveWork -and $leaf -match '^FlClash-Update-[a-f0-9]{32}$' -and $resolved -eq (Get-ContainedPath $area $leaf)) {
            Assert-OrdinaryPath $resolved
            Remove-Item -LiteralPath $resolved -Recurse -Force
        }
    }
}

function Invoke-StagedUpdate([string]$Id, [string]$Digest, $Parent, [string]$InstallDir, [string]$Work, [ref]$PreserveWork) {
    $root = Join-Path $env:LOCALAPPDATA "com.follow\clash\update-recovery\$Id"
    $transaction = Invoke-UpdateUser { Get-UpdateJson (Join-Path $root 'transaction.json') }
    if ($transaction.id -cne $Id -or $transaction.version -ne 1 -or $transaction.parentPid -ne $Parent.Id -or
        $transaction.installDir -ine $InstallDir -or $transaction.installerSha256 -ine $Digest) { throw 'Invalid transaction manifest' }
    $dataDir = [IO.Path]::GetFullPath((Join-Path $env:APPDATA 'com.follow\clash'))
    if (![IO.Path]::GetFullPath($transaction.dataDir).Equals($dataDir,[StringComparison]::OrdinalIgnoreCase)) { throw 'Unexpected application data directory' }
    $null = Get-InstalledUpdateHelper $InstallDir
    $installer = Get-ContainedPath $Work 'installer.exe'
    $source = Get-ContainedPath $root 'installer.exe'
    $stream = Invoke-UpdateUser { Assert-OrdinaryPath $source; [IO.File]::OpenRead($source) }
    try {
        $destination = [IO.File]::Open($installer,[IO.FileMode]::CreateNew)
        try { $stream.CopyTo($destination) } finally { $destination.Dispose() }
    } finally { $stream.Dispose() }
    if ((Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash -ine $Digest) { throw 'Installer checksum mismatch' }
    $oldProgram = Join-Path $Work 'program'
    $oldData = Join-Path $root 'config'
    $database = Get-ContainedPath $oldData 'database.sqlite'
    Copy-UpdateTree $transaction.installDir $oldProgram
    $programHashes = Get-UpdateTreeHashes $oldProgram
    $dataHashes = Invoke-UpdateUser {
        Assert-OrdinaryPath $database
        if ((Get-Item -LiteralPath $database).Length -eq 0) { throw 'Consistent database snapshot missing' }
        Copy-UpdateTree $dataDir $oldData @('database.sqlite','database.sqlite-wal','database.sqlite-shm','FlClash.lock','cache.db')
        Get-UpdateTreeHashes $oldData
    }
    Write-UpdateStatus $root 'ready'
    if (!(Wait-UpdateProcess $Parent 30)) { Write-UpdateStatus $root 'aborted'; return }
    $handoff = Invoke-UpdateUser { Get-UpdateHandoff $root $Id $Parent.Id }
    if ($handoff -eq 'quiescing') {
        Remove-UpdateHelper $InstallDir
        $result = Start-UpdateApplication $root $transaction 'rollback'
        Write-UpdateStatus $root 'rolled-back' $result
        return
    }
    if ($handoff -ne 'committed') { Write-UpdateStatus $root 'aborted'; return }
    $PreserveWork.Value = $true
    $installerProcess = $null
    try {
        Write-UpdateStatus $root 'installing'
        $installerProcess = Start-UpdatePrivilegedChild $installer "/SILENT /SUPPRESSMSGBOXES /NORESTART /NOCLOSEAPPLICATIONS /NORESTARTAPPLICATIONS /RESTARTEXITCODE=9 /SP- /DIR=`"$InstallDir`" /updatefrom=$($Parent.Id) /watchupdate=$Id"
        if (!(Wait-UpdateProcess $installerProcess.Process 120)) { throw 'Installer deadline exceeded' }
        if ($installerProcess.Process.ExitCode -ne 0) { throw 'Installer failed' }
        $installerProcess.Stop()
        $result = Start-UpdateApplication $root $transaction 'candidate'
        Write-UpdateStatus $root 'committed' $result
    } catch {
        Write-UpdateStatus $root 'rolling-back'
        if ($null -ne $installerProcess) { $installerProcess.Stop() }
        Remove-UpdateHelper $InstallDir
        Assert-UpdateTree $oldProgram $programHashes
        Invoke-UpdateUser { Assert-UpdateTree $oldData $dataHashes }
        Restore-UpdateTree $oldProgram $InstallDir $programHashes
        Invoke-UpdateUser { Restore-UpdateTree $oldData $dataDir $dataHashes }
        $result = Start-UpdateApplication $root $transaction 'rollback'
        Write-UpdateStatus $root 'rolled-back' $result
    } finally { if ($null -ne $installerProcess) { $installerProcess.Dispose() } }
    $PreserveWork.Value = $false
}

if ($MyInvocation.InvocationName -ne '.') {
    try { Invoke-UpdateTransaction $TransactionId $InstallerSha256 $ParentPid }
    catch {
        if ($null -ne $script:UpdateOwnerToken -and $TransactionId -cmatch '^[a-f0-9]{32}$') {
            $root = Join-Path $env:LOCALAPPDATA "com.follow\clash\update-recovery\$TransactionId"
            if (Test-Path -LiteralPath $root) { Write-UpdateStatus $root 'failed' }
        }
        exit 1
    } finally {
        if ($null -ne $script:UpdateOwnerToken) { $script:UpdateOwnerToken.Dispose() }
    }
}
