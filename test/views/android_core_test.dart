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

  Future<void> open(WidgetTester tester) async {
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
          locale: const Locale('zh'),
          builder: (context, child) => wrapAppScopes(context, child!),
          home: const AndroidCoreView(readOnly: false),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    're-entry refreshes ownership without restarting either service',
    (tester) async {
      await open(tester);
      expect(
        find.byKey(const ValueKey('android-core-singbox-info')),
        findsOneWidget,
      );
      expect(find.text('从 JSON 文件启动'), findsNothing);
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
  testWidgets(
    'installed experimental cores are informational and do not start on tap',
    (tester) async {
      status['available'] = false;
      status['concordAdmission'] = 'ready';
      await open(tester);
      final concord = find.byKey(const ValueKey('android-core-concord-info'));
      final singBox = find.byKey(const ValueKey('android-core-singbox-info'));
      expect(concord, findsOneWidget);
      expect(singBox, findsOneWidget);
      expect(find.text('已安装 · 尚不支持当前订阅'), findsOneWidget);
      expect(find.text('暂不可用 · 未检测到实验组件'), findsOneWidget);
      expect(find.text('从独立 YAML 启动 Concord'), findsNothing);
      expect(find.text('从 JSON 文件启动'), findsNothing);
      expect(find.text('停止 Mihomo'), findsOneWidget);
      await tester.tap(concord, warnIfMissed: false);
      await tester.tap(singBox, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(reads, ['nativeCoreStatus']);
    },
  );

  testWidgets('an active Concord session never offers a sing-box dashboard', (
    tester,
  ) async {
    status.addAll({
      'engine': 'concord',
      'nativeOwner': true,
      'mihomoSuspended': true,
      'concordAdmission': 'ready',
    });
    await open(tester);
    expect(find.text('Concord'), findsOneWidget);
    expect(find.text('停止 Concord'), findsOneWidget);
    expect(find.text('切回 Mihomo'), findsOneWidget);
    expect(find.text('节点、流量与日志'), findsNothing);
    expect(find.text('停止 sing-box'), findsNothing);
    expect(reads, ['nativeCoreStatus']);
  });

  testWidgets('older Android keeps useful Mihomo controls', (tester) async {
    status['available'] = false;
    status['sdk'] = 28;
    await open(tester);
    expect(find.text('停止 Mihomo'), findsOneWidget);
    expect(find.text('需要 Android 10 或更高版本'), findsNWidgets(2));
    expect(find.text('从 JSON 文件启动'), findsNothing);
  });
}
