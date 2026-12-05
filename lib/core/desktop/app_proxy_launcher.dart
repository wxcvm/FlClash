import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as path;

import '../../common/file.dart';
import 'loopback_proxy.dart';
import 'windows_launch.dart';

enum AppProxyMode { environment, chromium }

enum AppProxyRoute { mihomo, native, independent }

final class AppProxyEntry {
  const AppProxyEntry({
    required this.id,
    required this.name,
    required this.executable,
    required this.mode,
    required this.route,
  });

  static String newId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();
  }

  final String id;
  final String name;
  final String executable;
  final AppProxyMode mode;
  final AppProxyRoute route;

  static bool isLocalExe(String value) =>
      RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(value) &&
      !RegExp(r'[\x00-\x1f<>"|?*]').hasMatch(value) &&
      !value.substring(2).contains(':') &&
      path.windows.extension(value).toLowerCase() == '.exe';

  bool get isValid =>
      RegExp(r'^[0-9a-f]{32}$').hasMatch(id) &&
      name.trim().isNotEmpty &&
      name.length <= 80 &&
      isLocalExe(executable);

  factory AppProxyEntry.fromJson(Object? json) {
    if (json case {
      'id': final String id,
      'name': final String name,
      'executable': final String executable,
      'mode': final String mode,
      'route': final String route,
    }) {
      final modes = AppProxyMode.values.where((item) => item.name == mode);
      final routes = AppProxyRoute.values.where((item) => item.name == route);
      if (modes.isNotEmpty && routes.isNotEmpty) {
        final entry = AppProxyEntry(
          id: id,
          name: name,
          executable: executable,
          mode: modes.single,
          route: routes.single,
        );
        if (entry.isValid) return entry;
      }
    }
    throw const FormatException('Invalid application proxy entry');
  }

  Map<String, String> toJson() => {
    'id': id,
    'name': name,
    'executable': executable,
    'mode': mode.name,
    'route': route.name,
  };
}

final class AppProxyStore {
  AppProxyStore(this.directory);

  final Future<Directory> Function() directory;
  Future<void> _pending = Future.value();

  Future<File> _file() async =>
      File(path.join((await directory()).path, 'app-proxy-launcher.json'));

  Future<List<AppProxyEntry>> _read(File file) async {
    if (!await file.exists()) return const [];
    if (await file.length() > 256 * 1024) {
      throw const FormatException('Application directory is too large');
    }
    final json = jsonDecode(await file.readAsString());
    if (json case {'version': 1, 'apps': final List items}) {
      final apps = items.map(AppProxyEntry.fromJson).toList(growable: false);
      if (apps.map((app) => app.id).toSet().length == apps.length) return apps;
    }
    throw const FormatException('Invalid application directory');
  }

  Future<List<AppProxyEntry>> read() async {
    await _pending;
    return _read(await _file());
  }

  Future<List<AppProxyEntry>> save(AppProxyEntry entry) => _update((apps) {
    if (!entry.isValid) throw const FormatException('Invalid application');
    return [
      for (final app in apps)
        if (app.id == entry.id) entry else app,
      if (!apps.any((app) => app.id == entry.id)) entry,
    ];
  });

  Future<List<AppProxyEntry>> remove(String id) =>
      _update((apps) => apps.where((app) => app.id != id).toList());

  Future<List<AppProxyEntry>> _update(
    List<AppProxyEntry> Function(List<AppProxyEntry>) change,
  ) {
    final operation = _pending.then((_) async {
      final file = await _file();
      final apps = change(await _read(file));
      final encoded = jsonEncode({'version': 1, 'apps': apps});
      if (utf8.encode(encoded).length > 256 * 1024) {
        throw const FormatException('Application directory is too large');
      }
      await file.writeAsStringAtomically(encoded);
      return apps;
    });
    _pending = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }
}

enum AppProxyLaunchResult {
  requested,
  unavailable,
  notInstalled,
  standardUserRequired,
  alreadyRunning,
  failed,
}

final class AppProxyTarget {
  const AppProxyTarget(this.port, this.isCurrent);

