import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import '../../common/file.dart';

enum EdgeProxyStatus { off, on, pending, conflict, ownedConflict }

final class EdgeProxySnapshot {
  const EdgeProxySnapshot({
    this.userPolicy,
    this.startup,
    this.conflict = false,
  });

  final String? userPolicy;
  final String? startup;
  final bool conflict;
}

abstract interface class EdgeProxyRegistry {
  Future<EdgeProxySnapshot> read();
  Future<void> setPolicy(String value);
  Future<void> setStartup(String value);
  Future<void> removePolicy(String expected);
  Future<void> removeStartup(String expected);
}

final class PersistentEdgeProxy {
  PersistentEdgeProxy(this.registry, this.journal);

  final EdgeProxyRegistry registry;
  final Future<File> Function() journal;
  Future<void> _queue = Future.value();

  Future<({int port, String startup})?> _readIntent(File file) async {
    if (!await file.exists()) return null;
    if (await file.length() <= 4096) {
      final value = jsonDecode(await file.readAsString());
      if (value case {
        'version': 1,
        'port': final int port,
        'startup': final String startup,
      } when port > 0 && port <= 65535 && startup.isNotEmpty) {
        return (port: port, startup: startup);
      }
    }
    throw const FormatException('Invalid Edge proxy journal');
  }

  static String policy(int port) => jsonEncode({
    'ProxyMode': 'fixed_servers',
    'ProxyServer': 'http://127.0.0.1:$port',
    'ProxyBypassList': 'localhost;127.0.0.1;[::1]',
  });

  Future<EdgeProxyStatus> status() async {
    await _queue;
    final snapshot = await registry.read();
    final intent = await _readIntent(await journal());
    if (intent == null) {
      return snapshot.conflict ||
              snapshot.userPolicy != null ||
              snapshot.startup != null
          ? EdgeProxyStatus.conflict
          : EdgeProxyStatus.off;
    }
    final current = snapshot.userPolicy;
    final run = snapshot.startup;
    if (snapshot.conflict ||
        (current != null && current != policy(intent.port)) ||
        (run != null && run != intent.startup)) {
      return EdgeProxyStatus.ownedConflict;
    }
    return current != null && run != null
        ? EdgeProxyStatus.on
        : EdgeProxyStatus.pending;
  }

  Future<void> enable(int port, String startup) => _serialize(() async {
    if (port <= 0 || port > 65535 || startup.isEmpty || startup.length > 260) {
      throw const FormatException('Invalid private proxy endpoint');
    }
    final snapshot = await registry.read();
    final file = await journal();
    final saved = await _readIntent(file);
    final desired = policy(port);
    if (snapshot.conflict ||
        (snapshot.userPolicy != null &&
            (saved == null || snapshot.userPolicy != desired)) ||
        (snapshot.startup != null &&
            (saved == null || snapshot.startup != startup)) ||
        (saved != null && (saved.port != port || saved.startup != startup))) {
      throw StateError('Existing proxy policy or logon entry is not owned');
    }
    await file.writeAsStringAtomically(
      jsonEncode({'version': 1, 'port': port, 'startup': startup}),
    );
    if (snapshot.startup == null) await registry.setStartup(startup);
    if (snapshot.userPolicy == null) await registry.setPolicy(desired);
  });

  Future<void> disable() => _serialize(() async {
    final file = await journal();
    final intent = await _readIntent(file);
    if (intent == null) return;
    await registry.removePolicy(policy(intent.port));
    await registry.removeStartup(intent.startup);
    await file.delete();
  });

