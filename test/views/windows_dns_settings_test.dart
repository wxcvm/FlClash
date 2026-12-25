import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/config/dns.dart';
import 'package:fl_clash/views/config/network.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/preferences.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _RecordingSetup extends SetupAction {
  final applied = <({bool force, bool selected})>[];
  List<bool> results = [];

  @override
  void build() {}

  @override
  Future<bool> applyProfile({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
  }) async {
    applied.add((
      force: force,
      selected: await preferences.getFollowWindowsSystemDns(),
    ));
    return results.removeAt(0);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late _RecordingSetup setup;

  Future<void> pumpPage(
    WidgetTester tester,
    Widget page, {
    bool running = false,
  }) async {
    await mockPreferences();
    setup = _RecordingSetup();
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        isStartProvider.overrideWithValue(running),
        setupActionProvider.overrideWith(() => setup),
      ],
    );
    globalState.container = container;
    addTearDown(container.dispose);
    const window = Size(1000, 1600);
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container.read(viewSizeProvider.notifier).value = window;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(child: page),
      ),
    );
    await tester.pumpAndSettle();
  }

  Widget editor() => system.isWindows
      ? const GlobalDnsSettingsView()
      : const Column(children: [WindowsAdGuardDnsItem()]);

  Future<void> showConfirmation(WidgetTester tester) async {
    final l = currentAppLocalizations;
    await tester.tap(find.text(l.adguardDnsModeTitle));
    await tester.pumpAndSettle();
    expect(find.text(l.cancel), findsOneWidget);
  }

  testWidgets('only Global DNS owns the Windows-gated resolver editor', (
    tester,
  ) async {
    await pumpPage(tester, const SystemProxySection());
    expect(find.byType(WindowsAdGuardDnsItem), findsNothing);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: GlobalDnsSettingsView()),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byType(WindowsAdGuardDnsItem),
      system.isWindows ? findsOneWidget : findsNothing,
    );
    expect(await preferences.getFollowWindowsSystemDns(), isFalse);
    expect(setup.applied, isEmpty);
  });

  testWidgets('cancel leaves saved preference and profile untouched', (
    tester,
  ) async {
    await pumpPage(tester, editor(), running: true);
    final l = currentAppLocalizations;
    final profile = container.read(patchClashConfigProvider);
    await showConfirmation(tester);
    expect(find.text(l.adguardDnsSystemMode), findsOneWidget);
    await tester.tap(find.text(l.cancel));
    await tester.pumpAndSettle();
    expect(await preferences.getFollowWindowsSystemDns(), isFalse);
    expect(setup.applied, isEmpty);
    expect(container.read(patchClashConfigProvider), profile);
  });

  testWidgets('stopped core confirmation saves without applying a profile', (
    tester,
  ) async {
    await pumpPage(tester, editor());
    final l = currentAppLocalizations;
    final profile = container.read(patchClashConfigProvider);
    await showConfirmation(tester);
    await tester.tap(find.text(l.adguardDnsSystemMode));
    await tester.pumpAndSettle();
    expect(await preferences.getFollowWindowsSystemDns(), isTrue);
    expect(find.text('Mihomo · ${l.adguardDnsSystemMode}'), findsOneWidget);
    expect(setup.applied, isEmpty);
    expect(container.read(patchClashConfigProvider), profile);
  });

  testWidgets('running core confirmation forces exactly one mock apply', (
    tester,
  ) async {
    await pumpPage(tester, editor(), running: true);
    final l = currentAppLocalizations;
    final profile = container.read(patchClashConfigProvider);
    setup.results = [true, true];
    await showConfirmation(tester);
    await tester.tap(find.text(l.adguardDnsSystemMode));
    await tester.pumpAndSettle();
    expect(await preferences.getFollowWindowsSystemDns(), isTrue);
    expect(setup.applied, [(force: true, selected: true)]);
    await showConfirmation(tester);
    await tester.tap(find.text(l.adguardDnsProfileMode));
    await tester.pumpAndSettle();
    expect(await preferences.getFollowWindowsSystemDns(), isFalse);
    expect(setup.applied, [
      (force: true, selected: true),
      (force: true, selected: false),
    ]);
    expect(container.read(patchClashConfigProvider), profile);
  });

  testWidgets('rejected mock apply rolls back and rereads prior preference', (
    tester,
  ) async {
    await pumpPage(tester, editor(), running: true);
    final l = currentAppLocalizations;
    final profile = container.read(patchClashConfigProvider);
    setup.results = [false, true];
    await showConfirmation(tester);
    await tester.tap(find.text(l.adguardDnsSystemMode));
    await tester.pumpAndSettle();
    expect(await preferences.getFollowWindowsSystemDns(), isFalse);
    expect(setup.applied, [
      (force: true, selected: true),
      (force: true, selected: false),
    ]);
    expect(find.textContaining('已恢复原 DNS 配置'), findsOneWidget);
    expect(container.read(patchClashConfigProvider), profile);
    await showConfirmation(tester);
    expect(find.text(l.adguardDnsSystemMode), findsOneWidget);
    await tester.tap(find.text(l.cancel));
    await tester.pumpAndSettle();
    expect(setup.applied, hasLength(2));
  });
}
