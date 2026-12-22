import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'concord_session.dart';

/// A native core uses its own configuration and CLI, not FlClash's Mihomo IPC.
enum NativeCoreKind { singBox, xray, hysteria2, concord }

extension NativeCoreCommands on NativeCoreKind {
  String get label => switch (this) {
    NativeCoreKind.singBox => 'sing-box',
    NativeCoreKind.xray => 'Xray-core',
    NativeCoreKind.hysteria2 => 'Hysteria 2',
    NativeCoreKind.concord => 'Concord',
  };

  String get configFormatLabel => switch (this) {
    NativeCoreKind.singBox || NativeCoreKind.xray => 'JSON',
    NativeCoreKind.hysteria2 => 'YAML',
    NativeCoreKind.concord => 'YAML',
  };

  String get executableName => switch (this) {
    NativeCoreKind.singBox => 'sing-box',
    NativeCoreKind.xray => 'xray',
    NativeCoreKind.hysteria2 => 'hysteria',
    NativeCoreKind.concord => 'concord',
  };

  List<String> checkArguments(String configPath) => switch (this) {
    NativeCoreKind.singBox => ['check', '-c', configPath],
    NativeCoreKind.xray => ['run', '-test', '-config', configPath],
    // Hysteria has no offline config check; version verifies the binary.
    NativeCoreKind.hysteria2 => ['version'],
    NativeCoreKind.concord => ['-t', '-c', configPath],
  };

  List<String> runArguments(String configPath) => switch (this) {
    NativeCoreKind.singBox => ['run', '-c', configPath],
    NativeCoreKind.xray => ['run', '-config', configPath],
    NativeCoreKind.hysteria2 => ['client', '-c', configPath],
    NativeCoreKind.concord => [
      'run',
      '-c',
      configPath,
      '-d',
      p.dirname(configPath),
    ],
  };
}

final class NativeCoreSpec {
  final NativeCoreKind kind;
  final String executable;
  final String configPath;
  final Map<String, String> selection;
  final int? profileId;
  final String? tailnetHome;
  final String? concordHome;
  final bool suppressProcessOutput;

  const NativeCoreSpec({
    required this.kind,
    required this.executable,
    required this.configPath,
    this.selection = const {},
    this.profileId,
    this.tailnetHome,
    this.concordHome,
    this.suppressProcessOutput = false,
  });

  bool get logsProcessOutput => tailnetHome == null && !suppressProcessOutput;

  String get absoluteConfigPath => p.absolute(configPath);

  String get workingDirectory => p.dirname(absoluteConfigPath);
}

final class NativeCoreValidation {
  final bool valid;
  final String details;

  const NativeCoreValidation({required this.valid, required this.details});
}

/// Emitted once when the owned child exits. A requested stop is not a crash.
final class NativeCoreExit {
  final NativeCoreKind kind;
  final int code;
  final bool expected;

  const NativeCoreExit({
    required this.kind,
    required this.code,
    required this.expected,
  });
}

typedef NativeCoreRun =
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
    });

typedef NativeCoreStart =
    Future<Process> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
    });

typedef NativeConcordAttach =
    Future<ConcordSession> Function(
      ServerSocket listener,
      Process child, {
      required String home,
      required String config,
      required Map<String, String> selection,
    });

/// Runs an optional desktop core with its native JSON or YAML configuration.
/// The application must coordinate network ownership before calling start().
/// It never changes system proxy, DNS or TUN settings on its own.
final class NativeCoreRuntime {
  final NativeCoreRun? _run;
  final NativeCoreStart _startCheck;
  final Duration validationTimeout;
  bool _checking = false;
  Process? _checker;
  final NativeCoreStart _start;
  final NativeConcordAttach attachConcord;
  final Duration attachCleanupTimeout;
  final StreamController<String> _logs = StreamController<String>.broadcast();
  final StreamController<NativeCoreExit> _exits =
      StreamController<NativeCoreExit>.broadcast();
  Process? _process;
  NativeCoreKind? _activeKind;
  NativeCoreSpec? _activeSpec;
  final _sessions = StreamController<ConcordSession?>.broadcast();
  Stream<ConcordSession?> get sessions => _sessions.stream;
  ConcordSession? _concord;
  ConcordSession? get concord => _concord;

  Future<void> closeTrackedConnection(
    String id,
    Future<void> Function(String) closeMihomo,
  ) async {
    final session = _concord;
    if (session != null) return session.requests.closeOne(id);
    if (!id.startsWith('concord:')) await closeMihomo(id);
  }

