import 'package:fl_clash/core/android_core_insight.dart';
import 'package:fl_clash/core/android_native_status.dart';
import 'package:test/test.dart';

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

  test('availability is not mistaken for an active sing-box runtime', () {
    final insight = AndroidCoreInsight.fromStatus(
      status(engine: 'mihomo', state: 'STARTED'),
      hasProfile: true,
    );
    expect(insight.engine, 'Mihomo');
    expect(insight.status, '已启动');
    expect(insight.explanation, contains('Mihomo'));
    expect(insight.suggestion, isNot(contains('切换内核')));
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

  test(
    'the ordinary Android screen distinguishes installed, absent and old bridge',
    () {
      const idle = {
        'engine': 'idle',
        'state': 'STOPPED',
        'sdk': 35,
        'available': true,
        'concordAdmission': 'ready',
      };
      for (final flag in ['ready', 'incompatible', 'notReady', 'vpnDisabled']) {
        final actions = AndroidCoreActions(
          AndroidNativeStatus.fromMap({...idle, 'concordAdmission': flag}),
          refreshFailed: false,
        );
        expect(actions.canControlMihomo, isTrue);
        expect(
          actions.experimentalStatus(concord: true),
          AndroidExperimentalStatus.pendingSubscription,
        );
        expect(
          actions.experimentalStatus(concord: false),
          AndroidExperimentalStatus.pendingSubscription,
        );
      }
      final olderBridge = AndroidCoreActions(
        AndroidNativeStatus.fromMap({...idle}..remove('concordAdmission')),
        refreshFailed: false,
      );
      expect(
        olderBridge.experimentalStatus(concord: true),
        AndroidExperimentalStatus.notDetected,
      );

      final olderAndroid = AndroidCoreActions(
        AndroidNativeStatus.fromMap({...idle, 'sdk': 28}),
        refreshFailed: false,
      );
      expect(
        olderAndroid.experimentalStatus(concord: true),
        AndroidExperimentalStatus.unsupportedAndroid,
      );

      final stale = AndroidCoreActions(
        AndroidNativeStatus.fromMap(idle),
        refreshFailed: true,
      );
      expect(
        stale.experimentalStatus(concord: true),
        AndroidExperimentalStatus.unconfirmed,
      );
      expect(stale.canStopNative, isFalse);

      final busy = AndroidCoreActions(
        AndroidNativeStatus.fromMap({...idle, 'state': 'STARTING'}),
        refreshFailed: false,
      );
      expect(
        busy.experimentalStatus(concord: true),
        AndroidExperimentalStatus.checking,
      );
      expect(busy.canControlMihomo, isFalse);
    },
  );

  test('only a matching existing native session reports running', () {
    for (final engine in ['concord', 'sing-box']) {
      final snapshot = AndroidNativeStatus(
        available: true,
        engine: engine,
        state: 'STARTED',
        nativeOwner: true,
        mihomoSuspended: true,
        sdk: 35,
        concordAdmission: 'ready',
      );
      final actions = AndroidCoreActions(snapshot, refreshFailed: false);
      final concord = engine == 'concord';
      expect(
        actions.experimentalStatus(concord: concord),
        AndroidExperimentalStatus.running,
      );
      expect(
        actions.experimentalStatus(concord: !concord),
        AndroidExperimentalStatus.pendingSubscription,
      );
      expect(actions.canControlMihomo, isFalse);
      expect(actions.canStopNative, isTrue);
      final english = AndroidCoreInsight.fromStatus(
        snapshot,
        hasProfile: true,
        languageCode: 'en',
      );
      expect(english.suggestion, contains('does not verify connectivity'));
      expect(english.engine, concord ? 'Concord' : 'sing-box');
    }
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
}
