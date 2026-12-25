import 'package:fl_clash/pages/home.dart';
import 'package:fl_clash/manager/app_manager.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:fl_clash/views/connection/requests.dart';
import 'package:fl_clash/views/config/android_native_dashboard.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/views/dashboard/concord_home.dart';
import 'package:fl_clash/views/dashboard/widgets/android_core_status.dart';
import 'package:prism_ui/prism_ui.dart' show DecorationListItem;
import 'package:fl_clash/core/android_concord.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/preferences.dart';
import '../helpers/preferences.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/providers.dart';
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
  setUp(() async {
    await mockPreferences();
    await preferences.initCorePreference(hasDatabase: false);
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
          if (call.method == 'nativeStatusSnapshot') {
            return '{"generation":1,"upload":43,"download":302,"profileId":42}';
          }
          if (call.method == 'nativeSnapshot') {
            return '{"generation":1,"profileId":42,"groups":[{"type":"selector","name":"Route","now":"B","all":["A","B"]}]}';
          }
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
          navigationItemsStateProvider.overrideWithValue(
            NavigationItemsState(value: navigation.getItems()),
          ),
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
          locale: const Locale('en'),
          home: home ?? const AndroidCoreView(readOnly: false),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder profileRow() => find.byWidgetPredicate(
    (widget) =>
        widget is DecorationListItem &&
        widget.title is Text &&
        (widget.title as Text).data == 'Profile',
  );

  testWidgets(
    'normal dashboard core sheet shows only a current profile label',
    (tester) async {
      final owner = Service().nativeStatus;
      owner.value = AndroidNativeStatus.fromMap(status);
      await open(
        tester,
        home: const AndroidCoreStatusCard(canonicalProfilesAvailable: true),
      );
      await tester.tap(find.text('内核管理'));
      await tester.pumpAndSettle();
      expect(find.byType(AndroidCoreView), findsOneWidget);
      final row = tester.widget<DecorationListItem>(profileRow());
      expect((row.subtitle as Text).data, 'Home');
      expect(row.onPressed, isNull);
      expect(row.trailing, isNull);
      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      expect(find.byType(AndroidCoreView), findsOneWidget);
      expect(reads, ['nativeCoreStatus']);

      status['engine'] = 'idle';
      status['state'] = 'STARTING';
      status['nativeOwner'] = true;
      owner.value = AndroidNativeStatus.fromMap(status);
      await tester.pumpAndSettle();
      expect(
        tester.widget<DecorationListItem>(profileRow()).onPressed,
        isNotNull,
      );

      status['engine'] = 'mihomo';
      status['state'] = 'STARTED';
      status['nativeOwner'] = false;
      owner.value = AndroidNativeStatus.fromMap(status);
      await tester.pumpAndSettle();
      expect(tester.widget<DecorationListItem>(profileRow()).onPressed, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('standalone core management retains the profile shortcut', (
    tester,
  ) async {
    await open(tester);
    expect(
      tester.widget<DecorationListItem>(profileRow()).onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('read-only core details do not expose a profile editor', (
    tester,
  ) async {
    await open(tester, home: const AndroidCoreView());
    expect(profileRow(), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    're-entry refreshes ownership without restarting either service',
    (tester) async {
      await open(tester);
      expect(find.text('Default core'), findsOneWidget);
      expect(find.text('Disconnect'), findsOneWidget);
      expect(find.text('从 JSON 文件启动'), findsNothing);
      await tester.tap(find.text('More connection options'));
      await tester.pumpAndSettle();
      expect(find.text('从 JSON 文件启动'), findsOneWidget);
      for (var i = 0; i < 5; i++) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        status['engine'] = i.isEven ? 'sing-box' : 'mihomo';
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(find.text('Disconnect'), findsOneWidget);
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
    expect(find.text('Disconnect'), findsOneWidget);
    expect(find.text('Default core'), findsOneWidget);
    expect(find.text('More connection options'), findsNothing);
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
          unavailable: Service().nativeStatusUnavailable,
          child: const Text('normal home'),
        ),
      );
      expect(find.text('Disconnect'), findsOneWidget);
      expect(find.text('normal home'), findsNothing);
      expect(find.textContaining('302 B/s'), findsOneWidget);
      expect(reads, ['nativeStatusSnapshot']);
      await tester.tap(find.text('Proxies'));
      await tester.pumpAndSettle();
      expect(find.text('Route'), findsOneWidget);
      expect(find.text('B'), findsOneWidget);
      expect(reads, ['nativeStatusSnapshot', 'nativeSnapshot']);
      status['engine'] = 'idle';
      status['state'] = 'STOPPED';
      owner.value = AndroidNativeStatus.fromMap(status);
      await tester.pumpAndSettle();
      expect(find.text('normal home'), findsOneWidget);
      expect(find.text('Disconnect'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'canonical Android shell stays mounted across actual owner changes',
    (tester) async {
      final owner = Service().nativeStatus;
      final unusable = Service().nativeStatusUnavailable;
      owner.value = AndroidNativeStatus.fromMap(status);
      await open(
        tester,
        home: AndroidRuntimeHome(
          status: owner,
          unavailable: unusable,
          child: const Text('normal home'),
        ),
      );
      final shell = tester.element(find.byType(AppSidebarContainer));
      final container = ProviderScope.containerOf(shell);
      List<PageLabel> routeIds() => [
        for (final item
            in container.read(currentNavigationItemsStateProvider).value)
          item.label,
      ];
      final canonical = routeIds();
      expect(canonical, [
        PageLabel.dashboard,
        PageLabel.proxies,
        PageLabel.profiles,
        PageLabel.tools,
      ]);
      expect(find.text('normal home'), findsOneWidget);
      await tester.tap(find.text('Proxies').first);
      await tester.pumpAndSettle();
      expect(container.read(currentPageLabelProvider), PageLabel.proxies);

      void setOwner(String engine, String state, {int startedAt = 1000}) {
        status['engine'] = engine;
        status['state'] = state;
        status['startedAt'] = startedAt;
        owner.value = AndroidNativeStatus.fromMap(status);
      }

      setOwner('idle', 'STARTING');
      await tester.pumpAndSettle();
      expect(find.text('normal home'), findsNothing);
      expect(find.text('Unavailable'), findsOneWidget);
      expect(reads, isEmpty);
      expect(tester.element(find.byType(AppSidebarContainer)), same(shell));
      expect(routeIds(), canonical);
      expect(container.read(currentPageLabelProvider), PageLabel.proxies);
      expect(routeIds(), canonical);

      await tester.tap(find.text('Dashboard').first);
      await tester.pumpAndSettle();
      expect(find.byType(AndroidCoreView), findsOneWidget);
      expect(
        tester.widget<DecorationListItem>(profileRow()).onPressed,
        isNotNull,
      );
      expect(reads, ['nativeCoreStatus']);
      await tester.tap(find.text('Proxies').first);
      await tester.pumpAndSettle();
      expect(find.byType(AndroidCoreView), findsNothing);

      setOwner('concord', 'STARTED');
      await tester.pumpAndSettle();
      expect(find.text('Route'), findsOneWidget);
      expect(reads, ['nativeCoreStatus', 'nativeSnapshot']);
      expect(tester.element(find.byType(AppSidebarContainer)), same(shell));
      expect(routeIds(), canonical);

      unusable.value = true;
      await tester.pumpAndSettle();
      expect(find.text('Route'), findsNothing);
      expect(find.text('Unavailable'), findsOneWidget);
      expect(reads, ['nativeCoreStatus', 'nativeSnapshot']);
      unusable.value = false;
      setOwner('sing-box', 'STARTED', startedAt: 2000);
      await tester.pumpAndSettle();
      expect(find.byType(AndroidNativeDashboard), findsOneWidget);
      expect(
        tester
            .widget<AndroidNativeDashboard>(find.byType(AndroidNativeDashboard))
            .section,
        AndroidNativeSection.proxies,
      );
      expect(container.read(currentPageLabelProvider), PageLabel.proxies);
      expect(reads, ['nativeCoreStatus', 'nativeSnapshot', 'nativeSnapshot']);
      expect(tester.element(find.byType(AppSidebarContainer)), same(shell));
      expect(routeIds(), canonical);

      await tester.tap(find.text('Tools').first);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AndroidNativeDashboard>(find.byType(AndroidNativeDashboard))
            .section,
        AndroidNativeSection.tools,
      );
      expect(find.text('Default core'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      expect(reads, [
        'nativeCoreStatus',
        'nativeSnapshot',
        'nativeSnapshot',
        'nativeStatusSnapshot',
      ]);
      await tester.tap(find.text('Profiles').first);
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Unavailable'), findsOneWidget);
      expect(reads, [
        'nativeCoreStatus',
        'nativeSnapshot',
        'nativeSnapshot',
        'nativeStatusSnapshot',
      ]);
      await tester.pump(const Duration(seconds: 8));
      expect(reads, [
        'nativeCoreStatus',
        'nativeSnapshot',
        'nativeSnapshot',
        'nativeStatusSnapshot',
      ]);

      setOwner('idle', 'STOPPED');
      await tester.pumpAndSettle();
      expect(find.text('normal home'), findsOneWidget);
      expect(container.read(currentPageLabelProvider), PageLabel.profiles);
      expect(tester.element(find.byType(AppSidebarContainer)), same(shell));
      expect(routeIds(), canonical);
      expect(reads, [
        'nativeCoreStatus',
        'nativeSnapshot',
        'nativeSnapshot',
        'nativeStatusSnapshot',
      ]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'Concord Tools opens only a bound requests page and stops with owner',
    (tester) async {
      final owner = Service().nativeStatus;
      status['engine'] = 'concord';
      status['concordAvailable'] = true;
      owner.value = AndroidNativeStatus.fromMap(status);
      final commands = <String>[];
      final commandTimes = <DateTime>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'concordCommand') {
              final args = call.arguments as Map;
              expect(args['startedAt'], status['startedAt']);
              commands.add(args['method'] as String);
              commandTimes.add(tester.binding.clock.now());
              return '{"connections":[]}';
            }
            reads.add(call.method);
            if (call.method == 'nativeStatusSnapshot') return '{}';
            if (call.method == 'nativeCoreStatus') return status;
            throw PlatformException(code: 'unexpected');
          });
      await open(
        tester,
        home: AndroidRuntimeHome(
          status: owner,
          unavailable: Service().nativeStatusUnavailable,
          child: const Text('normal home'),
        ),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AndroidRuntimeHome)),
      );
      container
          .read(requestsProvider.notifier)
          .addRequest(
            TrackerInfo(
              id: 'old-mihomo',
              start: DateTime.utc(2026),
              metadata: const Metadata(network: 'tcp', host: 'old.invalid'),
              chains: const [],
              rule: 'MATCH',
              rulePayload: '',
            ),
          );
      await tester.tap(find.text('Tools').first);
      await tester.pumpAndSettle();
      final tools = tester.widget<ToolsView>(find.byType(ToolsView));
      final item = navigation.getItems().singleWhere(
        (item) => item.label == PageLabel.requests,
      );
      expect(
        tools.morePageBuilder!(tester.element(find.byType(ToolsView)), item),
        isA<AndroidConcordRequestsPage>(),
      );
      await tester.tap(find.text('Requests').first);
      await tester.pumpAndSettle();
      expect(find.byType(AndroidConcordRequestsPage), findsOneWidget);
      expect(find.byType(RequestsView), findsOneWidget);
      expect(commands, isNotEmpty);
      expect(commands, everyElement('connection.watch'));
      expect(find.text('old.invalid'), findsNothing);
      for (var index = 1; index < commandTimes.length; index++) {
        expect(
          commandTimes[index].difference(commandTimes[index - 1]),
          greaterThanOrEqualTo(const Duration(seconds: 1)),
        );
      }
      final beforeSwitch = commands.length;
      status['engine'] = 'mihomo';
      status['state'] = 'STARTED';
      owner.value = AndroidNativeStatus.fromMap(status);
      await tester.pumpAndSettle();
      expect(find.byType(RequestsView), findsNothing);
      expect(find.text('Unavailable'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(commands.length, beforeSwitch);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'Concord needs no sing-box package and the default is not the active engine',
    (tester) async {
      status['available'] = false;
      status['concordAvailable'] = true;
      await open(tester);
      expect(find.text('Switch to Concord'), findsOneWidget);
      expect(find.text('Check compatibility'), findsOneWidget);
      expect(find.text('Mihomo'), findsOneWidget);
      expect(find.text('More connection options'), findsNothing);
      expect(reads, ['nativeCoreStatus']);
    },
  );

  testWidgets('Concord dashboard and proxies are independent embedded pages', (
    tester,
  ) async {
    status['engine'] = 'concord';
    final owner = Service().nativeStatus;
    owner.value = AndroidNativeStatus.fromMap(status);
    final page = ValueNotifier(PageLabel.dashboard);
    addTearDown(page.dispose);
    await open(
      tester,
      home: ValueListenableBuilder<PageLabel>(
        valueListenable: page,
        builder: (_, label, _) => ConcordRuntimePage(
          startedAt: status['startedAt'] as int,
          page: label,
        ),
      ),
    );
    expect(find.text('Disconnect'), findsOneWidget);
    expect(find.textContaining('302 B/s'), findsOneWidget);
    expect(reads, ['nativeStatusSnapshot']);
    page.value = PageLabel.proxies;
    await tester.pumpAndSettle();
    expect(find.text('Disconnect'), findsNothing);
    expect(find.text('Route'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);
    expect(reads, ['nativeStatusSnapshot', 'nativeSnapshot']);
    page.value = PageLabel.dashboard;
    await tester.pumpAndSettle();
    expect(find.text('Route'), findsNothing);
    expect(find.text('Disconnect'), findsOneWidget);
    expect(reads, [
      'nativeStatusSnapshot',
      'nativeSnapshot',
      'nativeStatusSnapshot',
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
  testWidgets('Concord commands use only the confirmed live VPN session', (
    tester,
  ) async {
    final service = Service();
    status['engine'] = 'concord';
    service.nativeStatus.value = AndroidNativeStatus.fromMap(status);
    final startedAt = status['startedAt'] as int;
    final api = AndroidConcord(service, startedAt);
    final commands = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'concordCommand');
          final data = call.arguments as Map;
          expect(data['startedAt'], startedAt);
          commands.add(data['method'] as String);
          return switch (data['method']) {
            'connection.watch' =>
              '{"connections":[{"id":7,"network":"tcp","sourceIp":"127.0.0.1","sourcePort":1234,"destinationPort":80,"inboundType":"Tun","start":10,"chains":[],"providerChains":[],"upload":7,"download":10,"rule":"Match","dnsQueries":[]}]}',
            'connection.close' when data['argument'] == '7' => '{}',
            'usage.take' => '{"id":42,"entries":[]}',
            'usage.ack' when data['argument'] == '42' => '{}',
            'mitm.certificate' => '{}',
            _ => throw StateError('Unexpected command'),
          };
        });
    final connection = (await api.connections()).single;
    expect(connection.download, 10);
    await api.closeOne('concord:android:8:7');
    expect(commands, ['connection.watch']);
    await api.closeOne(connection.id);
    expect(await api.mitmCertificate(), isNull);
    final batch = await api.takeUsage();
    await api.ackUsage(batch.id);
    status['startedAt'] = startedAt + 1;
    service.nativeStatus.value = AndroidNativeStatus.fromMap(status);
    expect(api.readySession, isNull);
    await expectLater(api.closeAll(), throwsStateError);
    await expectLater(api.ackUsage(batch.id), throwsStateError);
    expect(commands, [
      'connection.watch',
      'connection.close',
      'mitm.certificate',
      'usage.take',
      'usage.ack',
    ]);
  });

  testWidgets('older Android keeps useful Mihomo controls', (tester) async {
    status['available'] = false;
    status['sdk'] = 28;
    await open(tester);
    expect(find.text('Disconnect'), findsOneWidget);
    expect(find.textContaining('需要 Android 10 或更高版本'), findsOneWidget);
    expect(find.text('从 JSON 文件启动'), findsNothing);
  });
}
