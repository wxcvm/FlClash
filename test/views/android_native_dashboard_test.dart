import 'dart:convert';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/ui/list_item.dart';
import 'package:fl_clash/views/config/android_native_dashboard.dart';
import 'package:fl_clash/views/config/general.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/preferences.dart';
import '../helpers/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('$packageName/service');
  final methods = <String>[];
  final service = Service();
  final sample = {
    'networkGeneration': 1,
    'networkReady': true,
    'rateAvailable': true,
    'status': {
      'trafficAvailable': true,
      'upload': 1024,
      'download': 2048,
      'uploadTotal': 4096,
      'downloadTotal': 8192,
      'memory': 2048,
      'goroutines': 5,
      'connections': 2,
    },
    'groups': [
      {
        'tag': 'Route',
        'type': 'selector',
        'selected': 'A',
        'selectable': true,
        'items': [
          {'tag': 'A', 'type': 'shadowsocks', 'delay': 12},
          {'tag': 'B', 'type': 'shadowsocks', 'delay': 23},
        ],
      },
    ],
    'outbounds': [
      {'tag': 'A', 'type': 'shadowsocks', 'delay': 12},
      {'tag': 'B', 'type': 'shadowsocks', 'delay': 23},
    ],
    'logs': ['test log line'],
  };

  setUp(() async {
    await mockPreferences();
    methods.clear();
    service.nativeStatusUnavailable.value = false;
    service.nativeStatus.value = AndroidNativeStatus.fromMap({
      'engine': 'sing-box',
      'state': 'STARTED',
      'sdk': 35,
      'available': true,
      'startedAt': 1000,
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          methods.add(call.method);
          return switch (call.method) {
            'nativeSnapshot' || 'nativeStatusSnapshot' => jsonEncode(sample),
            'nativeQualitySnapshot' => jsonEncode({
              'tag': 'A',
              'state': 'running',
              'networkGeneration': 1,
              'currentNetworkGeneration': 1,
            }),
            'startNativeQuality' || 'cancelNativeQuality' => true,
            _ => throw PlatformException(code: 'unexpected'),
          };
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    service.nativeStatus.value = null;
    service.nativeStatusUnavailable.value = false;
  });

  Future<void> open(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TestApp(
        wrapInProviderScope: true,
        locale: const Locale('en'),
        child: child,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('native Tools opens Mihomo settings without a native action', (
    tester,
  ) async {
    await open(
      tester,
      const AndroidNativeDashboard(
        home: true,
        section: AndroidNativeSection.tools,
      ),
    );
    final l = currentAppLocalizations;
    final before = List<String>.of(methods);
    expect(find.byType(SpeedTestSettingsItem), findsOneWidget);
    await tester.tap(find.text(l.speedTestSettings));
    await tester.pumpAndSettle();
    expect(find.byType(SpeedTestSettingsView), findsOneWidget);
    expect(find.text(l.speedTestSettingsScope), findsOneWidget);
    expect(methods, before);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'standalone keeps overview, proxies and logs without live polling',
    (tester) async {
      await open(tester, const AndroidNativeDashboard());
      expect(find.text('运行概览'), findsOneWidget);
      expect(find.text('累计流量'), findsOneWidget);
      expect(find.text('Route · selector'), findsOneWidget);
      expect(find.text('真实下载 / 上传测速'), findsOneWidget);
      expect(find.text('查看最近日志'), findsOneWidget);
      await tester.tap(find.text('查看最近日志'));
      await tester.pumpAndSettle();
      expect(find.text('test log line'), findsOneWidget);
      await tester.pump(const Duration(seconds: 12));
      expect(methods, ['nativeSnapshot']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('sections reuse the snapshot, log state and single live timer', (
    tester,
  ) async {
    final section = ValueNotifier(AndroidNativeSection.overview);
    addTearDown(section.dispose);
    await open(
      tester,
      ValueListenableBuilder<AndroidNativeSection>(
        valueListenable: section,
        builder: (_, value, _) =>
            AndroidNativeDashboard(home: true, section: value),
      ),
    );
    expect(find.text('累计流量'), findsOneWidget);
    expect(find.text('停止 sing-box'), findsOneWidget);
    expect(find.text('Route · selector'), findsNothing);
    expect(methods, ['nativeSnapshot']);

    section.value = AndroidNativeSection.proxies;
    await tester.pumpAndSettle();
    expect(find.text('Route · selector'), findsOneWidget);
    expect(find.text('开启持续智能优选'), findsOneWidget);
    expect(find.text('停止 sing-box'), findsNothing);
    expect(methods, ['nativeSnapshot']);

    section.value = AndroidNativeSection.logs;
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看最近日志'));
    await tester.pumpAndSettle();
    expect(find.text('test log line'), findsOneWidget);
    section.value = AndroidNativeSection.overview;
    await tester.pumpAndSettle();
    section.value = AndroidNativeSection.logs;
    await tester.pumpAndSettle();
    expect(find.text('收起日志'), findsOneWidget);
    expect(find.text('test log line'), findsOneWidget);
    expect(methods, ['nativeSnapshot']);

    await tester.pump(const Duration(seconds: 4));
    expect(methods, ['nativeSnapshot', 'nativeStatusSnapshot']);
    section.value = AndroidNativeSection.proxies;
    await tester.pumpAndSettle();
    section.value = AndroidNativeSection.overview;
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    expect(methods, [
      'nativeSnapshot',
      'nativeStatusSnapshot',
      'nativeStatusSnapshot',
    ]);

    service.nativeStatus.value = AndroidNativeStatus.fromMap({
      'engine': 'idle',
      'state': 'STOPPED',
    });
    section.value = AndroidNativeSection.proxies;
    await tester.pumpAndSettle();
    expect(find.text('Route · selector'), findsNothing);
    await tester.pump(const Duration(seconds: 8));
    expect(methods.length, 3);

    service.nativeStatus.value = AndroidNativeStatus.fromMap({
      'engine': 'sing-box',
      'state': 'STARTED',
      'startedAt': 2000,
    });
    await tester.pumpAndSettle();
    expect(find.text('Route · selector'), findsOneWidget);
    expect(methods, [
      'nativeSnapshot',
      'nativeStatusSnapshot',
      'nativeStatusSnapshot',
      'nativeSnapshot',
    ]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'quality in progress can still be canceled after changing section',
    (tester) async {
      final section = ValueNotifier(AndroidNativeSection.proxies);
      addTearDown(section.dispose);
      await open(
        tester,
        ValueListenableBuilder<AndroidNativeSection>(
          valueListenable: section,
          builder: (_, value, _) =>
              AndroidNativeDashboard(home: true, section: value),
        ),
      );
      final qualityA = find.byWidgetPredicate(
        (widget) =>
            widget is ListItem &&
            widget.title is Text &&
            (widget.title as Text).data == 'A' &&
            widget.subtitle is Text &&
            (widget.subtitle as Text).data!.contains('点击进行带宽测试'),
      );
      await tester.ensureVisible(qualityA);
      await tester.tap(qualityA);
      await tester.pumpAndSettle();
      expect(find.text('取消本轮测速'), findsOneWidget);
      expect(methods, [
        'nativeSnapshot',
        'startNativeQuality',
        'nativeQualitySnapshot',
      ]);
      section.value = AndroidNativeSection.overview;
      await tester.pumpAndSettle();
      expect(find.text('取消本轮测速'), findsOneWidget);
      expect(
        methods.where((method) => method == 'startNativeQuality').length,
        1,
      );
      expect(
        methods.where((method) => method == 'cancelNativeQuality'),
        isEmpty,
      );
      await tester.tap(find.text('取消本轮测速'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('取消本轮测速'), findsNothing);
      section.value = AndroidNativeSection.proxies;
      await tester.pumpAndSettle();
      expect(find.text('已取消'), findsOneWidget);
      expect(
        methods.where((method) => method == 'startNativeQuality').length,
        1,
      );
      expect(
        methods.where((method) => method == 'cancelNativeQuality').length,
        2,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'unknown owner unmount does not cancel old or recovered session',
    (tester) async {
      await open(
        tester,
        ValueListenableBuilder<bool>(
          valueListenable: service.nativeStatusUnavailable,
          builder: (_, unavailable, _) => unavailable
              ? const SizedBox.shrink()
              : const AndroidNativeDashboard(
                  home: true,
                  section: AndroidNativeSection.proxies,
                ),
        ),
      );
      await tester.tap(
        find.byWidgetPredicate(
          (widget) =>
              widget is ListItem &&
              widget.title is Text &&
              (widget.title as Text).data == 'A' &&
              widget.subtitle is Text &&
              (widget.subtitle as Text).data!.contains('点击进行带宽测试'),
        ),
      );
      await tester.pumpAndSettle();
      expect(methods, [
        'nativeSnapshot',
        'startNativeQuality',
        'nativeQualitySnapshot',
      ]);
      // Status value deliberately remains stale during the unmount.
      service.nativeStatusUnavailable.value = true;
      await tester.pump();
      expect(find.byType(AndroidNativeDashboard), findsNothing);
      expect(methods.length, 3);
      service.nativeStatus.value = AndroidNativeStatus.fromMap({
        'engine': 'sing-box',
        'state': 'STARTED',
        'startedAt': 2000,
      });
      service.nativeStatusUnavailable.value = false;
      await tester.pumpAndSettle();
      expect(methods, [
        'nativeSnapshot',
        'startNativeQuality',
        'nativeQualitySnapshot',
        'nativeSnapshot',
      ]);
      await tester.pump(const Duration(seconds: 4));
      expect(methods, [
        'nativeSnapshot',
        'startNativeQuality',
        'nativeQualitySnapshot',
        'nativeSnapshot',
        'nativeStatusSnapshot',
      ]);
      expect(find.text('取消本轮测速'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 8));
      expect(methods.length, 5);
      expect(tester.takeException(), isNull);
    },
  );
}
