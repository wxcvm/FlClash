import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/views/config/android_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

const _concordInfo = ValueKey('android-core-concord-info');
const _singBoxInfo = ValueKey('android-core-singbox-info');
const _mihomoAction = ValueKey('android-core-mihomo-action');
const _switchMihomo = ValueKey('android-core-switch-mihomo');
const _nativeStop = ValueKey('android-core-native-stop');

class _RecordMihomo extends SetupAction {
  _RecordMihomo(this.change);
  final Future<bool> Function(bool running) change;

  @override
  void build() {}

  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) =>
      change(running);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('$packageName/service');
  late Service service;
  final calls = <String>[];
  final transitions = <bool>[];
  late Map<String, Object?> response;
  late bool failStatusRead;

  void setRunState(String engine, {bool stopping = false}) {
    final alt = engine == 'concord' || engine == 'sing-box';
    response.addAll({
      'engine': engine,
      'state': stopping
          ? 'STOPPING'
          : engine == 'idle'
          ? 'STOPPED'
          : 'STARTED',
      'nativeOwner': alt,
      'mihomoSuspended': alt,
      'startedAt': engine == 'idle' ? 0 : 1700000000000,
    });
  }

  setUp(() {
    service = Service();
    calls.clear();
    transitions.clear();
    failStatusRead = false;
    response = {'sdk': 37, 'available': true, 'concordAdmission': 'ready'};
    setRunState('idle');
    service.nativeStatus.value = null;
    service.nativeStatusUnavailable.value = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'nativeCoreStatus':
              if (failStatusRead) throw PlatformException(code: 'OFFLINE');
              return Map.of(response);
            case 'startMihomoCore':
              setRunState('mihomo');
              return true;
            case 'stopNativeCore':
              setRunState('idle');
              return true;
            default:
              throw PlatformException(code: 'UNEXPECTED_${call.method}');
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    service.nativeStatus.value = null;
    service.nativeStatusUnavailable.value = false;
  });

  Future<void> open(
    WidgetTester tester, {
    Locale locale = const Locale('zh'),
    double textScale = 1,
    bool readOnly = false,
    bool hasProfile = true,
  }) async {
    tester.view.physicalSize = const Size(320, 650);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          setupActionProvider.overrideWith(
            () => _RecordMihomo((running) async {
              transitions.add(running);
              setRunState(running ? 'mihomo' : 'idle');
              return true;
            }),
          ),
          currentProfileProvider.overrideWithValue(
            hasProfile
                ? const Profile(
                    id: 42,
                    label: '现有订阅',
                    autoUpdateDuration: Duration.zero,
                  )
                : null,
          ),
        ],
        child: HostApp(
          locale: locale,
          builder: (context, child) => wrapAppScopes(context, child!),
          home: AndroidCoreView(readOnly: readOnly),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<Finder> reveal(WidgetTester tester, Finder tile) async {
    // Scroll the actual phone viewport, not a 1000px viewport that may hide
    // layout issues in the below-fold alternative core rows.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      tile,
      140,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(tile.hitTestable(), findsOneWidget);
    return tile;
  }

  Future<void> staysInformational(WidgetTester tester, Key key) async {
    final row = await reveal(tester, find.byKey(key));
    final name = key == _concordInfo ? 'Concord' : 'sing-box';
    expect(
      find.descendant(of: row, matching: find.textContaining(name)),
      findsWidgets,
    );
    final before = calls.length;
    final route = ModalRoute.of(tester.element(row));
    await tester.tap(row, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(calls.length, before);
    expect(transitions, isEmpty);
    expect(route?.isCurrent, isTrue, reason: 'no dialog, picker or route');
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'ready Android alternatives stay read-only at 320dp and 200% Chinese text',
    (tester) async {
      await open(tester, textScale: 2);
      final primary = await reveal(tester, find.byKey(_mihomoAction));
      expect(
        find.descendant(of: primary, matching: find.textContaining('Mihomo')),
        findsWidgets,
      );
      for (final key in [_concordInfo, _singBoxInfo]) {
        await staysInformational(tester, key);
      }
      for (final caption in [
        '从独立 YAML 启动 Concord',
        '从 JSON 文件启动',
        '检查订阅兼容性',
        '仅导入节点',
      ]) {
        expect(find.text(caption, skipOffstage: false), findsNothing);
      }
      expect(calls, ['nativeCoreStatus']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unavailable alternatives remain read-only in English locale', (
    tester,
  ) async {
    response.addAll({
      'sdk': 28,
      'available': false,
      'concordAdmission': 'unavailable',
    });
    await open(tester, locale: const Locale('en'));
    await staysInformational(tester, _concordInfo);
    await staysInformational(tester, _singBoxInfo);
    expect(calls, ['nativeCoreStatus']);
  });

  testWidgets('Mihomo still starts and stops through its normal flow', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(await reveal(tester, find.byKey(_mihomoAction)));
    await tester.pumpAndSettle();
    await tester.tap(await reveal(tester, find.byKey(_mihomoAction)));
    await tester.pumpAndSettle();
    expect(transitions, [true, false]);
    expect(calls, everyElement('nativeCoreStatus'));
    expect(tester.takeException(), isNull);
  });

  for (final (engine, label) in [
    ('concord', 'Concord'),
    ('sing-box', 'sing-box'),
  ]) {
    testWidgets('already-running $label can still be explicitly stopped', (
      tester,
    ) async {
      setRunState(engine);
      await open(tester);
      expect(response['engine'], engine);
      await tester.tap(await reveal(tester, find.byKey(_nativeStop)));
      await tester.pumpAndSettle();
      expect(response['engine'], 'idle');
      expect(calls.where((name) => name != 'nativeCoreStatus'), [
        'stopNativeCore',
      ]);
      expect(transitions, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'only an explicit request switches an old session back to Mihomo',
    (tester) async {
      setRunState('concord');
      await open(tester);
      expect(calls, ['nativeCoreStatus']);
      await tester.tap(await reveal(tester, find.byKey(_switchMihomo)));
      await tester.pumpAndSettle();
      expect(response['engine'], 'mihomo');
      expect(calls.where((name) => name != 'nativeCoreStatus'), [
        'startMihomoCore',
      ]);
      expect(transitions, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a stale core read never enables an alternative or changes settings',
    (tester) async {
      // Prime a cached ready response, then reproduce a failed bridge refresh.
      service.nativeStatus.value = AndroidNativeStatus.fromMap(response);
      failStatusRead = true;
      await open(tester);
      await staysInformational(tester, _concordInfo);
      await staysInformational(tester, _singBoxInfo);
      expect(calls, ['nativeCoreStatus']);
    },
  );
}