  Future<void> _serialize(Future<void> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

final class WindowsEdgeProxyRegistry implements EdgeProxyRegistry {
  const WindowsEdgeProxyRegistry({
    this.policyKey = r'Software\Policies\Microsoft\Edge',
    this.startupKey = r'Software\Microsoft\Windows\CurrentVersion\Run',
  });

  final String policyKey;
  final String startupKey;
  static const _startupName = 'FlClash Independent Proxy';

  static String? startupCommand(Map<String, String> environment) {
    final local = environment['LOCALAPPDATA'];
    final system = environment['SystemRoot'];
    if (local == null ||
        system == null ||
        !path.windows.isAbsolute(local) ||
        !path.windows.isAbsolute(system) ||
        local.contains('"') ||
        system.contains('"')) {
      return null;
    }
    final exe = path.windows.join(
      system,
      'System32',
      'WindowsPowerShell',
      'v1.0',
      'powershell.exe',
    );
    final script = path.windows.join(
      local,
      'CodexEgress',
      'Start-CodexEgress.ps1',
    );
    return '"$exe" -NoProfile -NonInteractive -WindowStyle Hidden '
        '-ExecutionPolicy RemoteSigned -File "$script" -Endpoint';
  }

  @override
  Future<EdgeProxySnapshot> read() async {
    final output = await _invoke('read');
    return EdgeProxySnapshot(
      userPolicy: output['policy'] as String?,
      startup: output['startup'] as String?,
      conflict: output['conflict'] == true,
    );
  }

  @override
  Future<void> setPolicy(String value) async {
    await _invoke('setPolicy', value);
  }

  @override
  Future<void> setStartup(String value) async {
    await _invoke('setStartup', value);
  }

  @override
  Future<void> removePolicy(String expected) async {
    await _invoke('removePolicy', expected);
  }

  @override
  Future<void> removeStartup(String expected) async {
    await _invoke('removeStartup', expected);
  }

  Future<Map<String, dynamic>> _invoke(String action, [String? value]) async {
    final system = Platform.environment['SystemRoot'];
    if (!Platform.isWindows ||
        system == null ||
        !path.windows.isAbsolute(system)) {
      throw const ProcessException('powershell.exe', [], 'Requires Windows');
    }
    final executable = path.windows.join(
      system,
      'System32',
      'WindowsPowerShell',
      'v1.0',
      'powershell.exe',
    );
    final request = base64Encode(
      utf8.encode(
        jsonEncode({
          'action': action,
          'value': value,
          'policyKey': policyKey,
          'startupKey': startupKey,
          'startupName': _startupName,
        }),
      ),
    );
    final script = "\$encoded = '$request'\n$_registryScript";
    final encoded = base64Encode([
      for (final unit in script.codeUnits) ...[unit & 255, unit >> 8],
    ]);
    final process = await Process.run(
      executable,
      [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-EncodedCommand',
        encoded,
      ],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    ).timeout(const Duration(seconds: 12));
    if (process.exitCode != 0) {
      throw ProcessException(
        executable,
        const [],
        'Registry policy operation failed',
        process.exitCode,
      );
    }
    return (jsonDecode(process.stdout as String) as Map)
        .cast<String, dynamic>();
  }

  static const _registryScript = r'''
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$req = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($encoded)) | ConvertFrom-Json
$opts = [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames
$views = @([Microsoft.Win32.RegistryView]::Default)
if ([Environment]::Is64BitOperatingSystem) { $views = @([Microsoft.Win32.RegistryView]::Registry64,[Microsoft.Win32.RegistryView]::Registry32) }
$primary = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::CurrentUser,$views[0])
function OwnString($key,$name) {
    if ($key -and $key.GetValueNames() -contains $name -and $key.GetValueKind($name) -eq [Microsoft.Win32.RegistryValueKind]::String) {
        return [string]$key.GetValue($name,$null,$opts)
    }
    return $null
}
try {
    if ($req.action -eq 'read') {
        $out = @{ policy=$null; startup=$null; conflict=$false }
        $policy = $primary.OpenSubKey($req.policyKey)
        $run = $primary.OpenSubKey($req.startupKey)
        try {
            $out.policy = OwnString $policy 'ProxySettings'
            $out.startup = OwnString $run $req.startupName
            if ($policy -and $policy.GetValueNames() -contains 'ProxySettings' -and $null -eq $out.policy) { $out.conflict = $true }
            if ($run -and $run.GetValueNames() -contains $req.startupName -and $null -eq $out.startup) { $out.conflict = $true }
        } finally { if($policy){$policy.Dispose()}; if($run){$run.Dispose()} }
        foreach($view in $views) {
            foreach($hive in @([Microsoft.Win32.RegistryHive]::CurrentUser,[Microsoft.Win32.RegistryHive]::LocalMachine)) {
                $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive,$view)
                try {
                    foreach($sub in @($req.policyKey, ($req.policyKey + '\Recommended'))) {
                        $key = $base.OpenSubKey($sub)
                        if (!$key) { continue }
                        try {
                            foreach($name in $key.GetValueNames()) {
                                if ($name -notmatch '^(Proxy|CloudPolicy|CloudManagement)') { continue }
                                if ($hive -eq [Microsoft.Win32.RegistryHive]::CurrentUser -and $sub -eq $req.policyKey -and $name -eq 'ProxySettings' -and (OwnString $key $name) -ceq $out.policy -and $null -ne $out.policy) { continue }
                                $out.conflict = $true
                            }
                        } finally { $key.Dispose() }
                    }
                } finally { $base.Dispose() }
            }
        }
        $out | ConvertTo-Json -Compress
    } else {
        $sub = $req.policyKey; $name = 'ProxySettings'
        if ($req.action -in @('setStartup','removeStartup')) { $sub = $req.startupKey; $name = $req.startupName }
        if ($req.action -in @('setPolicy','setStartup')) {
            $key = $primary.CreateSubKey($sub)
            try {
                if ($key.GetValueNames() -contains $name) { throw 'Value was created by another writer' }
                $key.SetValue($name,[string]$req.value,[Microsoft.Win32.RegistryValueKind]::String)
            } finally { $key.Dispose() }
        } elseif ($req.action -in @('removePolicy','removeStartup')) {
            $key = $primary.OpenSubKey($sub,$true)
            if($key){try{ if((OwnString $key $name) -ceq $req.value){$key.DeleteValue($name,$false)} }finally{$key.Dispose()}}
        } else { throw 'Unknown operation' }
        '{}'
    }
} finally { $primary.Dispose() }
''';
}