  final int port;
  final bool Function() isCurrent;
}

final class AppProxyLauncher {
  const AppProxyLauncher({
    this.isElevated = isWindowsProcessElevated,
    this.fileExists = windowsExecutableExists,
    this.appRunning = _appRunning,
    this.portListening = LoopbackProxy.isListening,
    this.start = _start,
  });

  final bool Function() isElevated;
  final Future<bool> Function(String) fileExists;
  final Future<bool> Function(String) appRunning;
  final Future<bool> Function(int) portListening;
  final Future<void> Function(String, List<String>, Map<String, String>) start;

  Future<AppProxyLaunchResult> launch(
    AppProxyEntry entry, {
    required Future<AppProxyTarget?> Function(AppProxyRoute) selectTarget,
    required String profileRoot,
    required bool Function() isAllowed,
  }) async {
    if (!entry.isValid || !isAllowed()) {
      return AppProxyLaunchResult.unavailable;
    }
    try {
      if (isElevated()) return AppProxyLaunchResult.standardUserRequired;
      final executable = path.windows.normalize(entry.executable);
      if (!await fileExists(executable)) {
        return AppProxyLaunchResult.notInstalled;
      }
      if (await appRunning(executable)) {
        return AppProxyLaunchResult.alreadyRunning;
      }
      if (!isAllowed()) return AppProxyLaunchResult.unavailable;
      final target = await selectTarget(entry.route);
      if (target == null || !target.isCurrent()) {
        return AppProxyLaunchResult.unavailable;
      }
      final proxy = LoopbackProxy(target.port);
      if (!proxy.isValid || !await portListening(target.port)) {
        return AppProxyLaunchResult.unavailable;
      }
      if (await appRunning(executable)) {
        return AppProxyLaunchResult.alreadyRunning;
      }
      if (!isAllowed() || !target.isCurrent()) {
        return AppProxyLaunchResult.unavailable;
      }
      final arguments = <String>[];
      if (entry.mode == AppProxyMode.chromium) {
        if (!path.windows.isAbsolute(profileRoot)) {
          return AppProxyLaunchResult.failed;
        }
        arguments.addAll([
          '--proxy-server=${proxy.url}',
          '--proxy-bypass-list=localhost;127.0.0.1;[::1]',
          '--user-data-dir=${path.windows.join(profileRoot, entry.id)}',
        ]);
      }
      await start(executable, arguments, proxy.environment);
      return AppProxyLaunchResult.requested;
    } on ProcessException {
      return AppProxyLaunchResult.failed;
    } on FileSystemException {
      return AppProxyLaunchResult.failed;
    }
  }

  static Future<bool> _appRunning(String executable) async {
    final system = Platform.environment['SystemRoot'];
    if (system == null || !path.windows.isAbsolute(system)) {
      throw const ProcessException('tasklist.exe', [], 'Missing SystemRoot');
    }
    final file = path.windows.basename(executable);
    final tasklist = path.windows.join(system, 'System32', 'tasklist.exe');
    final arguments = ['/FI', 'IMAGENAME eq $file', '/FO', 'CSV', '/NH'];
    final result = await Process.run(tasklist, arguments);
    if (result.exitCode != 0) {
      throw ProcessException(tasklist, arguments, '', result.exitCode);
    }
    return RegExp(
      '^"${RegExp.escape(file)}",',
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
      workingDirectory: path.windows.dirname(executable),
      mode: ProcessStartMode.detached,
    );
  }
}

Future<int?> startIndependentAppProxy() async {
  final local = Platform.environment['LOCALAPPDATA'];
  final system = Platform.environment['SystemRoot'];
  if (local == null || system == null) return null;
  final powershell = path.windows.join(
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
  try {
    if (!await File(script).exists()) return null;
    final result = await Process.run(powershell, [
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-ExecutionPolicy',
      'RemoteSigned',
      '-File',
      script,
      '-Endpoint',
    ]).timeout(const Duration(seconds: 25));
    return result.exitCode == 0
        ? int.tryParse((result.stdout as String).trim())
        : null;
  } on Exception {
    return null;
  }
}
