$ErrorActionPreference = 'Stop'
$repo = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
$script = Join-Path $repo 'services\helper\src\update_watchdog.ps1'
. $script -TransactionId fixture
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('flclash-watchdog-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $fixture | Out-Null
$originalLocal = $env:LOCALAPPDATA
$originalRoaming = $env:APPDATA

function Assert-Equal($Actual, $Expected) {
    if ($Actual -ne $Expected) { throw "Expected [$Expected], received [$Actual]" }
}

function Assert-Throws([scriptblock]$Action) {
    $thrown = $false
    try { & $Action } catch { $thrown = $true }
    if (!$thrown) { throw 'Expected rejection' }
}

$source = @'
using System;
using System.IO;
using System.Diagnostics;
using System.Reflection;
using System.Threading;
public class PROGRAM_NAME {
    public static int Main(string[] args) {
        string self = Assembly.GetExecutingAssembly().Location;
        string name = Path.GetFileName(self);
        string mode = Environment.GetEnvironmentVariable("FLCLASH_FIXTURE_MODE");
        if (name == "FlClashHelperService.exe") return 0;
        if (name == "installer.exe") {
            if (mode == "installer-failure") return 17;
            string install = null;
            foreach (string a in args) if (a.StartsWith("/DIR=")) install = a.Substring(5);
            File.Copy(Path.Combine(Path.GetDirectoryName(self),"candidate.exe"),Path.Combine(install,"FlClash.exe"),true);
            File.WriteAllText(Path.Combine(Environment.GetEnvironmentVariable("APPDATA"),"com.follow","clash","database.sqlite"),"migrated-db");
            File.WriteAllText(Path.Combine(install,"candidate-only.dll"),"new-library");
            File.WriteAllText(Path.Combine(Environment.GetEnvironmentVariable("APPDATA"),"com.follow","clash","candidate-only.json"),"new-config");
            return 0;
        }
        string id = null, phase = null;
        foreach (string a in args) {
            if (a.StartsWith("--resume-update=")) id = a.Substring(16);
            if (a.StartsWith("--update-phase=")) phase = a.Substring(15);
        }
        if (id != null) {
            string root = Path.Combine(Environment.GetEnvironmentVariable("LOCALAPPDATA"),"com.follow","clash","update-recovery",id);
            while (!File.Exists(Path.Combine(root,"service-ready-"+phase))) Thread.Sleep(25);
            string state = mode == "candidate-failure" && phase == "candidate" ? "failed" : mode == "stopped" ? "stopped" : "connected";
            File.WriteAllText(Path.Combine(root,"receipt-"+phase+".json"),"{\"id\":\""+id+"\",\"phase\":\""+phase+"\",\"state\":\""+state+"\",\"pid\":"+Process.GetCurrentProcess().Id+"}");
        }
        Thread.Sleep(Timeout.Infinite);
        return 0;
    }
}
'@

try {
    Assert-Throws { Get-ContainedPath $fixture '..\escape' }
    Assert-Throws { Get-ContainedPath $fixture 'C:\escape' }
    Assert-Throws { Invoke-UpdateTransaction '..\escape' }
    $oldExe = Join-Path $fixture 'old.exe'
    $newExe = Join-Path $fixture 'new.exe'
    Add-Type -TypeDefinition ($source.Replace('PROGRAM_NAME','OldFixture')) -OutputType ConsoleApplication -OutputAssembly $oldExe
    Add-Type -TypeDefinition ($source.Replace('PROGRAM_NAME','NewFixture')) -OutputType ConsoleApplication -OutputAssembly $newExe
    foreach ($mode in @('connected','candidate-failure','installer-failure','stopped')) {
        $case = Join-Path $fixture $mode
        $env:LOCALAPPDATA = Join-Path $case 'local'
        $env:APPDATA = Join-Path $case 'roaming'
        $env:FLCLASH_FIXTURE_MODE = $mode
        $id = [Guid]::NewGuid().ToString('N')
        $root = Join-Path $env:LOCALAPPDATA "com.follow\clash\update-recovery\$id"
        $data = Join-Path $env:APPDATA 'com.follow\clash'
        $install = Join-Path $case 'install'
        foreach ($dir in @($root,$data,$install,(Join-Path $root 'config'))) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Copy-Item -LiteralPath $oldExe -Destination (Join-Path $install 'FlClash.exe')
        Copy-Item -LiteralPath $oldExe -Destination (Join-Path $install 'FlClashHelperService.exe')
        Copy-Item -LiteralPath $newExe -Destination (Join-Path $root 'installer.exe')
        Copy-Item -LiteralPath $newExe -Destination (Join-Path $root 'candidate.exe')
        [IO.File]::WriteAllText((Join-Path $data 'database.sqlite'),'original-db')
        [IO.File]::WriteAllText((Join-Path $root 'config\database.sqlite'),'original-db')
        [IO.File]::WriteAllText((Join-Path $data 'shared_preferences.json'),'original-preferences')
        $parent = Invoke-UpdateProcess (Join-Path $install 'FlClash.exe') ''
        $job = $null
        try {
            @{version=1;id=$id;parentPid=$parent.Id;installDir=$install;dataDir=$data;running=($mode -ne 'stopped');installerSha256=(Get-FileHash -LiteralPath (Join-Path $root 'installer.exe') -Algorithm SHA256).Hash} |
                ConvertTo-Json | Set-Content -LiteralPath (Join-Path $root 'transaction.json') -Encoding UTF8
            $job = Start-Job -ArgumentList $script,$id,$env:LOCALAPPDATA,$env:APPDATA,$mode -ScriptBlock {
                param($Script,$Id,$Local,$Roaming,$Mode)
                $env:LOCALAPPDATA=$Local; $env:APPDATA=$Roaming; $env:FLCLASH_FIXTURE_MODE=$Mode
                . $Script -TransactionId fixture
                function Remove-UpdateHelper([string]$InstallDir) {}
                Invoke-UpdateTransaction $Id
            }
            $deadline = [DateTime]::UtcNow.AddSeconds(20)
            do {
                Start-Sleep -Milliseconds 100
                if ($job.State -eq 'Failed') { Receive-Job $job; throw 'Fixture watcher failed before arming' }
                $status = if (Test-Path -LiteralPath (Join-Path $root 'status.json')) { Get-Content -LiteralPath (Join-Path $root 'status.json') -Raw | ConvertFrom-Json } else { $null }
            } while ($status.state -ne 'ready' -and [DateTime]::UtcNow -lt $deadline)
            Assert-Equal $status.state 'ready'
            $parent.Kill()
            $null = $parent.WaitForExit(5000)
            $null = Wait-Job $job -Timeout 40
            Receive-Job $job -ErrorAction Stop
            Assert-Equal $job.State 'Completed'
            $status = Get-Content -LiteralPath (Join-Path $root 'status.json') -Raw | ConvertFrom-Json
            $expected = if ($mode -in @('candidate-failure','installer-failure')) { 'rolled-back' } else { 'committed' }
            Assert-Equal $status.state $expected
            if ($expected -eq 'rolled-back') {
                Assert-Equal ([IO.File]::ReadAllText((Join-Path $data 'database.sqlite'))) 'original-db'
                Assert-Equal ((Get-FileHash -LiteralPath (Join-Path $install 'FlClash.exe')).Hash) ((Get-FileHash -LiteralPath $oldExe).Hash)
                Assert-Equal (Test-Path -LiteralPath (Join-Path $install 'candidate-only.dll')) $false
                Assert-Equal (Test-Path -LiteralPath (Join-Path $data 'candidate-only.json')) $false
            }
            Write-Output "PASS offline update: $mode"
        } finally {
            if ($job) { Stop-Job $job -ErrorAction SilentlyContinue; Remove-Job $job -Force }
            Stop-TransactionChild $parent
            foreach ($receipt in Get-ChildItem -LiteralPath $root -Filter 'receipt-*.json') {
                $record = Get-Content -LiteralPath $receipt.FullName -Raw | ConvertFrom-Json
                try {
                    $owned = [Diagnostics.Process]::GetProcessById([int]$record.pid)
                    if ($owned.MainModule.FileName -eq (Join-Path $install 'FlClash.exe')) { Stop-TransactionChild $owned }
                } catch {}
            }
        }
    }
    $hashRoot = Join-Path $fixture 'hash-test'
    New-Item -ItemType Directory -Path $hashRoot | Out-Null
    [IO.File]::WriteAllText((Join-Path $hashRoot 'file'),'original')
    $hashes = Get-UpdateTreeHashes $hashRoot
    [IO.File]::WriteAllText((Join-Path $hashRoot 'file'),'modified')
    Assert-Throws { Assert-UpdateTree $hashRoot $hashes }
    [IO.File]::WriteAllText((Join-Path $hashRoot 'file'),'original')
    [IO.File]::WriteAllText((Join-Path $hashRoot 'injected'),'unexpected')
    Assert-Throws { Assert-UpdateTree $hashRoot $hashes }
    Write-Output 'PASS path confinement and snapshot integrity'
} finally {
    $env:LOCALAPPDATA = $originalLocal
    $env:APPDATA = $originalRoaming
    Remove-Item Env:FLCLASH_FIXTURE_MODE -ErrorAction SilentlyContinue
    $absolute = [IO.Path]::GetFullPath($fixture)
    $expectedRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\flclash-watchdog-'
    if (!$absolute.StartsWith($expectedRoot,[StringComparison]::OrdinalIgnoreCase)) { throw 'Unexpected fixture cleanup root' }
    Remove-Item -LiteralPath $absolute -Recurse -Force
}
