import 'package:fl_clash/pages/home.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/views/config/android_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  const channel = MethodChannel('$packageName/service');
  late Map<String, Object?> status;
  final reads = <String>[];
  setUp(() {
    status = {
      'engine': 'mihomo',
      'state': 'STARTED',
      'sdk': 35,
      'available': true,
      'startedAt': 1700000000000,
    };
    Service().nativeStatus.value = null;
    Service().nativeStatusUnavailable.value = false;
    reads.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          reads.add(call.method);
          if (call.method != 'nativeCoreStatus') {
            throw PlatformException(code: 'unexpected');
          }
          return status;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    Service().nativeStatus.value = null;
    Service().nativeStatusUnavailable.value = false;
  });

  Future<void> open(WidgetTester tester, {Widget? home}) async {
    tester.view.physicalSize = const Size(360, 980);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentProfileProvider.overrideWithValue(
            const Profile(
              id: 42,
              label: 'Home',
              autoUpdateDuration: Duration.zero,
            ),
          ),
        ],
        child: HostApp(
          builder: (context, child) => wrapAppScopes(context, child!),
          home: home ?? const AndroidCoreView(readOnly: false),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    're-entry refreshes ownership without restarting either service',
    (tester) async {
      await open(tester);
      expect(find.text('检查订阅兼容性'), findsOneWidget);
      expect(find.text('从 JSON 文件启动'), findsOneWidget);
      expect(find.text('停止 Mihomo'), findsOneWidget);
      for (var i = 0; i < 5; i++) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        status['engine'] = i.isEven ? 'sing-box' : 'mihomo';
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(find.text(i.isEven ? '切回 Mihomo' : '停止 Mihomo'), findsOneWidget);
      }
      expect(reads, List.filled(6, 'nativeCoreStatus'));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('Concord re-entry exposes the correct owner without restarting', (
    tester,
  ) async {
    status['engine'] = 'concord';
    status['concordAvailable'] = true;
    await open(tester);
    expect(find.text('停止 Concord'), findsOneWidget);
    expect(find.text('切回 Mihomo'), findsOneWidget);
    expect(find.text('读取 Concord 流量和策略组'), findsOneWidget);
    expect(find.text('停止 sing-box'), findsNothing);
    expect(reads, ['nativeCoreStatus']);
  });
  testWidgets(
    'home routes a restored Concord VPN to its controls and returns on stop',
    (tester) async {
      status['engine'] = 'concord';
      status['concordAvailable'] = true;
      final owner = Service().nativeStatus;
      owner.value = AndroidNativeStatus.fromMap(status);
      await open(
        tester,
        home: AndroidRuntimeHome(
          status: owner,
          child: const Text('normal home'),
        ),
      );
      expect(find.text('停止 Concord'), findsOneWidget);
      expect(find.text('FlClash · sing-box'), findsNothing);
      expect(find.text('normal home'), findsNothing);
      expect(reads, ['nativeCoreStatus']);
      status['engine'] = 'idle';
      status['state'] = 'STOPPED';
      owner.value = AndroidNativeStatus.fromMap(status);
      await tester.pumpAndSettle();
      expect(find.text('normal home'), findsOneWidget);
      expect(find.text('停止 Concord'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('older Android keeps useful Mihomo controls', (tester) async {
    status['available'] = false;
    status['sdk'] = 28;
    await open(tester);
    expect(find.text('停止 Mihomo'), findsOneWidget);
    expect(find.text('需要 Android 10 或更高版本'), findsOneWidget);
    expect(find.text('从 JSON 文件启动'), findsNothing);
  });
}
