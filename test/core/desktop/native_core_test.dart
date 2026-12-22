import 'dart:async';
import 'dart:io';

import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('native cores keep their distinct check and run CLI flags', () {
    expect(NativeCoreKind.singBox.configFormatLabel, 'JSON');
    expect(NativeCoreKind.xray.configFormatLabel, 'JSON');
    expect(NativeCoreKind.hysteria2.configFormatLabel, 'YAML');

    expect(NativeCoreKind.singBox.checkArguments('config.json'), [
      'check',
      '-c',
      'config.json',
    ]);
    expect(NativeCoreKind.singBox.runArguments('config.json'), [
      'run',
      '-c',
      'config.json',
    ]);
    expect(NativeCoreKind.xray.checkArguments('config.json'), [
      'run',
      '-test',
      '-config',
      'config.json',
    ]);
    expect(NativeCoreKind.xray.runArguments('config.json'), [
      'run',
      '-config',
      'config.json',
    ]);
    final hysteriaCheck = NativeCoreKind.hysteria2.checkArguments(
      'config.yaml',
    );
    expect(hysteriaCheck, ['version']);
    expect(NativeCoreKind.hysteria2.runArguments('config.yaml'), [
      'client',
      '-c',
      'config.yaml',
    ]);
  });

  late Directory tempDir;
  late NativeCoreSpec spec;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('native core ');
    final config = File(p.join(tempDir.path, 'config.json'));
    await config.writeAsString('{}');
    spec = NativeCoreSpec(
      kind: NativeCoreKind.singBox,
      executable: 'sing-box',
      configPath: config.path,
    );
  });

  tearDown(() async {
    await tempDir.delete(recursive: true);
  });

  test('validates config using the native CLI in its directory', () async {
    String? program;
    List<String>? args;
    String? cwd;
    final runtime = NativeCoreRuntime(
      run: (executable, arguments, {workingDirectory}) async {
        program = executable;
        args = arguments;
        cwd = workingDirectory;
        return ProcessResult(17, 0, 'ok', '');
      },
    );

    final result = await runtime.validate(spec);

    expect(result.valid, isTrue);
    expect(result.details, 'ok');
    expect(program, 'sing-box');
    expect(args, ['check', '-c', spec.absoluteConfigPath]);
    expect(cwd, tempDir.path);
    await runtime.close();
  });

  test(
    'a hung config checker is killed without starting a native core',
    () async {
      final process = _FakeProcess();
      var starts = 0;
      final runtime = NativeCoreRuntime(
        validationTimeout: const Duration(milliseconds: 10),
        startCheck: (_, _, {workingDirectory}) async => process,
        start: (_, _, {workingDirectory}) async {
          starts++;
          throw StateError('unexpected start');
        },
      );

      final result = await runtime.validate(spec);
      expect(result.valid, isFalse);
      expect(result.details, contains('timed out'));
      expect(process.signals, [ProcessSignal.sigkill]);
      expect(starts, 0);
      expect(runtime.isRunning, isFalse);
      await runtime.close();
    },
  );

  test('an unconfirmed checker exit prevents another checker', () async {
    final process = _FakeProcess(ignoreSigkill: true);
    var launches = 0;
    final runtime = NativeCoreRuntime(
      validationTimeout: const Duration(milliseconds: 10),
      startCheck: (_, _, {workingDirectory}) async {
        launches++;
        return launches == 1 ? process : (_FakeProcess()..finish(0));
      },
    );

    expect((await runtime.validate(spec)).valid, isFalse);
    expect((await runtime.validate(spec)).details, contains('still running'));
    expect(launches, 1);
    process.finish(0);
    await process.exitCode;
    expect((await runtime.validate(spec)).valid, isTrue);
    expect(launches, 2);
    await runtime.close();
  });

  test(
    'checker output is drained without exposing diagnostic contents',
    () async {
      final process = _FakeProcess(
        output: Stream.value(List.filled(100000, 65)),
      )..finish(0);
      final runtime = NativeCoreRuntime(
        startCheck: (_, _, {workingDirectory}) async => process,
      );
      final result = await runtime.validate(spec);
      expect(result.valid, isTrue);
      expect(result.details, 'Native configuration check passed');
      await runtime.close();
    },
  );

  test('the real checker child exits after its deadline', () async {
    late Process checker;
    final runtime = NativeCoreRuntime(
      validationTimeout: const Duration(milliseconds: 200),
      startCheck: (_, _, {workingDirectory}) async {
        checker = await Process.start('/bin/sh', [
          '-c',
          'exec sleep 60',
        ], workingDirectory: workingDirectory);
        return checker;
      },
    );
    final result = await runtime.validate(spec);
    expect(result.details, contains('timed out'));
    await checker.exitCode.timeout(const Duration(seconds: 3));
    expect(runtime.isRunning, isFalse);
    await runtime.close();
  }, skip: Platform.isWindows ? 'Uses a local POSIX-only fixture' : false);

  test('Hysteria YAML check uses version without starting a client', () async {
    final config = File(p.join(tempDir.path, 'hysteria.yaml'));
    await config.writeAsString(
      'server: example.org:443\nhttp:\n  listen: 127.0.0.1:8080\n',
    );
    final hySpec = NativeCoreSpec(
      kind: NativeCoreKind.hysteria2,
      executable: 'hysteria',
      configPath: config.path,
    );
    List<String>? checkArgs;
    final runtime = NativeCoreRuntime(
      run: (_, args, {workingDirectory}) async {
        checkArgs = args;
        return ProcessResult(17, 0, 'hysteria version 2.13', '');
      },
    );
    final result = await runtime.validate(hySpec);
    expect(result.valid, isTrue);
    expect(result.details, contains('YAML syntax checked'));
    expect(checkArgs, ['version']);

    await config.writeAsString('server: [');
    checkArgs = null;
    expect((await runtime.validate(hySpec)).valid, isFalse);
    expect(checkArgs, isNull);
    await runtime.close();
  });

  test('starts one native process and stops the owned process', () async {
    final process = _FakeProcess();
    String? command;
    List<String>? arguments;
    String? cwd;
    final runtime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (executable, args, {workingDirectory}) async {
        command = executable;
        arguments = args;
        cwd = workingDirectory;
        return process;
      },
    );

    await runtime.start(spec);
    expect(runtime.isRunning, isTrue);
    expect(runtime.activeKind, NativeCoreKind.singBox);
    expect(runtime.activeSpec, same(spec));
    expect(command, 'sing-box');
    expect(arguments, ['run', '-c', spec.absoluteConfigPath]);
    expect(cwd, tempDir.path);
    await expectLater(runtime.start(spec), throwsStateError);

    await runtime.stop();
    expect(process.killed, isTrue);
    expect(runtime.isRunning, isFalse);
    expect(runtime.activeKind, isNull);
    expect(runtime.activeSpec, isNull);
    await runtime.close();
  });

  test(
    'native runtime drains suppressed child output without logging it',
    () async {
      for (final suppress in [true, false]) {
        final messages = <String>[];
        final process = _FakeProcess(
          output: Stream.value('stdout'.codeUnits),
          errors: Stream.value('stderr'.codeUnits),
        );
        final runtime = NativeCoreRuntime(
          run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
          start: (_, _, {workingDirectory}) async => process,
        );
        final logs = runtime.logs.listen(messages.add);
        await runtime.start(
          NativeCoreSpec(
            kind: spec.kind,
            executable: spec.executable,
            configPath: spec.configPath,
            suppressProcessOutput: suppress,
          ),
        );
        await runtime.stop();
        await runtime.close();
        await logs.cancel();
        expect(messages, anyElement(contains('started')));
        expect(messages, anyElement(contains('exited')));
        expect(
          messages.where((line) => line == 'stdout' || line == 'stderr'),
          suppress ? isEmpty : unorderedEquals(['stdout', 'stderr']),
        );
      }
    },
  );

  test('an unresponsive child is force-stopped before core release', () async {
    final process = _FakeProcess(ignoreSigterm: true);
    final runtime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (_, _, {workingDirectory}) async => process,
    );

    await runtime.start(spec);
    await runtime.stop(timeout: const Duration(milliseconds: 20));
    expect(process.signals, [ProcessSignal.sigterm, ProcessSignal.sigkill]);
    expect(runtime.isRunning, isFalse);
    expect(runtime.blocksMihomoStart, isFalse);
    await runtime.close();
  });

  test('an unconfirmed child exit keeps Mihomo start blocked', () async {
    final process = _FakeProcess(ignoreSigterm: true, ignoreSigkill: true);
    final runtime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (_, _, {workingDirectory}) async => process,
    );

    await runtime.start(spec);
    await expectLater(
      runtime.stop(timeout: const Duration(milliseconds: 20)),
      throwsA(isA<TimeoutException>()),
    );
    expect(process.signals, [ProcessSignal.sigterm, ProcessSignal.sigkill]);
    expect(runtime.isRunning, isTrue);
    expect(runtime.blocksMihomoStart, isTrue);
    process.finish(1);
    await runtime.close();
  });

  test(
    'failed Concord attach retains its error after graceful cleanup',
    () async {
      final process = _FakeProcess();
      final runtime = NativeCoreRuntime(
        run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
        start: (_, _, {workingDirectory}) async => process,
        attachCleanupTimeout: const Duration(milliseconds: 20),
        attachConcord:
            (_, _, {required home, required config, required selection}) async {
              throw StateError('original attach error');
            },
      );
      final concord = NativeCoreSpec(
        kind: NativeCoreKind.concord,
        executable: 'concord',
        configPath: spec.configPath,
      );
      await expectLater(
        runtime.start(concord),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'original attach error',
          ),
        ),
      );
      expect(process.signals, [ProcessSignal.sigterm]);
      expect(runtime.isRunning, isFalse);
      await runtime.close();
    },
  );

  test('failed Concord attach force-stops its owned child', () async {
    final process = _FakeProcess(ignoreSigterm: true);
    final runtime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (_, _, {workingDirectory}) async => process,
      attachCleanupTimeout: const Duration(milliseconds: 20),
      attachConcord:
          (_, _, {required home, required config, required selection}) async {
            throw StateError('attach failed');
          },
    );
    final concord = NativeCoreSpec(
      kind: NativeCoreKind.concord,
      executable: 'concord',
      configPath: spec.configPath,
    );
    final exits = <NativeCoreExit>[];
    final sub = runtime.exits.listen(exits.add);
    final sessions = <Object?>[];
    final sessionSub = runtime.sessions.listen(sessions.add);
    await expectLater(runtime.start(concord), throwsStateError);
    expect(process.signals, [ProcessSignal.sigterm, ProcessSignal.sigkill]);
    expect(runtime.isRunning, isFalse);
    expect(runtime.blocksMihomoStart, isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(exits.single.expected, isTrue);
    expect(sessions, isEmpty);
    await sub.cancel();
    await sessionSub.cancel();
    await runtime.close();
  });

  test(
    'unconfirmed failed Concord attach blocks replacement until exit',
    () async {
      final process = _FakeProcess(ignoreSigterm: true, ignoreSigkill: true);
      var launches = 0;
      final runtime = NativeCoreRuntime(
        run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
        start: (_, _, {workingDirectory}) async {
          launches++;
          return process;
        },
        attachCleanupTimeout: const Duration(milliseconds: 20),
        attachConcord:
            (_, _, {required home, required config, required selection}) async {
              throw StateError('attach failed');
            },
      );
      final concord = NativeCoreSpec(
        kind: NativeCoreKind.concord,
        executable: 'concord',
        configPath: spec.configPath,
      );
      await expectLater(
        runtime.start(concord),
        throwsA(isA<TimeoutException>()),
      );
      expect(process.signals, [ProcessSignal.sigterm, ProcessSignal.sigkill]);
      expect(runtime.isRunning, isTrue);
      expect(runtime.blocksMihomoStart, isTrue);
      expect(runtime.concord, isNull);
      await expectLater(runtime.start(spec), throwsStateError);
      expect(launches, 1);
      final exit = runtime.exits.first;
      process.finish(1);
      expect((await exit).expected, isTrue);
      expect(runtime.isRunning, isFalse);
      await runtime.close();
    },
  );

  test('a failed native config check never launches the process', () async {
    var launches = 0;
    final runtime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async =>
          ProcessResult(1, 1, '', 'invalid outbound'),
      start: (_, _, {workingDirectory}) async {
        launches++;
        return _FakeProcess();
      },
    );

    await expectLater(
      runtime.start(spec),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('invalid outbound'),
        ),
      ),
    );
    expect(launches, 0);
    expect(runtime.isRunning, isFalse);
    await runtime.close();
  });

  test('a naturally exited native core clears its running state', () async {
    final process = _FakeProcess();
    final runtime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (_, _, {workingDirectory}) async => process,
    );
    final log = runtime.logs.firstWhere((line) => line.contains('exited'));

    await runtime.start(spec);
    process.finish(7);
    expect(await log, contains('code 7'));
    expect(runtime.isRunning, isFalse);
    expect(runtime.activeKind, isNull);
    expect(runtime.activeSpec, isNull);
    await runtime.close();
  });

  test('malformed native log bytes do not break process tracking', () async {
    final process = _FakeProcess(
      output: Stream.value([0xff, 65]),
      errors: Stream.value([0xff, 66]),
    );
    final runtime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (_, _, {workingDirectory}) async => process,
    );
    final stdout = runtime.logs.firstWhere((line) => line == '\uFFFDA');
    final stderr = runtime.logs.firstWhere((line) => line == '\uFFFDB');
    await runtime.start(spec);
    expect(await stdout, '\uFFFDA');
    expect(await stderr, '\uFFFDB');
    expect(runtime.isRunning, isTrue);
    await runtime.close();
    expect(runtime.isRunning, isFalse);
  });

  test('closing the native runtime terminates its process', () async {
    final process = _FakeProcess();
    final runtime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (_, _, {workingDirectory}) async => process,
    );

    await runtime.start(spec);
    await runtime.close();
    expect(process.killed, isTrue);
    expect(runtime.isRunning, isFalse);
    expect(runtime.activeSpec, isNull);
  });
}

class _FakeProcess implements Process {
  final Completer<int> _exit = Completer<int>();

  final Stream<List<int>> output;
  final Stream<List<int>> errors;
  final bool ignoreSigterm;
  final bool ignoreSigkill;
  final List<ProcessSignal> signals = [];

  _FakeProcess({
    this.output = const Stream.empty(),
    this.errors = const Stream.empty(),
    this.ignoreSigterm = false,
    this.ignoreSigkill = false,
  });

  bool killed = false;

  @override
  int get pid => 101;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  Stream<List<int>> get stdout => output;

  @override
  Stream<List<int>> get stderr => errors;

  void finish(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    signals.add(signal);
    if ((signal == ProcessSignal.sigterm && !ignoreSigterm) ||
        (signal == ProcessSignal.sigkill && !ignoreSigkill)) {
      finish(0);
    }
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    return super.noSuchMethod(invocation);
  }
}
