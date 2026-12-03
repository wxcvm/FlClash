import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as path;
import 'package:win32/win32.dart';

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
    this.isElevated = _isElevated,
    this.fileExists = _fileExists,
    this.appRunning = _appRunning,
    this.portListening = _portListening,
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
    if (port < 1 || port > 65535 || !isCurrent()) {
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
      final proxy = 'http://127.0.0.1:$port';
      await start(
        alias,
        [
          '--proxy-server=$proxy',
          '--proxy-bypass-list=localhost;127.0.0.1;[::1]',
          // Match the packaged notification entry's Chromium instance.
          '--user-data-dir=$profile',
        ],
        {
          'HTTP_PROXY': proxy,
          'HTTPS_PROXY': proxy,
          'ALL_PROXY': proxy,
          'NO_PROXY': 'localhost,127.0.0.1,::1',
        },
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

  static bool _isElevated() {
    if (!Platform.isWindows) return false;
    return using((arena) {
      final handle = arena<Pointer>();
      final opened = OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, handle);
      if (!opened.value) {
        throw ProcessException('OpenProcessToken', const [], '', opened.error);
      }
      final token = HANDLE(handle.value);
      try {
        final elevation = arena<TOKEN_ELEVATION>();
        final read = GetTokenInformation(
          token,
          TokenElevation,
          elevation,
          sizeOf<TOKEN_ELEVATION>(),
          arena<Uint32>(),
        );
        if (!read.value) {
          throw ProcessException(
            'GetTokenInformation',
            const [],
            '',
            read.error,
          );
        }
        return elevation.ref.TokenIsElevated != 0;
      } finally {
        CloseHandle(token);
      }
    });
  }

  // App execution aliases are reparse points, not regular Dart File entries.
  static Future<bool> _fileExists(String executable) async {
    if (!Platform.isWindows) return false;
    final native = executable.toNativeUtf16();
    try {
      return GetFileAttributes(PCWSTR(native)).value != 0xffffffff;
    } finally {
      calloc.free(native);
    }
  }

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

  static Future<bool> _portListening(int port) async {
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(seconds: 2),
      );
      socket.destroy();
      return true;
    } on SocketException {
      return false;
    }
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
