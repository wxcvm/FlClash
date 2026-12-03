import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import 'loopback_proxy.dart';
import 'windows_launch.dart';

enum ProxyTerminal { powershell, windowsPowerShell, commandPrompt }

enum TerminalProxyLaunchResult {
  requested,
  unavailable,
  notInstalled,
  standardUserRequired,
  failed,
}

class TerminalProxyLauncher {
  const TerminalProxyLauncher({
    this.environment = _environment,
    this.isElevated = isWindowsProcessElevated,
    this.fileExists = windowsExecutableExists,
    this.portListening = LoopbackProxy.isListening,
    this.start = startWindowsConsole,
  });

  final Map<String, String> Function() environment;
  final bool Function() isElevated;
  final Future<bool> Function(String) fileExists;
  final Future<bool> Function(int) portListening;
  final Future<void> Function(
    String,
    List<String>,
    Map<String, String>,
    String?,
  )
  start;

  Future<TerminalProxyLaunchResult> launch(
    ProxyTerminal terminal, {
    required int port,
    required bool Function() isCurrent,
  }) async {
    final proxy = LoopbackProxy(port);
    if (!proxy.isValid || !isCurrent()) {
      return TerminalProxyLaunchResult.unavailable;
    }
    try {
      if (isElevated()) return TerminalProxyLaunchResult.standardUserRequired;
      final variables = environment();
      for (final executable in _candidates(terminal, variables)) {
        if (!await fileExists(executable)) continue;
        if (!isCurrent() || !await portListening(port) || !isCurrent()) {
          return TerminalProxyLaunchResult.unavailable;
        }
        await start(
          executable,
          _arguments(terminal),
          proxy.environment,
          _absolute(variables['USERPROFILE']),
        );
        return TerminalProxyLaunchResult.requested;
      }
      return TerminalProxyLaunchResult.notInstalled;
    } on ProcessException {
      return TerminalProxyLaunchResult.failed;
    } on FileSystemException {
      return TerminalProxyLaunchResult.failed;
    }
  }

  static Map<String, String> _environment() => Platform.environment;

  static String? _absolute(String? value) =>
      value != null && path.windows.isAbsolute(value) ? value : null;

  static Iterable<String> _candidates(
    ProxyTerminal terminal,
    Map<String, String> variables,
  ) sync* {
    final join = path.windows.join;
    if (terminal != ProxyTerminal.powershell) {
      final root = _absolute(variables['SystemRoot']);
      if (root != null) {
        yield terminal == ProxyTerminal.windowsPowerShell
            ? join(
                root,
                'System32',
                'WindowsPowerShell',
                'v1.0',
                'powershell.exe',
              )
            : join(root, 'System32', 'cmd.exe');
      }
      return;
    }
    final seen = <String>{};
    final programFiles = {
      _absolute(variables['ProgramW6432']),
      _absolute(variables['ProgramFiles']),
    };
    final local = _absolute(variables['LOCALAPPDATA']);
    final directories = [
      for (final root in programFiles)
        if (root != null) join(root, 'PowerShell', '7'),
      ...(variables['PATH'] ?? '').split(';'),
      if (local != null) join(local, 'Microsoft', 'WindowsApps'),
    ];
    for (final directory in directories) {
      final root = _absolute(directory);
      if (root != null &&
          seen.add(path.windows.normalize(root).toLowerCase())) {
        yield join(root, 'pwsh.exe');
      }
    }
  }

  static List<String> _arguments(ProxyTerminal terminal) => switch (terminal) {
    ProxyTerminal.powershell => const ['-NoLogo'],
    ProxyTerminal.commandPrompt => const ['/D'],
    ProxyTerminal.windowsPowerShell => [
      '-NoLogo',
      '-NoExit',
      '-EncodedCommand',
      base64Encode([
        for (final unit in _legacyProxyBootstrap.codeUnits) ...[
          unit & 0xff,
          unit >> 8,
        ],
      ]),
    ],
  };

  static const _legacyProxyBootstrap = r'''
[System.Net.WebRequest]::DefaultWebProxy = [System.Net.WebProxy]::new(
  [uri]$env:HTTP_PROXY, $false,
  [string[]]@('^https?://(?:localhost|127\.0\.0\.1|\[::1\])(?::[0-9]+)?$')
)
''';
}
