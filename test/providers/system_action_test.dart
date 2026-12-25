import 'dart:async';
import 'dart:ui' show Brightness, Color;

import 'package:fl_clash/common/app_ports.dart';
import 'package:fl_clash/common/preferences.dart';
import 'package:fl_clash/models/config.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/actions/system_exit.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/preferences.dart';

class TestSystemAction extends SystemAction {
  final List<String> calls = [];
  final List<bool> cleanupNeedSave = [];
  Completer<void>? closeCoreGate;
  Object? cleanupError;
  Duration watchdog = const Duration(hours: 1);

  @override
  Duration get exitWatchdogDuration => watchdog;

  @override
  Future<void> cleanupExitResources(bool needSave) async {
    calls.add('cleanup');
    cleanupNeedSave.add(needSave);
    final error = cleanupError;
    if (error != null) {
      Error.throwWithStackTrace(error, StackTrace.current);
    }
  }

  @override
  Future<void> closeWindow() async => calls.add('window');

  @override
  Future<void> closeCore() async {
    calls.add('core');
    final gate = closeCoreGate;
    if (gate != null) {
      await gate.future;
    }
  }

  final exitObserved = Completer<void>();

  @override
  Future<void> exitApplication() async {
    calls.add('exit');
    if (!exitObserved.isCompleted) exitObserved.complete();
  }
}

class _PersistenceSystemAction extends SystemAction {
  Future<void> persist() => savePreferences();
}

class _GeometryWindowPort implements WindowPort {
  final WindowProps geometry;
  final Error? error;

  _GeometryWindowPort(this.geometry, {this.error});

  @override
  Future<WindowProps?> captureNormalGeometry(WindowProps current) async {
    final failure = error;
    if (failure != null) {
      throw failure;
    }
    return geometry;
  }

  @override
  Future<double?> setBlur({
    required bool enabled,
    required Brightness brightness,
    required Color tint,
  }) async => null;

  @override
  Future<void> close() async {}

  @override
  void forceExit() {}

  @override
  Future<void> hide() async {}

  @override
  Future<void> toggle() async {}

  @override
  Future<void> show() async {}
}

