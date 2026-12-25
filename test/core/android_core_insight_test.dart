import 'package:fl_clash/core/android_core_insight.dart';
import 'package:fl_clash/l10n/l10n_en.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AndroidNativeStatus status({
    required String engine,
    required String state,
    bool available = true,
    bool nativeOwner = false,
  }) => AndroidNativeStatus(
    available: available,
    engine: engine,
    state: state,
    nativeOwner: nativeOwner,
  );

  test('Concord owns Android VPN independently of sing-box availability', () {
    final current = AndroidNativeStatus.fromMap({
      'engine': 'concord',
      'state': 'STARTED',
      'concordAvailable': true,
    });
    expect(current.concordAvailable, isTrue);
    expect(current.ownsRuntime, isTrue);
    final actions = AndroidCoreActions(current, refreshFailed: false);
    expect(actions.nativeRunning, isTrue);
    expect(actions.canStopNative, isTrue);
    expect(actions.canControlMihomo, isFalse);
    expect(
      AndroidCoreInsight.fromStatus(current, hasProfile: true).engine,
      'Concord',
    );
  });

  test('Concord preflight is independent of the optional sing-box package', () {
    const idle = AndroidNativeStatus(
      available: false,
      concordAvailable: true,
      engine: 'idle',
      nativeOwner: false,
      state: 'STOPPED',
    );
    const actions = AndroidCoreActions(idle, refreshFailed: false);
    expect(actions.canPrepareConcord, isTrue);
    expect(actions.canPrepareNative, isFalse);
    expect(
      const AndroidCoreActions(idle, refreshFailed: true).canPrepareConcord,
      isFalse,
    );
  });

  test('availability is not mistaken for an active sing-box runtime', () {
    final insight = AndroidCoreInsight.fromStatus(
      status(engine: 'mihomo', state: 'STARTED'),
      hasProfile: true,
    );
    expect(insight.engine, 'Mihomo');
    expect(insight.status, '已启动');
    expect(insight.explanation, contains('已安装'));
    expect(insight.suggestion, contains('按需切换内核'));
    expect(insight.suggestion, isNot(contains('Karing')));
  });

  test('native engine reports startup without claiming connectivity', () {
    final insight = AndroidCoreInsight.fromStatus(
      status(engine: 'sing-box', state: 'STARTED', nativeOwner: true),
      hasProfile: true,
    );
    expect(insight.engine, 'sing-box');
    expect(insight.suggestion, contains('不代表节点可用'));
  });

  test('stopped VPN is not reported as a running default core', () {
    final insight = AndroidCoreInsight.fromStatus(
      status(engine: 'idle', state: 'STOPPED'),
      hasProfile: false,
    );
    expect(insight.engine, '未运行');
    expect(insight.status, '已停止');
    expect(insight.suggestion, contains('尚未选择订阅'));
  });

  test('unsettled ownership is shown as a transition', () {
    final insight = AndroidCoreInsight.fromStatus(
      status(engine: 'idle', state: 'STOPPED', nativeOwner: true),
      hasProfile: true,
    );
    expect(insight.status, '状态未稳定');
  });

  test('startup and stale status are explicit', () {
    final starting = AndroidCoreInsight.fromStatus(
      status(engine: 'idle', state: 'STARTING'),
      hasProfile: true,
    );
    expect(starting.status, '切换中');
    final failed = AndroidCoreInsight.fromStatus(
      status(engine: 'mihomo', state: 'STARTED'),
      hasProfile: true,
      refreshFailed: true,
    );
    expect(failed.status, '读取失败');
  });

  test('only confirmed stable runtime allows native preparation', () {
    for (final value in <AndroidNativeStatus?>[
      null,
      status(engine: 'idle', state: 'STARTING'),
      status(engine: 'mihomo', state: 'STOPPING'),
      status(engine: 'mihomo', state: 'STARTED', available: false),
      status(engine: 'idle', state: 'STOPPED', nativeOwner: true),
      const AndroidNativeStatus(
        available: true,
        engine: 'mihomo',
        state: 'STARTED',
        nativeOwner: false,
        mihomoSuspended: true,
      ),
      status(engine: 'sing-box', state: 'STARTED', nativeOwner: true),
      status(engine: 'unknown', state: 'STARTED'),
    ]) {
      expect(
        AndroidCoreActions(value, refreshFailed: false).canPrepareNative,
        isFalse,
      );
    }
    for (final value in [
      status(engine: 'mihomo', state: 'STARTED'),
      status(engine: 'idle', state: 'STOPPED'),
    ]) {
      expect(
        AndroidCoreActions(value, refreshFailed: false).canPrepareNative,
        isTrue,
      );
      expect(
        AndroidCoreActions(value, refreshFailed: true).canPrepareNative,
        isFalse,
      );
    }
  });

  test('native controls follow ownership and reject stale status', () {
    final running = status(
      engine: 'sing-box',
      state: 'STARTED',
      nativeOwner: true,
    );
    final active = AndroidCoreActions(running, refreshFailed: false);
    expect(active.nativeRunning, isTrue);
    expect(active.canStopNative, isTrue);
    final stale = AndroidCoreActions(running, refreshFailed: true);
    expect(stale.nativeRunning, isFalse);
    expect(stale.canStopNative, isFalse);
    final residual = AndroidCoreActions(
      status(engine: 'idle', state: 'STOPPED', nativeOwner: true),
      refreshFailed: false,
    );
    expect(residual.nativeRunning, isFalse);
    expect(residual.canStopNative, isTrue);
  });

  group('native start disposition', () {
    const mihomo = AndroidNativeStatus(
      available: true,
      engine: 'mihomo',
      nativeOwner: false,
      state: 'STARTED',
      startedAt: 12,
    );
    const restored = AndroidNativeStatus(
      available: true,
      engine: 'mihomo',
      nativeOwner: false,
      state: 'STARTED',
      startedAt: 34,
    );
    const idle = AndroidNativeStatus(
      available: true,
      engine: 'idle',
      nativeOwner: false,
      state: 'STOPPED',
    );
    const concord = AndroidNativeStatus(
      available: true,
      engine: 'concord',
      nativeOwner: true,
      state: 'STARTED',
      startedAt: 56,
    );
    const rejected = AndroidNativeStartResult(
      started: false,
      restoredMihomo: false,
      error: 'untrusted native detail',
    );
    const rolledBack = AndroidNativeStartResult(
      started: false,
      restoredMihomo: true,
      error: 'untrusted native detail',
    );
    const startedResult = AndroidNativeStartResult(
      started: true,
      restoredMihomo: false,
      error: '',
    );

    AndroidNativeStartDisposition classify(
      AndroidNativeStartResult result,
      AndroidNativeStatus? after, {
      AndroidNativeStatus? before = mihomo,
      bool refreshFailed = false,
    }) => AndroidNativeStartDisposition.fromResult(
      result,
      before: before,
      after: after,
      refreshFailed: refreshFailed,
      expectedEngine: 'concord',
    );

    test('distinguishes preserved, restored and only observed Mihomo', () {
      expect(
        classify(rejected, mihomo),
        AndroidNativeStartDisposition.rejectedMihomoPreserved,
      );
      expect(
        classify(rolledBack, restored),
        AndroidNativeStartDisposition.rejectedMihomoRestored,
      );
      expect(
        classify(rejected, restored),
        AndroidNativeStartDisposition.rejectedMihomoObserved,
      );
    });

    test('does not claim fallback when state is unavailable', () {
      expect(
        classify(rolledBack, mihomo, refreshFailed: true),
        AndroidNativeStartDisposition.rejectedUnconfirmed,
      );
      expect(
        classify(rolledBack, null),
        AndroidNativeStartDisposition.rejectedUnconfirmed,
      );
      expect(
        classify(rolledBack, idle),
        AndroidNativeStartDisposition.rejectedStopped,
      );
    });

    test('failure presentation never includes native error details', () {
      final l = AppLocalizationsEn();
      for (final observed in [mihomo, restored, idle, null]) {
        final message = classify(rejected, observed).failureMessage(l);
        expect(message, contains(l.engineRejected));
        expect(message, isNot(contains(rejected.error)));
      }
      expect(
        classify(rolledBack, restored).failureMessage(l),
        l.engineFallback(l.engineRejected),
      );
      expect(
        classify(rolledBack, mihomo, refreshFailed: true).failureMessage(l),
        contains(l.unknown),
      );
    });

    test('success acknowledgement is distinct from settled observation', () {
      expect(
        classify(startedResult, concord),
        AndroidNativeStartDisposition.started,
      );
      expect(
        classify(startedResult, mihomo),
        AndroidNativeStartDisposition.startedUnconfirmed,
      );
      expect(
        classify(startedResult, concord, refreshFailed: true),
        AndroidNativeStartDisposition.startedUnconfirmed,
      );
    });
  });
}
