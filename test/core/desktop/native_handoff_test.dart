import 'dart:async';
import 'dart:io';

import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/core/desktop/native_handoff.dart';
import 'package:fl_clash/core/desktop/native_proxy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late NativeCoreSpec spec;
  late _Child child;
  late NativeCoreRuntime runtime;
  late bool mihomoRunning;
  late bool rejectRestore;
  late List<String> calls;
  late NativeCoreHandoff handoff;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('native handoff ');
    final file = File(p.join(temp.path, 'config.json'));
    await file.writeAsString('{}');
    spec = NativeCoreSpec(
      kind: NativeCoreKind.singBox,
      executable: 'sing-box',
      configPath: file.path,
    );
    child = _Child();
    runtime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (_, _, {workingDirectory}) async => child,
    );
    mihomoRunning = true;
    rejectRestore = false;
    calls = [];
    handoff = NativeCoreHandoff(
      runtime: runtime,
      isMihomoRunning: () => mihomoRunning,
      setMihomoRunning: (running) async {
        calls.add('mihomo:$running');
        if (running && rejectRestore) return false;
        mihomoRunning = running;
        return true;
      },
      releaseMihomoProxy: () async => calls.add('release proxy'),
    );
  });

  tearDown(() async {
    if (runtime.isRunning) await runtime.stop();
    await handoff.close();
    await runtime.close();
    await temp.delete(recursive: true);
  });

  test('releases Mihomo before native start and restores on stop', () async {
    await handoff.activate(spec);
    expect(calls, ['mihomo:false', 'release proxy']);
    expect(mihomoRunning, isFalse);
    expect(runtime.isRunning, isTrue);
    expect(runtime.blocksMihomoStart, isTrue);
    expect(handoff.hasMihomoToRestore, isTrue);

    await handoff.deactivate();
    expect(calls, ['mihomo:false', 'release proxy', 'mihomo:true']);
    expect(mihomoRunning, isTrue);
    expect(runtime.isRunning, isFalse);
    expect(runtime.blocksMihomoStart, isFalse);
    expect(handoff.hasMihomoToRestore, isFalse);
  });

  test('a failed Mihomo restore stays pending until explicit retry', () async {
    await handoff.activate(spec);
    expect(handoff.recoveryPending, isFalse);
    rejectRestore = true;

    await expectLater(handoff.deactivate(), throwsA(isA<StateError>()));
    expect(mihomoRunning, isFalse);
    expect(runtime.isRunning, isFalse);
    expect(runtime.blocksMihomoStart, isTrue);
    expect(handoff.blocksMihomoStart, isTrue);
    expect(handoff.hasMihomoToRestore, isTrue);
    expect(handoff.recoveryPending, isTrue);

    rejectRestore = false;
    await handoff.deactivate();
    expect(mihomoRunning, isTrue);
    expect(handoff.hasMihomoToRestore, isFalse);
    expect(handoff.recoveryPending, isFalse);
    expect(runtime.blocksMihomoStart, isFalse);
  });

  test('a native config validation error leaves Mihomo untouched', () async {
    final invalidRuntime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async =>
          ProcessResult(1, 1, '', 'invalid JSON config'),
    );
    final otherHandoff = NativeCoreHandoff(
      runtime: invalidRuntime,
      isMihomoRunning: () => mihomoRunning,
      setMihomoRunning: (value) async {
        mihomoRunning = value;
        return true;
      },
      releaseMihomoProxy: () async => calls.add('release proxy'),
    );

    await expectLater(otherHandoff.activate(spec), throwsA(isA<StateError>()));
    expect(mihomoRunning, isTrue);
    expect(invalidRuntime.blocksMihomoStart, isFalse);
    expect(calls, isEmpty);
    await otherHandoff.close();
    await invalidRuntime.close();
  });

  test('process launch failure rolls back previous Mihomo listeners', () async {
    final failedRuntime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (_, _, {workingDirectory}) =>
          Future.error(const ProcessException('sing-box', [], 'spawn failed')),
    );
    final otherHandoff = NativeCoreHandoff(
      runtime: failedRuntime,
      isMihomoRunning: () => mihomoRunning,
      setMihomoRunning: (value) async {
        calls.add('mihomo:$value');
        mihomoRunning = value;
        return true;
      },
      releaseMihomoProxy: () async => calls.add('release proxy'),
    );

    await expectLater(
      otherHandoff.activate(spec),
      throwsA(isA<ProcessException>()),
    );
    expect(calls, ['mihomo:false', 'release proxy', 'mihomo:true']);
    expect(mihomoRunning, isTrue);
    expect(failedRuntime.blocksMihomoStart, isFalse);
    await otherHandoff.close();
    await failedRuntime.close();
  });

  test(
    'unexpected external process exit automatically recovers Mihomo',
    () async {
      final recovered = handoff.messages.firstWhere(
        (line) => line.contains('restored'),
      );
      await handoff.activate(spec);
      child.finish(2);
      expect(await recovered, contains('Mihomo'));
      expect(mihomoRunning, isTrue);
      expect(runtime.blocksMihomoStart, isFalse);
      expect(handoff.hasMihomoToRestore, isFalse);
    },
  );

  test(
    'HTTP system proxy is applied after native readiness and removed first',
    () async {
      final proxyHandoff = NativeCoreHandoff(
        runtime: runtime,
        isMihomoRunning: () => mihomoRunning,
        setMihomoRunning: (value) async {
          calls.add('mihomo:$value');
          mihomoRunning = value;
          return true;
        },
        releaseMihomoProxy: () async => calls.add('release mihomo proxy'),
        useNativeSystemProxy: () => true,
        detectHttpEndpoint: (_) async => const NativeHttpEndpoint(8090),
        isHttpPortAvailable: (_) async => true,
        waitForHttpEndpoint: (endpoint) async {
          calls.add('ready:${endpoint.port}');
          return true;
        },
        activateNativeProxy: (port) async {
          calls.add('native proxy:$port');
          return true;
        },
        releaseNativeProxy: () async => calls.add('release native proxy'),
      );

      await proxyHandoff.activate(spec);
      expect(calls, [
        'mihomo:false',
        'release mihomo proxy',
        'ready:8090',
        'native proxy:8090',
      ]);
      await proxyHandoff.deactivate();
      expect(calls.sublist(4), ['release native proxy', 'mihomo:true']);
      await proxyHandoff.close();
    },
  );

  test(
    'occupied HTTP port restores Mihomo without launching native core',
    () async {
      final proxyHandoff = NativeCoreHandoff(
        runtime: runtime,
        isMihomoRunning: () => mihomoRunning,
        setMihomoRunning: (value) async {
          calls.add('mihomo:$value');
          mihomoRunning = value;
          return true;
        },
        releaseMihomoProxy: () async => calls.add('release mihomo proxy'),
        useNativeSystemProxy: () => true,
        detectHttpEndpoint: (_) async => const NativeHttpEndpoint(8090),
        isHttpPortAvailable: (endpoint) async {
          calls.add('occupied:${endpoint.port}');
          return false;
        },
        waitForHttpEndpoint: (_) async =>
            throw StateError('native readiness must not be probed'),
        activateNativeProxy: (_) async =>
            throw StateError('system proxy must not change'),
      );

      await expectLater(
        proxyHandoff.activate(spec),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('remains occupied'),
          ),
        ),
      );
      expect(calls, [
        'mihomo:false',
        'release mihomo proxy',
        'occupied:8090',
        'mihomo:true',
      ]);
      expect(runtime.isRunning, isFalse);
      expect(mihomoRunning, isTrue);
      expect(runtime.blocksMihomoStart, isFalse);
      await proxyHandoff.close();
    },
  );

  test(
    'missing compatible HTTP inbound preserves the existing connection',
    () async {
      final proxyHandoff = NativeCoreHandoff(
        runtime: runtime,
        isMihomoRunning: () => mihomoRunning,
        setMihomoRunning: (value) async {
          calls.add('mihomo:$value');
          mihomoRunning = value;
          return true;
        },
        releaseMihomoProxy: () async => calls.add('release mihomo proxy'),
        useNativeSystemProxy: () => true,
        detectHttpEndpoint: (_) async => null,
      );

      await expectLater(proxyHandoff.activate(spec), throwsStateError);
      expect(calls, isEmpty);
      expect(mihomoRunning, isTrue);
      expect(runtime.isRunning, isFalse);
      await proxyHandoff.close();
    },
  );

  test(
    'HTTP system proxy activation failure releases it and restores Mihomo',
    () async {
      final proxyHandoff = NativeCoreHandoff(
        runtime: runtime,
        isMihomoRunning: () => mihomoRunning,
        setMihomoRunning: (value) async {
          calls.add('mihomo:$value');
          mihomoRunning = value;
          return true;
        },
        releaseMihomoProxy: () async => calls.add('release mihomo proxy'),
        useNativeSystemProxy: () => true,
        detectHttpEndpoint: (_) async => const NativeHttpEndpoint(8090),
        isHttpPortAvailable: (_) async => true,
        waitForHttpEndpoint: (_) async => true,
        activateNativeProxy: (_) async {
          calls.add('native start failed');
          return false;
        },
        releaseNativeProxy: () async => calls.add('release native proxy'),
      );

      await expectLater(proxyHandoff.activate(spec), throwsStateError);
      expect(calls, [
        'mihomo:false',
        'release mihomo proxy',
        'native start failed',
        'release native proxy',
        'mihomo:true',
      ]);
      expect(runtime.isRunning, isFalse);
      expect(mihomoRunning, isTrue);
      await proxyHandoff.close();
    },
  );

  test(
    'native process crash releases system proxy before Mihomo restarts',
    () async {
      final proxyHandoff = NativeCoreHandoff(
        runtime: runtime,
        isMihomoRunning: () => mihomoRunning,
        setMihomoRunning: (value) async {
          calls.add('mihomo:$value');
          mihomoRunning = value;
          return true;
        },
        releaseMihomoProxy: () async => calls.add('release mihomo proxy'),
        useNativeSystemProxy: () => true,
        detectHttpEndpoint: (_) async => const NativeHttpEndpoint(8090),
        isHttpPortAvailable: (_) async => true,
        waitForHttpEndpoint: (_) async => true,
        activateNativeProxy: (_) async => true,
        releaseNativeProxy: () async => calls.add('release native proxy'),
      );

      final recovered = proxyHandoff.messages.firstWhere(
        (message) => message.contains('restored'),
      );
      await proxyHandoff.activate(spec);
      child.finish(3);
      await recovered;
      expect(calls.sublist(calls.length - 2), [
        'release native proxy',
        'mihomo:true',
      ]);
      await proxyHandoff.close();
    },
  );

  test(
    'sing-box TUN auto_route takes precedence over HTTP system proxy',
    () async {
      final tunHandoff = NativeCoreHandoff(
        runtime: runtime,
        isMihomoRunning: () => mihomoRunning,
        setMihomoRunning: (running) async {
          calls.add('mihomo:$running');
          mihomoRunning = running;
          return true;
        },
        releaseMihomoProxy: () async => calls.add('release proxy'),
        useNativeSystemProxy: () => true,
        useMihomoTun: () => true,
        detectTun: (_) async => const NativeTunConfiguration(
          interfaceName: 'sing-tun',
          dnsMode: 'hijack',
        ),
        detectHttpEndpoint: (_) async => throw StateError(
          'HTTP endpoint must not be inspected for native TUN',
        ),
        activateNativeProxy: (_) async =>
            throw StateError('system HTTP proxy must not be activated'),
      );

      await tunHandoff.activate(spec);
      expect(tunHandoff.nativeTunConfigured, isTrue);
      expect(tunHandoff.ownsNativeSystemProxy, isFalse);
      expect(mihomoRunning, isFalse);
      expect(calls, ['mihomo:false', 'release proxy']);
      await tunHandoff.deactivate();
      expect(tunHandoff.nativeTunConfigured, isFalse);
      expect(mihomoRunning, isTrue);
      expect(calls.last, 'mihomo:true');
      await tunHandoff.close();
    },
  );

  test('active Mihomo TUN rejects a proxy-only native configuration', () async {
    final tunHandoff = NativeCoreHandoff(
      runtime: runtime,
      isMihomoRunning: () => mihomoRunning,
      setMihomoRunning: (running) async {
        calls.add('mihomo:$running');
        mihomoRunning = running;
        return true;
      },
      releaseMihomoProxy: () async => calls.add('release proxy'),
      useMihomoTun: () => true,
      detectTun: (_) async => null,
    );
    try {
      await expectLater(tunHandoff.activate(spec), throwsStateError);
      expect(calls, isEmpty);
      expect(mihomoRunning, isTrue);
      expect(runtime.isRunning, isFalse);
      expect(runtime.blocksMihomoStart, isFalse);
    } finally {
      await tunHandoff.close();
    }
  });

  test('missing native TUN route evidence rolls back to Mihomo', () async {
    final tunHandoff = NativeCoreHandoff(
      runtime: runtime,
      isMihomoRunning: () => mihomoRunning,
      setMihomoRunning: (running) async {
        calls.add('mihomo:$running');
        mihomoRunning = running;
        return true;
      },
      releaseMihomoProxy: () async => calls.add('release proxy'),
      useMihomoTun: () => true,
      detectTun: (_) async => const NativeTunConfiguration(),
      verifyTun: (_) async => false,
    );
    try {
      await expectLater(tunHandoff.activate(spec), throwsStateError);
      expect(runtime.isRunning, isFalse);
      expect(tunHandoff.nativeTunConfigured, isFalse);
      expect(mihomoRunning, isTrue);
      expect(calls, ['mihomo:false', 'release proxy', 'mihomo:true']);
    } finally {
      await tunHandoff.close();
    }
  });

  test('native TUN crash restores previously running Mihomo', () async {
    final tunHandoff = NativeCoreHandoff(
      runtime: runtime,
      isMihomoRunning: () => mihomoRunning,
      setMihomoRunning: (running) async {
        calls.add('mihomo:$running');
        mihomoRunning = running;
        return true;
      },
      releaseMihomoProxy: () async => calls.add('release proxy'),
      useNativeSystemProxy: () => true,
      detectTun: (_) async => const NativeTunConfiguration(),
    );
    final recovered = tunHandoff.messages.firstWhere(
      (message) => message.contains('restored'),
    );
    await tunHandoff.activate(spec);
    child.finish(1);
    await recovered;
    expect(tunHandoff.nativeTunConfigured, isFalse);
    expect(mihomoRunning, isTrue);
    expect(runtime.blocksMihomoStart, isFalse);
    await tunHandoff.close();
  });

  test(
    'Mihomo proxy release failure aborts native handoff and restores',
    () async {
      final proxyHandoff = NativeCoreHandoff(
        runtime: runtime,
        isMihomoRunning: () => mihomoRunning,
        setMihomoRunning: (value) async {
          calls.add('mihomo:$value');
          mihomoRunning = value;
          return true;
        },
        releaseMihomoProxy: () async => throw StateError('release failed'),
      );
      await expectLater(proxyHandoff.activate(spec), throwsStateError);
      expect(calls, ['mihomo:false', 'mihomo:true']);
      expect(runtime.isRunning, isFalse);
      expect(mihomoRunning, isTrue);
      expect(runtime.blocksMihomoStart, isFalse);
      await proxyHandoff.close();
    },
  );

  test('failed native proxy release can be retried after core stop', () async {
    var releases = 0;
    final proxyHandoff = NativeCoreHandoff(
      runtime: runtime,
      isMihomoRunning: () => mihomoRunning,
      setMihomoRunning: (value) async {
        mihomoRunning = value;
        return true;
      },
      releaseMihomoProxy: () async {},
      useNativeSystemProxy: () => true,
      detectHttpEndpoint: (_) async => const NativeHttpEndpoint(8090),
      isHttpPortAvailable: (_) async => true,
      waitForHttpEndpoint: (_) async => true,
      activateNativeProxy: (_) async => true,
      releaseNativeProxy: () async {
        if (++releases == 1) throw StateError('release failed');
      },
    );
    await proxyHandoff.activate(spec);
    await expectLater(proxyHandoff.deactivate(), throwsStateError);
    expect(runtime.isRunning, isFalse);
    expect(proxyHandoff.ownsNativeSystemProxy, isTrue);
    expect(proxyHandoff.recoveryPending, isTrue);
    expect(proxyHandoff.blocksMihomoStart, isTrue);
    expect(mihomoRunning, isFalse);
    await proxyHandoff.deactivate();
    expect(proxyHandoff.ownsNativeSystemProxy, isFalse);
    expect(proxyHandoff.recoveryPending, isFalse);
    expect(mihomoRunning, isTrue);
    expect(releases, 2);
    await proxyHandoff.close();
  });

  for (final duringActivation in [true, false]) {
    test(
      'rollback on ${duringActivation ? "exit during takeover" : "config change before restart"}',
      () async {
        await handoff.close();
        handoff = NativeCoreHandoff(
          runtime: runtime,
          restartHttpCoreOnCrash: true,
          isMihomoRunning: () => mihomoRunning,
          setMihomoRunning: (running) async {
            calls.add('mihomo:$running');
            mihomoRunning = running;
            return true;
          },
          releaseMihomoProxy: () async {},
          useNativeSystemProxy: () => true,
          detectHttpEndpoint: (_) async => const NativeHttpEndpoint(8090),
          isHttpPortAvailable: (_) async => true,
          waitForHttpEndpoint: (_) async => true,
          activateNativeProxy: (_) async {
            calls.add('claim');
            if (duringActivation) {
              child.finish(2);
              await Future<void>.delayed(Duration.zero);
            }
            return true;
          },
          releaseNativeProxy: () async => calls.add('release'),
        );
        if (duringActivation) {
          await expectLater(handoff.activate(spec), throwsStateError);
        } else {
          await handoff.activate(spec);
          await File(spec.configPath).writeAsString('{"changed": true}');
          final restored = handoff.messages.firstWhere(
            (m) => m.contains('listeners restored'),
          );
          child.finish(2);
          await restored.timeout(const Duration(seconds: 3));
        }
        await Future<void>.delayed(Duration.zero);
        expect(calls, ['mihomo:false', 'claim', 'release', 'mihomo:true']);
        expect(handoff.blocksMihomoStart, isFalse);
        expect(runtime.blocksMihomoStart, isFalse);
      },
    );
  }

  test('HTTP native crash retries once before restoring Mihomo', () async {
    final first = _Child();
    final second = _Child();
    var launches = 0;
    final retryRuntime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (_, _, {workingDirectory}) async {
        launches++;
        return launches == 1 ? first : second;
      },
    );
    final retryHandoff = NativeCoreHandoff(
      runtime: retryRuntime,
      restartHttpCoreOnCrash: true,
      isMihomoRunning: () => mihomoRunning,
      setMihomoRunning: (running) async {
        calls.add('mihomo:$running');
        mihomoRunning = running;
        return true;
      },
      releaseMihomoProxy: () async => calls.add('release mihomo proxy'),
      useNativeSystemProxy: () => true,
      detectHttpEndpoint: (_) async => const NativeHttpEndpoint(8090),
      isHttpPortAvailable: (_) async => true,
      waitForHttpEndpoint: (_) async => true,
      activateNativeProxy: (_) async {
        calls.add('activate native proxy');
        return true;
      },
      releaseNativeProxy: () async => calls.add('release native proxy'),
    );
    try {
      await retryHandoff.activate(spec);
      final restarted = retryHandoff.messages.firstWhere(
        (message) => message.contains('automatically restarted'),
      );
      first.finish(2);
      await restarted;
      expect(launches, 2);
      expect(retryRuntime.isRunning, isTrue);
      expect(mihomoRunning, isFalse);
      expect(calls.where((call) => call == 'activate native proxy').length, 2);

      final restored = retryHandoff.messages.firstWhere(
        (message) => message.contains('Mihomo network listeners restored'),
      );
      second.finish(3);
      await restored;
      expect(launches, 2);
      expect(retryRuntime.isRunning, isFalse);
      expect(retryRuntime.blocksMihomoStart, isFalse);
      expect(mihomoRunning, isTrue);
      expect(calls.last, 'mihomo:true');
    } finally {
      if (retryRuntime.isRunning) await retryRuntime.stop();
      await retryHandoff.close();
      await retryRuntime.close();
    }
  });

  test('failed automatic HTTP restart falls back to Mihomo', () async {
    final first = _Child();
    var launches = 0;
    final retryRuntime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (_, _, {workingDirectory}) async {
        launches++;
        if (launches == 1) return first;
        throw const ProcessException('sing-box', [], 'restart failed');
      },
    );
    final retryHandoff = NativeCoreHandoff(
      runtime: retryRuntime,
      restartHttpCoreOnCrash: true,
      isMihomoRunning: () => mihomoRunning,
      setMihomoRunning: (running) async {
        mihomoRunning = running;
        return true;
      },
      releaseMihomoProxy: () async {},
      useNativeSystemProxy: () => true,
      detectHttpEndpoint: (_) async => const NativeHttpEndpoint(8090),
      isHttpPortAvailable: (_) async => true,
      waitForHttpEndpoint: (_) async => true,
      activateNativeProxy: (_) async => true,
      releaseNativeProxy: () async {},
    );
    try {
      await retryHandoff.activate(spec);
      final restored = retryHandoff.messages.firstWhere(
        (message) => message.contains('Mihomo network listeners restored'),
      );
      first.finish(1);
      await restored;
      expect(launches, 2);
      expect(retryRuntime.isRunning, isFalse);
      expect(mihomoRunning, isTrue);
      expect(retryHandoff.ownsNativeSystemProxy, isFalse);
    } finally {
      if (retryRuntime.isRunning) await retryRuntime.stop();
      await retryHandoff.close();
      await retryRuntime.close();
    }
  });

  test('automatic retry does not restart an unverified native TUN', () async {
    final first = _Child();
    var launches = 0;
    final retryRuntime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (_, _, {workingDirectory}) async {
        launches++;
        return first;
      },
    );
    final retryHandoff = NativeCoreHandoff(
      runtime: retryRuntime,
      restartHttpCoreOnCrash: true,
      isMihomoRunning: () => mihomoRunning,
      setMihomoRunning: (running) async {
        mihomoRunning = running;
        return true;
      },
      releaseMihomoProxy: () async {},
      useNativeSystemProxy: () => true,
      detectTun: (_) async => const NativeTunConfiguration(),
    );
    try {
      await retryHandoff.activate(spec);
      final restored = retryHandoff.messages.firstWhere(
        (message) => message.contains('Mihomo network listeners restored'),
      );
      first.finish(1);
      await restored;
      expect(launches, 1);
      expect(mihomoRunning, isTrue);
      expect(retryRuntime.isRunning, isFalse);
    } finally {
      if (retryRuntime.isRunning) await retryRuntime.stop();
      await retryHandoff.close();
      await retryRuntime.close();
    }
  });

  test('late superseded handoff rejects obsolete settled success', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    var wanted = true;
    final blockedRuntime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (_, _, {workingDirectory}) async {
        entered.complete();
        await release.future;
        return child;
      },
    );
    final blockedHandoff = NativeCoreHandoff(
      runtime: blockedRuntime,
      isMihomoRunning: () => mihomoRunning,
      setMihomoRunning: (value) async {
        calls.add('mihomo:$value');
        mihomoRunning = value;
        return true;
      },
      releaseMihomoProxy: () async => calls.add('release proxy'),
    );
    try {
      final pending = blockedHandoff.activate(spec, stillWanted: () => wanted);
      await entered.future;
      wanted = false;
      release.complete();
      await expectLater(pending, throwsA(isA<StateError>()));
      expect(blockedRuntime.isRunning, isFalse);
      expect(mihomoRunning, isTrue);
    } finally {
      if (!release.isCompleted) release.complete();
      if (blockedRuntime.isRunning) await blockedRuntime.stop();
      await blockedHandoff.close();
      await blockedRuntime.close();
    }
  });
  test(
    'a newer stop prevents automatic restore after obsolete launch',
    () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      var wanted = true;
      final blockedRuntime = NativeCoreRuntime(
        run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
        start: (_, _, {workingDirectory}) async {
          entered.complete();
          await release.future;
          return child;
        },
      );
      final blockedHandoff = NativeCoreHandoff(
        runtime: blockedRuntime,
        isMihomoRunning: () => mihomoRunning,
        setMihomoRunning: (value) async {
          calls.add('mihomo:$value');
          mihomoRunning = value;
          return true;
        },
        releaseMihomoProxy: () async => calls.add('release proxy'),
      );
      try {
        final pending = blockedHandoff.activate(
          spec,
          stillWanted: () => wanted,
          shouldRestorePrevious: () => wanted,
        );
        await entered.future;
        wanted = false;
        release.complete();
        await expectLater(pending, throwsA(isA<StateError>()));
        expect(blockedRuntime.isRunning, isFalse);
        expect(mihomoRunning, isFalse);
        expect(blockedHandoff.hasMihomoToRestore, isFalse);
        expect(blockedHandoff.blocksMihomoStart, isFalse);
        expect(calls, ['mihomo:false', 'release proxy']);
      } finally {
        if (!release.isCompleted) release.complete();
        if (blockedRuntime.isRunning) await blockedRuntime.stop();
        await blockedHandoff.close();
        await blockedRuntime.close();
      }
    },
  );

  test('failed cleanup keeps the obsolete process owned', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final stubborn = _UnstoppableChild();
    var wanted = true;
    final blockedRuntime = NativeCoreRuntime(
      run: (_, _, {workingDirectory}) async => ProcessResult(1, 0, '', ''),
      start: (_, _, {workingDirectory}) async {
        entered.complete();
        await release.future;
        return stubborn;
      },
    );
    final blockedHandoff = NativeCoreHandoff(
      runtime: blockedRuntime,
      isMihomoRunning: () => mihomoRunning,
      setMihomoRunning: (value) async {
        calls.add('mihomo:$value');
        mihomoRunning = value;
        return true;
      },
      releaseMihomoProxy: () async => calls.add('release proxy'),
    );
    try {
      final pending = blockedHandoff.activate(
        spec,
        stillWanted: () => wanted,
        shouldRestorePrevious: () => wanted,
      );
      await entered.future;
      wanted = false;
      release.complete();
      await expectLater(pending, throwsA(isA<TimeoutException>()));
      expect(blockedRuntime.activeSpec, same(spec));
      expect(blockedRuntime.blocksMihomoStart, isTrue);
      expect(blockedHandoff.blocksMihomoStart, isTrue);
      expect(mihomoRunning, isFalse);
      expect(calls, ['mihomo:false', 'release proxy']);
      final settled = blockedHandoff.busyChanges.firstWhere((busy) => !busy);
      stubborn.finish(0);
      await settled;
      expect(blockedRuntime.isRunning, isFalse);
      expect(mihomoRunning, isFalse);
      expect(blockedHandoff.hasMihomoToRestore, isFalse);
    } finally {
      if (!release.isCompleted) release.complete();
      stubborn.finish(0);
      await Future<void>.delayed(Duration.zero);
      await blockedHandoff.close();
      await blockedRuntime.close();
    }
  });
  test(
    'late supersession during readiness prevents settled takeover',
    () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      var wanted = true;
      final proxyHandoff = NativeCoreHandoff(
        runtime: runtime,
        isMihomoRunning: () => mihomoRunning,
        setMihomoRunning: (value) async {
          calls.add('mihomo:$value');
          mihomoRunning = value;
          return true;
        },
        releaseMihomoProxy: () async => calls.add('release proxy'),
        useNativeSystemProxy: () => true,
        detectHttpEndpoint: (_) async => const NativeHttpEndpoint(8090),
        isHttpPortAvailable: (_) async => true,
        waitForHttpEndpoint: (_) async {
          entered.complete();
          await release.future;
          return true;
        },
        activateNativeProxy: (_) async {
          calls.add('native proxy');
          return true;
        },
        releaseNativeProxy: () async => calls.add('release native proxy'),
      );
      try {
        final pending = proxyHandoff.activate(spec, stillWanted: () => wanted);
        await entered.future;
        wanted = false;
        release.complete();
        await expectLater(pending, throwsA(isA<StateError>()));
        expect(calls, ['mihomo:false', 'release proxy', 'mihomo:true']);
        expect(runtime.isRunning, isFalse);
        expect(proxyHandoff.ownsNativeSystemProxy, isFalse);
      } finally {
        if (!release.isCompleted) release.complete();
        if (runtime.isRunning) await runtime.stop();
        await proxyHandoff.close();
      }
    },
  );
  test('handoff publishes settled state after start and stop', () async {
    final transitions = <bool>[];
    final subscription = handoff.busyChanges.listen(transitions.add);
    await handoff.activate(spec);
    await handoff.deactivate();
    await Future<void>.delayed(Duration.zero);
    expect(transitions, [true, false, true, false]);
    await subscription.cancel();
  });

  test(
    'crash recovery publishes settled state after restoring Mihomo',
    () async {
      final transitions = <bool>[];
      final subscription = handoff.busyChanges.listen(transitions.add);
      await handoff.activate(spec);
      final restored = handoff.messages.firstWhere(
        (message) => message.contains('Mihomo network listeners restored'),
      );
      child.finish(1);
      await restored;
      await Future<void>.delayed(Duration.zero);
      expect(transitions, [true, false, true, false]);
      expect(mihomoRunning, isTrue);
      await subscription.cancel();
    },
  );

  test('an originally stopped Mihomo is not started on native exit', () async {
    mihomoRunning = false;
    await handoff.activate(spec);
    expect(calls, ['release proxy']);
    await handoff.deactivate();
    expect(calls, ['release proxy']);
    expect(mihomoRunning, isFalse);
    expect(runtime.blocksMihomoStart, isFalse);
  });
}

class _Child implements Process {
  final Completer<int> _exit = Completer<int>();

  void finish(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  int get pid => 321;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  Stream<List<int>> get stdout => const Stream.empty();

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    finish(0);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnstoppableChild extends _Child {
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => false;
}