  bool _starting = false;
  bool _stopping = false;
  bool _nativeMode = false;

  NativeCoreRuntime({
    NativeCoreRun? run,
    NativeCoreStart startCheck = Process.start,
    this.validationTimeout = const Duration(seconds: 15),
    NativeCoreStart start = Process.start,
    this.attachConcord = ConcordSession.attach,
    this.attachCleanupTimeout = const Duration(seconds: 5),
  }) : _run = run,
       _startCheck = startCheck,
       _start = start;

  Stream<String> get logs => _logs.stream;

  Stream<NativeCoreExit> get exits => _exits.stream;

  NativeCoreKind? get activeKind => _activeKind;

  NativeCoreSpec? get activeSpec => _activeSpec;

  bool get isRunning => _process != null;

  bool get blocksMihomoStart => _nativeMode || isRunning;

  /// Held by the handoff while a native process owns or is acquiring routes.
  void setNativeMode(bool active) => _nativeMode = active;

  Future<NativeCoreValidation> validate(NativeCoreSpec spec) async {
    if (!await File(spec.absoluteConfigPath).exists()) {
      return NativeCoreValidation(
        valid: false,
        details: 'Config file not found: ${spec.absoluteConfigPath}',
      );
    }
    // Hysteria uses YAML rather than Mihomo/sing-box/Xray JSON. Its CLI
    // has no offline config-check subcommand, so verify basic YAML here and
    // use the harmless version command to verify the executable.
    if (spec.kind == NativeCoreKind.hysteria2) {
      try {
        final yaml = loadYaml(
          await File(spec.absoluteConfigPath).readAsString(),
        );
        if (yaml is! YamlMap ||
            yaml['server'] is! String ||
            (yaml['server'] as String).trim().isEmpty) {
          return const NativeCoreValidation(
            valid: false,
            details: 'Hysteria client YAML needs a server address',
          );
        }
      } on Exception {
        return const NativeCoreValidation(
          valid: false,
          details: 'Could not read valid Hysteria client YAML',
        );
      }
    }
    try {
      final result = await _runConfigCheck(
        spec.executable,
        spec.kind.checkArguments(spec.absoluteConfigPath),
        workingDirectory: spec.workingDirectory,
      );
      final details = [
        result.stdout.toString().trim(),
        result.stderr.toString().trim(),
      ].where((line) => line.isNotEmpty).join('\n');
      return NativeCoreValidation(
        valid: result.exitCode == 0,
        details: spec.kind == NativeCoreKind.hysteria2
            ? 'YAML syntax checked; native settings checked at startup\n$details'
            : details,
      );
    } on TimeoutException {
      return const NativeCoreValidation(
        valid: false,
        details: 'Core configuration check timed out',
      );
    } on StateError catch (error) {
      return NativeCoreValidation(valid: false, details: error.message);
    } on ProcessException {
      return const NativeCoreValidation(
        valid: false,
        details: 'Could not run the native configuration check',
      );
    }
  }

