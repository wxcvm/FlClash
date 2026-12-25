import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/config/general.dart';
import 'package:fl_clash/views/config/network.dart';
import 'package:fl_clash/views/config/advanced.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:fl_clash/views/logs.dart';
import 'package:fl_clash/views/proxies/proxies.dart';
import 'package:fl_clash/ui/scaffold/scaffold.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';
import '../helpers/preferences.dart';

import 'package:prism_ui/prism_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = const Size(1000, 3000);
  });

  tearDown(() => container.dispose());

  Future<void> pumpGeneralView(
    WidgetTester tester, {
    Size window = const Size(1000, 3000),
    Widget child = const GeneralView(),
  }) async {
    container.read(viewSizeProvider.notifier).value = window;
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(child: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  PatchClashConfig config() => container.read(patchClashConfigProvider);

  testWidgets('keeps the update settings off the requests group', (
    tester,
  ) async {
    await pumpGeneralView(tester);
    final l = currentAppLocalizations;

    expect(find.widgetWithText(ListHeader, l.requests), findsOneWidget);
    expect(find.text(l.userAgent), findsOneWidget);
    expect(find.text(l.checkCertificate), findsOneWidget);
    expect(find.text(l.checkCertificateDesc), findsOneWidget);
    expect(find.text(l.autoCheckUpdate), findsNothing);
    expect(find.text(l.updateChannel), findsNothing);
    expect(find.text(l.onlyStatisticsProxy), findsNothing);
  });

  testWidgets('lists no override until one is added', (tester) async {
    await pumpGeneralView(tester);
    final l = currentAppLocalizations;

    expect(find.text(l.tcpConcurrent), findsNothing);
    expect(find.text(l.testUrl), findsNothing);
    expect(find.textContaining(l.generalOverrideDesc), findsOneWidget);

    await tester.tap(find.text(l.addOverrideEntry));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.tcpConcurrent));
    await tester.pumpAndSettle();
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    expect(config().generalOverrideKeys, {GeneralOverrideKey.tcpConcurrent});
    expect(config().tcpConcurrent, defaultClashConfig.tcpConcurrent);
    expect(find.text(l.tcpConcurrent), findsOneWidget);
  });

  testWidgets('removing an override resets its value', (tester) async {
    container
        .read(patchClashConfigProvider.notifier)
        .update(
          (state) => state.copyWith(
            ipv6: true,
            generalOverrideKeys: {GeneralOverrideKey.ipv6},
          ),
        );
    await pumpGeneralView(tester);
    final l = currentAppLocalizations;
    expect(find.text('IPv6'), findsOneWidget);
    expect(find.textContaining(l.ipv6Desc), findsOneWidget);

    await tester.tap(find.byTooltip(l.remove));
    await tester.pumpAndSettle();

    expect(config().generalOverrideKeys, isEmpty);
    expect(config().ipv6, defaultClashConfig.ipv6);
    expect(find.text('IPv6'), findsNothing);
  });

  testWidgets('the test URL takes only a URL', (tester) async {
    container
        .read(patchClashConfigProvider.notifier)
        .update(
          (state) =>
              state.copyWith(generalOverrideKeys: {GeneralOverrideKey.testUrl}),
        );
    await pumpGeneralView(tester, child: const SpeedTestSettingsView());
    final l = currentAppLocalizations;

    await tester.tap(find.text(l.testUrl));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'not a url');
    await tester.tap(find.text(l.submit));
    await tester.pumpAndSettle();
    expect(find.text(l.urlTip(l.testUrl)), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'https://probe.test/204');
    await tester.tap(find.text(l.submit));
    await tester.pumpAndSettle();
    expect(config().testUrl, 'https://probe.test/204');
    expect(container.read(realTestUrlProvider()), 'https://probe.test/204');
    expect(
      container.read(realTestUrlProvider('https://group.test/204')),
      'https://group.test/204',
    );
  });

  testWidgets('speed test overrides preserve every other selected key', (
    tester,
  ) async {
    container
        .read(patchClashConfigProvider.notifier)
        .update(
          (state) => state.copyWith(
            testUrl: 'https://probe.test/204',
            tcpConcurrent: !defaultClashConfig.tcpConcurrent,
            generalOverrideKeys: {
              GeneralOverrideKey.testUrl,
              GeneralOverrideKey.tcpConcurrent,
            },
          ),
        );
    final l = currentAppLocalizations;
    await pumpGeneralView(tester);
    expect(find.text(l.testUrl), findsNothing);
    expect(find.text(l.delayTestTimeout), findsNothing);
    expect(find.text(l.downloadProbeUrl), findsNothing);
    expect(find.text(l.tcpConcurrent), findsOneWidget);
    await tester.tap(find.byTooltip(l.remove));
    await tester.pumpAndSettle();
    expect(config().generalOverrideKeys, {GeneralOverrideKey.testUrl});
    expect(config().testUrl, 'https://probe.test/204');

    container
        .read(patchClashConfigProvider.notifier)
        .update(
          (state) => state.copyWith(
            tcpConcurrent: !defaultClashConfig.tcpConcurrent,
            generalOverrideKeys: {
              GeneralOverrideKey.testUrl,
              GeneralOverrideKey.tcpConcurrent,
            },
          ),
        );
    await pumpGeneralView(tester, child: const SpeedTestSettingsView());
    expect(find.text(l.tcpConcurrent), findsNothing);
    expect(find.text(l.testUrl), findsOneWidget);
    await tester.tap(find.byTooltip(l.remove));
    await tester.pumpAndSettle();
    expect(config().generalOverrideKeys, {GeneralOverrideKey.tcpConcurrent});
    expect(config().tcpConcurrent, !defaultClashConfig.tcpConcurrent);
    expect(config().testUrl, defaultClashConfig.testUrl);

    await tester.tap(find.text(l.addOverrideEntry));
    await tester.pumpAndSettle();
    expect(find.text(l.testUrl), findsOneWidget);
    expect(find.text(l.tcpConcurrent), findsNothing);
    await tester.tap(find.text(l.testUrl));
    await tester.pumpAndSettle();
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    expect(config().generalOverrideKeys, {
      GeneralOverrideKey.testUrl,
      GeneralOverrideKey.tcpConcurrent,
    });
    expect(config().tcpConcurrent, !defaultClashConfig.tcpConcurrent);
  });

  testWidgets('Tools opens the canonical speed settings with no groups', (
    tester,
  ) async {
    await mockPreferences();
    await pumpGeneralView(tester, child: const ToolsView());
    final l = currentAppLocalizations;
    expect(find.byType(SpeedTestSettingsItem), findsOneWidget);
    await tester.tap(find.text(l.speedTestSettings));
    await tester.pumpAndSettle();
    expect(find.byType(SpeedTestSettingsView), findsOneWidget);
    expect(find.text(l.delayTestTimeout), findsOneWidget);
    expect(find.text(l.downloadProbeUrl), findsOneWidget);
    expect(find.text(l.speedTestSettingsScope), findsOneWidget);
    expect(find.textContaining(l.speedTestOverrideScope), findsOneWidget);
    await tester.tap(find.text(l.delayTestTimeout));
    await tester.pumpAndSettle();
    final nextTimeout = delayTestTimeoutOptions.firstWhere(
      (value) => value != container.read(appSettingProvider).delayTestTimeout,
    );
    await tester.tap(find.text('$nextTimeout ms'));
    await tester.pumpAndSettle();
    expect(container.read(appSettingProvider).delayTestTimeout, nextTimeout);

    await tester.tap(find.text(l.downloadProbeUrl));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'http://probe.test/file');
    await tester.tap(find.text(l.submit));
    await tester.pumpAndSettle();
    expect(find.text(l.downloadProbeInvalidUrl), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'https://probe.test/file');
    await tester.tap(find.text(l.submit));
    await tester.pumpAndSettle();
    expect(
      container.read(appSettingProvider).downloadProbeUrl,
      'https://probe.test/file',
    );
    await tester.tap(find.text(l.downloadProbeUrl));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text(l.submit));
    await tester.pumpAndSettle();
    expect(container.read(appSettingProvider).downloadProbeUrl, isEmpty);
  });

  for (final style in ProxiesType.values) {
    testWidgets(
      'empty ${style.name} Proxies links to speed settings; picker does not',
      (tester) async {
        await mockPreferences();
        container
            .read(proxiesStyleSettingProvider.notifier)
            .update((state) => state.copyWith(type: style));
        await pumpGeneralView(tester, child: const ProxiesView());
        final l = currentAppLocalizations;
        final scaffold = tester.widget<Scaffold>(
          find
              .descendant(
                of: find.byType(ProxiesView),
                matching: find.byType(Scaffold),
              )
              .first,
        );
        final shortcut = scaffold.menuItems.singleWhere(
          (item) => item.label == l.speedTestSettings,
        );
        shortcut.onPressed!();
        await tester.pumpAndSettle();
        expect(find.byType(SpeedTestSettingsView), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpGeneralView(tester, child: const ProxiesView(picker: true));
        final pickerScaffold = tester.widget<Scaffold>(
          find
              .descendant(
                of: find.byType(ProxiesView),
                matching: find.byType(Scaffold),
              )
              .first,
        );
        expect(pickerScaffold.menuItems, isEmpty);
      },
    );
  }

  for (final window in [const Size(1000, 3000), const Size(400, 3000)]) {
    testWidgets(
      'inbound and connection policy have one canonical Network editor at width ${window.width}',
      (tester) async {
        await mockPreferences();
        container
            .read(patchClashConfigProvider.notifier)
            .update(
              (state) => state.copyWith(
                allowLan: false,
                externalController: ExternalControllerStatus.close,
                secret: '',
                findProcessMode: FindProcessMode.strict,
              ),
            );
        container
            .read(networkSettingProvider.notifier)
            .update(
              (state) => state.copyWith.authentication(
                enable: false,
                username: '',
                password: '',
              ),
            );
        container
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(closeConnections: false));
        await pumpGeneralView(tester, window: window);
        final l = currentAppLocalizations;
        final labels = [
          l.port,
          l.allowLan,
          l.externalController,
          l.authentication,
          l.alwaysFindProcess,
          l.autoCloseConnections,
        ];
        for (final label in labels) {
          expect(find.text(label), findsNothing, reason: label);
        }
        expect(find.text(l.userAgent), findsOneWidget);
        expect(find.text(l.autoRun), findsOneWidget);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(
              child: ToolsView(canonicalProfilesAvailable: true),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(CoreSettingsSection), findsOneWidget);
        expect(
          tester
              .widget<CoreSettingsSection>(find.byType(CoreSettingsSection))
              .canonicalProfilesAvailable,
          isTrue,
        );
        expect(
          tester
              .widget<ConcordMitmSection>(find.byType(ConcordMitmSection))
              .canonicalProfilesAvailable,
          isTrue,
        );
        expect(find.text(l.network), findsOneWidget);
        await tester.tap(find.text(l.network));
        await tester.pumpAndSettle();
        expect(find.byType(NetworkListView), findsOneWidget);
        for (final label in labels) {
          expect(find.text(label), findsOneWidget, reason: label);
        }
        expect(find.byType(NetworkInboundSection), findsOneWidget);
        expect(find.byType(NetworkConnectionSection), findsOneWidget);
        expect(find.byType(ExternalControllerSecretItem), findsNothing);
        expect(find.byType(AuthenticationAccountItem), findsNothing);
        expect(find.byType(AuthenticationPasswordItem), findsNothing);

        Future<void> toggle(String label) async {
          final target = find.descendant(
            of: find.widgetWithText(DecorationListItem, label),
            matching: find.byType(Switch),
          );
          expect(target, findsOneWidget);
          await tester.ensureVisible(target);
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        await toggle(l.allowLan);
        expect(config().allowLan, isTrue);
        await toggle(l.externalController);
        expect(config().externalController, ExternalControllerStatus.open);
        expect(config().secret, isNotEmpty);
        expect(find.byType(ExternalControllerSecretItem), findsOneWidget);
        await toggle(l.authentication);
        final auth = container.read(networkSettingProvider).authentication;
        expect(auth.enable, isTrue);
        expect(auth.username, isNotEmpty);
        expect(auth.password, isNotEmpty);
        expect(find.byType(AuthenticationAccountItem), findsOneWidget);
        expect(find.byType(AuthenticationPasswordItem), findsOneWidget);
        await toggle(l.alwaysFindProcess);
        expect(config().findProcessMode, FindProcessMode.always);
        await toggle(l.autoCloseConnections);
        expect(container.read(appSettingProvider).closeConnections, isTrue);
        expect(config().generalOverrideKeys, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final window in [const Size(1000, 3000), const Size(400, 3000)]) {
    testWidgets(
      'Tools diagnostics owns log setting and viewer at width ${window.width}',
      (tester) async {
        await mockPreferences();
        navigationPort = navigation;
        addTearDown(() => navigationPort = null);
        container
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(openLogs: false));
        final logLevel = config().logLevel;
        await pumpGeneralView(tester, window: window);
        final l = currentAppLocalizations;
        expect(find.text(l.logcat), findsNothing);
        expect(find.text(l.logsAndDiagnostics), findsNothing);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(child: ToolsView()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(l.logcat), findsOneWidget);
        expect(
          find.widgetWithText(ListHeader, l.logsAndDiagnostics),
          findsOneWidget,
        );
        expect(find.text(l.logs), findsNothing);
        Finder toggle() => find.descendant(
          of: find.widgetWithText(DecorationListItem, l.logcat),
          matching: find.byType(Switch),
        );
        await tester.ensureVisible(toggle());
        await tester.tap(toggle());
        await tester.pumpAndSettle();
        expect(container.read(appSettingProvider).openLogs, isTrue);
        expect(find.text(l.logcat), findsOneWidget);
        expect(find.text(l.logs), findsOneWidget);
        await tester.tap(find.text(l.logs));
        await tester.pumpAndSettle();
        expect(find.byType(LogsView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(LogsView),
            matching: find.text(l.logcat),
          ),
          findsNothing,
        );
        Navigator.of(tester.element(find.byType(LogsView))).pop();
        await tester.pumpAndSettle();
        expect(find.byType(LogsView), findsNothing);
        await tester.tap(toggle());
        await tester.pumpAndSettle();
        expect(container.read(appSettingProvider).openLogs, isFalse);
        expect(find.text(l.logcat), findsOneWidget);
        expect(find.text(l.logs), findsNothing);
        expect(config().logLevel, logLevel);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
