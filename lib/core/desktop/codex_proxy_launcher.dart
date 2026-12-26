import 'dart:io';

import 'package:path/path.dart' as path;

import 'loopback_proxy.dart';
import 'windows_launch.dart';

enum CodexProxyLaunchResult {
  requested,
  unavailable,
  aliasMissing,
  standardUserRequired,
  alreadyRunning,
  failed,
}

class CodexProxyLauncher {
  const CodexProxyLauncher({
    this.localAppData = _localAppData,
    this.roamingAppData = _roamingAppData,
    this.isElevated = isWindowsProcessElevated,
    this.fileExists = windowsExecutableExists,
    this.appRunning = _appRunning,
    this.portListening = LoopbackProxy.isListening,
    this.start = _start,
  });

  final String? Function() localAppData;
  final String? Function() roamingAppData;
  final bool Function() isElevated;
  final Future<bool> Function(String) fileExists;
  final Future<bool> Function() appRunning;
  final Future<bool> Function(int) portListening;
  final Future<void> Function(String, List<String>, Map<String, String>) start;

  Future<CodexProxyLaunchResult> launch({
    required int port,
    required bool Function() isCurrent,
  }) async {
    final proxy = LoopbackProxy(port);
    if (!proxy.isValid || !isCurrent()) {
      return CodexProxyLaunchResult.unavailable;
    }
    final root = localAppData();
    if (root == null || !path.windows.isAbsolute(root)) {
      return CodexProxyLaunchResult.aliasMissing;
    }
    final alias = path.windows.join(
      root,
      'Microsoft',
      'WindowsApps',
      'chatgpt-desktop.exe',
    );
    try {
      if (isElevated()) return CodexProxyLaunchResult.standardUserRequired;
      if (!await fileExists(alias)) return CodexProxyLaunchResult.aliasMissing;
      if (await appRunning()) return CodexProxyLaunchResult.alreadyRunning;
      final roaming = roamingAppData();
      if (roaming == null || !path.windows.isAbsolute(roaming)) {
        return CodexProxyLaunchResult.failed;
      }
      final profile = path.windows.join(roaming, 'Codex', 'web', 'Codex');
      if (!await portListening(port) || !isCurrent()) {
        return CodexProxyLaunchResult.unavailable;
      }
      await start(
        alias,
        [
          '--proxy-server=${proxy.url}',
          '--proxy-bypass-list=localhost;127.0.0.1;[::1]',
          // Match the packaged notification entry's Chromium instance.
          '--user-data-dir=$profile',
        ],
        {...proxy.environment, 'NODE_USE_ENV_PROXY': '1'},
      );
      return CodexProxyLaunchResult.requested;
    } on ProcessException {
      return CodexProxyLaunchResult.failed;
    } on FileSystemException {
      return CodexProxyLaunchResult.failed;
    }
  }

  static String? _localAppData() => Platform.environment['LOCALAPPDATA'];
  static String? _roamingAppData() => Platform.environment['APPDATA'];

  static Future<bool> _appRunning() async {
    final root = Platform.environment['SystemRoot'];
    if (root == null || !path.windows.isAbsolute(root)) {
      throw const ProcessException('tasklist.exe', [], 'Missing SystemRoot');
    }
    final executable = path.windows.join(root, 'System32', 'tasklist.exe');
    const arguments = ['/FI', 'IMAGENAME eq ChatGPT.exe', '/FO', 'CSV', '/NH'];
    final result = await Process.run(executable, arguments);
    if (result.exitCode != 0) {
      throw ProcessException(executable, arguments, '', result.exitCode);
    }
    return RegExp(
      r'^"ChatGPT[.]exe",',
      caseSensitive: false,
      multiLine: true,
    ).hasMatch(result.stdout as String);
  }

  static Future<void> _start(
    String executable,
    List<String> arguments,
    Map<String, String> environment,
  ) async {
    await Process.start(
      executable,
      arguments,
      environment: environment,
      mode: ProcessStartMode.detached,
    );
  }
}