  Future<ProcessResult> _runConfigCheck(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  }) async {
    final run = _run;
    if (run != null) {
      return run(
        executable,
        arguments,
        workingDirectory: workingDirectory,
      ).timeout(validationTimeout);
    }
    if (_checking || _checker != null) {
      throw StateError('A core configuration check is still running');
    }
    _checking = true;
    try {
      final process = await _startCheck(
        executable,
        arguments,
        workingDirectory: workingDirectory,
      );
      _checker = process;
      final exited = process.exitCode;
      unawaited(
        exited.then((_) {
          if (identical(_checker, process)) _checker = null;
        }),
      );
      final stdout = _CheckOutput(process.stdout);
      final stderr = _CheckOutput(process.stderr);
      try {
        final values = await Future.wait<Object>([
          exited,
          stdout.output,
          stderr.output,
        ], eagerError: true).timeout(validationTimeout);
        final code = values[0] as int;
        return ProcessResult(
          process.pid,
          code,
          code == 0
              ? 'Native configuration check passed'
              : 'Native configuration check failed (exit code $code)',
          '',
        );
      } finally {
        if (identical(_checker, process)) process.kill(ProcessSignal.sigkill);
        unawaited(stdout.cancel());
        unawaited(stderr.cancel());
      }
    } finally {
      _checking = false;
    }
  }

  Future<void> start(NativeCoreSpec spec) async {
    if (_starting || _stopping || _process != null) {
      throw StateError('A native core is already running or changing state');
    }
    _starting = true;
    try {
      final check = await validate(spec);
      if (!check.valid) {
        throw StateError('${spec.kind.label}: ${check.details}');
      }
      final listener = spec.kind == NativeCoreKind.concord
          ? await ServerSocket.bind(InternetAddress.loopbackIPv4, 0)
          : null;
      try {
        final process = await _start(
          spec.executable,
          listener == null
              ? spec.kind.runArguments(spec.absoluteConfigPath)
              : ['${listener.port}'],
          workingDirectory: spec.workingDirectory,
        );
        _process = process;
        _activeKind = spec.kind;
        _activeSpec = spec;
        var published = false;
        unawaited(
          process.exitCode.then((code) {
            if (identical(_process, process)) {
              if (_concord != null) _sessions.add(null);
              unawaited(_concord?.close());
              _concord = null;
              _process = null;
              _activeKind = null;
              _activeSpec = null;
              if (!_exits.isClosed) {
                _exits.add(
                  NativeCoreExit(
                    kind: spec.kind,
                    code: code,
                    expected: _stopping || !published,
                  ),
                );
              }
            }
            _emitLog('${spec.kind.label} exited with code $code');
          }),
        );
        try {
          const decoder = Utf8Decoder(allowMalformed: true);
          // Tailnet processes may print one-time browser login URLs.
          final log = spec.logsProcessOutput ? _emitLog : null;
          process.stdout.transform(decoder).listen(log);
          process.stderr.transform(decoder).listen(log);
          if (listener != null) {
            final session = await attachConcord(
              listener,
              process,
              home:
                  spec.concordHome ?? spec.tailnetHome ?? spec.workingDirectory,
              config: spec.absoluteConfigPath,
              selection: spec.selection,
            );
            if (!identical(_process, process)) {
              await session.close();
              throw StateError('Concord exited while attaching');
            }
            _concord = session;
          }
          published = true;
          if (_concord != null) _sessions.add(_concord);
          _emitLog('${spec.kind.label} started (PID ${process.pid})');
        } catch (_) {
          await _terminate(process, attachCleanupTimeout);
          rethrow;
        }
      } finally {
        await listener?.close();
      }
    } finally {
      _starting = false;
    }
  }

  Future<void> stop({Duration timeout = const Duration(seconds: 5)}) async {
    if (_starting) {
      throw StateError('Native core is still starting');
    }
    if (_stopping) {
      throw StateError('Native core is already stopping');
    }
    final process = _process;
    if (process == null) return;
    _stopping = true;
    try {
      final session = _concord;
      _concord = null;
      if (session != null) {
        _sessions.add(null);
        try {
          await session.usage.close().timeout(const Duration(seconds: 2));
        } catch (_) {
          _emitLog('Concord usage flush did not acknowledge');
        }
        try {
          await session.api.stopEngine().timeout(timeout);
        } catch (_) {
          _emitLog('Concord shutdown did not acknowledge');
        } finally {
          await session.close();
        }
      }
      await _terminate(process, timeout);
    } finally {
      _stopping = false;
    }
  }

  Future<void> _terminate(Process process, Duration timeout) async {
    if (identical(_process, process)) process.kill();
    try {
      await process.exitCode.timeout(timeout);
    } on TimeoutException {
      // Keep ownership until the process actually exits.
      if (identical(_process, process)) process.kill(ProcessSignal.sigkill);
      await process.exitCode.timeout(timeout);
    }
    if (identical(_process, process)) {
      _process = null;
      _activeKind = null;
      _activeSpec = null;
    }
  }

  void _emitLog(String message) {
    if (!_logs.isClosed) _logs.add(message);
  }

  Future<void> close() async {
    await stop();
    if (!_logs.isClosed) await _logs.close();
    if (!_sessions.isClosed) await _sessions.close();
    if (!_exits.isClosed) await _exits.close();
  }
}

// Checkers can echo config secrets. Drain to avoid pipe backpressure without
// recording either process stream in memory or logs.
final class _CheckOutput {
  final _drained = Completer<bool>();
  late final StreamSubscription<List<int>> _subscription;

  _CheckOutput(Stream<List<int>> stream) {
    _subscription = stream.listen(
      (_) {},
      onError: _drained.completeError,
      onDone: () => _drained.complete(true),
      cancelOnError: true,
    );
  }

  Future<bool> get output => _drained.future;

  Future<void> cancel() => _subscription.cancel();
}

/// A desktop-scoped runtime, shared across settings pages and stopped on exit.
final nativeCoreRuntime = NativeCoreRuntime();