void main() {
  test(
    'exit starts proxy restore before a blocked cleanup and waits once',
    () async {
      final cleanup = Completer<void>();
      final restore = Completer<void>();
      final calls = <String>[];
      final coordinator = SystemExitCoordinator(
        watchdogDuration: Duration.zero,
        restoreSystemProxy: () {
          calls.add('restore');
          return restore.future;
        },
        closeCore: () async {},
        closeWindow: () async {},
        exitApplication: () async => calls.add('exit'),
      );
      final exit = coordinator.exit(cleanup: () => cleanup.future);
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['restore']);
      restore.complete();
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['restore', 'exit']);
      cleanup.complete();
      await exit;
      expect(calls, ['restore', 'exit']);
    },
  );

  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'an update commits after the core shuts down and before the window closes',
    () async {
      final steps = <String>[];
      final coordinator = SystemExitCoordinator(
        watchdogDuration: const Duration(seconds: 1),
        closeCore: () async => steps.add('core'),
        closeWindow: () async => steps.add('window'),
        exitApplication: () async => steps.add('exit'),
      );
      await coordinator.exit(
        cleanup: () async => steps.add('cleanup'),
        handoff: (
          begin: () async => steps.add('begin'),
          commit: () async => steps.add('commit'),
        ),
      );
      expect(steps, ['begin', 'cleanup', 'core', 'commit', 'window', 'exit']);
    },
  );

  test('failed core shutdown leaves only the recover-old handoff', () async {
    final steps = <String>[];
    final coordinator = SystemExitCoordinator(
      watchdogDuration: const Duration(seconds: 1),
      closeCore: () async => throw StateError('unconfirmed exit'),
      closeWindow: () async => steps.add('window'),
      exitApplication: () async => steps.add('exit'),
    );
    await expectLater(
      coordinator.exit(
        cleanup: () async {},
        handoff: (
          begin: () async => steps.add('begin'),
          commit: () async => steps.add('commit'),
        ),
      ),
      throwsStateError,
    );
    expect(steps, ['begin', 'window', 'exit']);
  });

  test('failed handoff marker keeps the existing run intact', () async {
    final steps = <String>[];
    final coordinator = SystemExitCoordinator(
      watchdogDuration: const Duration(seconds: 1),
      closeCore: () async => steps.add('core'),
      closeWindow: () async => steps.add('window'),
      exitApplication: () async => steps.add('exit'),
    );
    await expectLater(
      coordinator.exit(
        cleanup: () async => steps.add('cleanup'),
        handoff: (
          begin: () async => throw StateError('write failed'),
          commit: () async => steps.add('commit'),
        ),
      ),
      throwsStateError,
    );
    expect(steps, isEmpty);
    await coordinator.exit(cleanup: () async => steps.add('cleanup'));
    expect(steps, ['cleanup', 'window', 'core', 'exit']);
  });

  test('coalesces repeated exit requests and runs cleanup once', () async {
    final closeCoreCompleter = Completer<void>();
    final calls = <String>[];
    final coordinator = SystemExitCoordinator(
      watchdogDuration: const Duration(hours: 1),
      closeWindow: () async => calls.add('window'),
      closeCore: () async {
        calls.add('core');
        await closeCoreCompleter.future;
      },
      exitApplication: () async => calls.add('exit'),
    );

    final first = coordinator.exit(cleanup: () async => calls.add('cleanup'));
    final second = coordinator.exit(
      cleanup: () async => calls.add('unexpected cleanup'),
    );
    await Future<void>.delayed(Duration.zero);

    expect(identical(first, second), isTrue);
    expect(calls, ['cleanup', 'window', 'core']);

    closeCoreCompleter.complete();
    await Future.wait([first, second]);

    expect(calls, ['cleanup', 'window', 'core', 'exit']);
  });

  testWidgets('watchdog and normal completion share one application exit', (
    tester,
  ) async {
    final closeCoreCompleter = Completer<void>();
    var closeCoreEntered = false;
    var exitCount = 0;
    final coordinator = SystemExitCoordinator(
      watchdogDuration: const Duration(milliseconds: 1),
      closeWindow: () async {},
      closeCore: () {
        closeCoreEntered = true;
        return closeCoreCompleter.future;
      },
      exitApplication: () async => exitCount++,
    );

    final operation = coordinator.exit(cleanup: () async {});
    await tester.pump();
    expect(closeCoreEntered, isTrue);
    expect(closeCoreCompleter.isCompleted, isFalse);
    expect(exitCount, 0);

    await tester.pump(const Duration(milliseconds: 1));
    expect(closeCoreCompleter.isCompleted, isFalse);
    expect(exitCount, 1);
    closeCoreCompleter.complete();
    await operation;
    expect(exitCount, 1);
  });

  test('cleanup failure does not skip window or Core shutdown', () async {
    final calls = <String>[];
    final coordinator = SystemExitCoordinator(
      watchdogDuration: const Duration(hours: 1),
      closeWindow: () async => calls.add('window'),
      closeCore: () async => calls.add('core'),
      exitApplication: () async => calls.add('exit'),
    );

    await expectLater(
      coordinator.exit(
        cleanup: () async {
          calls.add('cleanup');
          throw StateError('cleanup failed');
        },
      ),
      throwsStateError,
    );

    expect(calls, ['cleanup', 'window', 'core', 'exit']);
  });

  group('SystemAction exit orchestration', () {
    late TestSystemAction action;
    late ProviderContainer container;

    setUp(() {
      action = TestSystemAction();
      container = ProviderContainer(
        overrides: [systemActionProvider.overrideWith(() => action)],
      );
      globalState.container = container;
      container.read(systemActionProvider.notifier);
    });

    tearDown(() {
      final gate = action.closeCoreGate;
      if (gate != null && !gate.isCompleted) {
        gate.complete();
      }
      container.dispose();
    });

    SystemAction notifier() => container.read(systemActionProvider.notifier);

    test('runs cleanup, window, Core and application exit in order', () async {
      await notifier().handleExit();

      expect(action.calls, ['cleanup', 'window', 'core', 'exit']);
      expect(action.cleanupNeedSave, [true]);
    });

    test('forwards an explicit save opt-out to resource cleanup', () async {
      await notifier().handleExit(false);

      expect(action.cleanupNeedSave, [false]);
    });

    test('concurrent exit requests share one shutdown', () async {
      action.closeCoreGate = Completer<void>();

      final first = notifier().handleExit();
      final second = notifier().handleExit(true);
      await Future<void>.delayed(Duration.zero);

      expect(action.calls, ['cleanup', 'window', 'core']);

      action.closeCoreGate!.complete();
      await Future.wait([first, second]);

      expect(action.calls, ['cleanup', 'window', 'core', 'exit']);
      expect(action.cleanupNeedSave, [true]);
    });

    test('a later exit request never restarts a finished shutdown', () async {
      await notifier().handleExit();
      await notifier().handleExit();

      expect(action.calls, ['cleanup', 'window', 'core', 'exit']);
    });

    test(
      'the watchdog exits the application when Core shutdown hangs',
      () async {
        action.watchdog = const Duration(milliseconds: 1);
        action.closeCoreGate = Completer<void>();

        final operation = notifier().handleExit();
        expect(action.calls, isNot(contains('exit')));
        await action.exitObserved.future.timeout(const Duration(seconds: 5));

        expect(action.closeCoreGate!.isCompleted, isFalse);
        expect(action.calls, ['cleanup', 'window', 'core', 'exit']);

        action.closeCoreGate!.complete();
        await operation;

        expect(
          action.calls.where((call) => call == 'exit').length,
          1,
          reason: 'the watchdog and normal completion share one exit',
        );
      },
    );

    test('a cleanup failure still closes the window, Core and app', () async {
      action.cleanupError = StateError('cleanup failed');

      await expectLater(notifier().handleExit(), throwsStateError);

      expect(action.calls, ['cleanup', 'window', 'core', 'exit']);
    });
  });

  test(
    'saving preferences captures the latest normal window geometry',
    () async {
      await mockPreferences();
      const geometry = WindowProps(width: 1180, height: 760, left: 72, top: 48);
      windowPort = _GeometryWindowPort(geometry);
      final action = _PersistenceSystemAction();
      final container = ProviderContainer(
        overrides: [systemActionProvider.overrideWith(() => action)],
      );
      globalState.container = container;
      addTearDown(() {
        windowPort = null;
        container.dispose();
      });

      container.read(systemActionProvider.notifier);
      await action.persist();

      expect(container.read(windowSettingProvider), geometry);
      expect((await preferences.getConfig())?.windowProps, geometry);
    },
  );

  test(
    'a geometry failure does not prevent saving the current config',
    () async {
      await mockPreferences();
      const current = WindowProps(width: 900, height: 640, left: 24, top: 16);
      windowPort = _GeometryWindowPort(
        const WindowProps(),
        error: StateError('window unavailable'),
      );
      final action = _PersistenceSystemAction();
      final container = ProviderContainer(
        overrides: [
          windowSettingProvider.overrideWithBuild((_, _) => current),
          systemActionProvider.overrideWith(() => action),
        ],
      );
      globalState.container = container;
      addTearDown(() {
        windowPort = null;
        container.dispose();
      });

      container.read(systemActionProvider.notifier);
      await action.persist();

      expect((await preferences.getConfig())?.windowProps, current);
    },
  );

  group('SystemAction setting toggles', () {
    late ProviderContainer container;

    setUp(() {
      container = ProviderContainer();
      globalState.container = container;
    });

    tearDown(() => container.dispose());

    test('updateTun flips the patched Core tun flag', () {
      final before = container.read(patchClashConfigProvider).tun.enable;

      container.read(systemActionProvider.notifier).updateTun();

      expect(container.read(patchClashConfigProvider).tun.enable, !before);
    });

    test('updateSystemProxy flips the system proxy flag', () {
      final before = container.read(networkSettingProvider).systemProxy;

      container.read(systemActionProvider.notifier).updateSystemProxy();

      expect(container.read(networkSettingProvider).systemProxy, !before);
    });

    test('updateAutoLaunch flips the auto launch flag', () {
      final before = container.read(appSettingProvider).autoLaunch;

      container.read(systemActionProvider.notifier).updateAutoLaunch();

      expect(container.read(appSettingProvider).autoLaunch, !before);
    });
  });
}
