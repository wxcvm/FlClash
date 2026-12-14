import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/dns_presets.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/config/dns.dart';
import 'package:fl_clash/widgets/input.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

const _presetMenu = 'Built-in DNS addresses';
const _adGuard = 'https://dns.adguard-dns.com/dns-query';
const _cloudflare = 'https://cloudflare-dns.com/dns-query';
const _custom = 'https://router.lan/dns-query';
const _customEcs = 'https://router.lan/dns-query#ecs=203.0.113.0/24';
const _profileId = 7;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;

  Future<void> pumpDns(
    WidgetTester tester,
    DnsOverrideKey key,
    Dns dns, {
    bool profile = false,
    bool narrow = false,
    Size? viewport,
    Locale locale = const Locale('en'),
  }) async {
    final size =
        viewport ?? (narrow ? const Size(390, 840) : const Size(1200, 1000));
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(
          () => TestProfiles([
            Profile(
              id: _profileId,
              type: ProfileType.custom,
              autoUpdateDuration: Duration.zero,
              overrides: ProfileOverrides(dns: dns, dnsOverrideKeys: {key}),
            ),
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(viewSizeProvider.notifier).update((_) => size);
    if (!profile) {
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(dns: dns, dnsOverrideKeys: {key}));
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          locale: locale,
          child: profile ? DnsView.profile(_profileId) : const DnsView(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  PatchClashConfig global() => container.read(patchClashConfigProvider);

  ProfileOverrides local() =>
      container.read(profilesProvider).getProfile(_profileId)!.overrides;

  Future<void> openList(WidgetTester tester, String title) async {
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    expect(find.byType(ListEditView), findsOneWidget);
  }

  Future<void> openPicker(
    WidgetTester tester, {
    String label = _presetMenu,
  }) async {
    await tester.tap(find.byTooltip(currentAppLocalizations.add));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    expect(find.byType(SelectionSheet<DnsPreset>), findsOneWidget);
  }

  Finder option(String address) => find.descendant(
    of: find.byType(SelectionSheet<DnsPreset>),
    matching: find.text(address),
  );

  Future<void> pick(WidgetTester tester, String address) async {
    await tester.tap(option(address));
    await tester.pumpAndSettle();
    expect(find.byType(SelectionSheet<DnsPreset>), findsNothing);
  }

  testWidgets('default DNS keys and values are not created on entry', (
    tester,
  ) async {
    await pumpDns(tester, DnsOverrideKey.nameserver, defaultDns);
    await openList(tester, 'General DNS');
    await openPicker(tester);
    expect(option('https://doh.pub/dns-query'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byTooltip(currentAppLocalizations.save), findsNothing);
    expect(global().dns, defaultDns);
    expect(global().dnsOverrideKeys, {DnsOverrideKey.nameserver});
  });

  testWidgets('bootstrap lists IPs, not DoH or ad filtering', (tester) async {
    await pumpDns(
      tester,
      DnsOverrideKey.defaultNameserver,
      const Dns(defaultNameserver: ['udp://1.1.1.1:53']),
    );
    await openList(tester, 'Bootstrap DNS');
    await openPicker(tester);
    expect(find.text('UDP · unencrypted'), findsOneWidget);
    expect(find.text('DoH · encrypted HTTPS'), findsNothing);
    expect(option('1.1.1.1'), findsNothing);
    expect(option('1.0.0.1'), findsOneWidget);
    expect(option('94.140.14.14'), findsNothing);
    await pick(tester, '1.0.0.1');
    expect(global().dns.defaultNameserver, ['udp://1.1.1.1:53']);
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();
    expect(global().dns.defaultNameserver, ['udp://1.1.1.1:53', '1.0.0.1']);
    expect(global().dns.nameserver, defaultDns.nameserver);
  });

  testWidgets('proxy-node choices preserve bootstrap and traffic roles', (
    tester,
  ) async {
    await pumpDns(
      tester,
      DnsOverrideKey.proxyServerNameserver,
      const Dns(proxyServerNameserver: [_custom]),
    );
    await openList(tester, 'Proxy Node DNS');
    await openPicker(tester);
    expect(option(_adGuard), findsNothing);
    expect(
      option('https://unfiltered.adguard-dns.com/dns-query'),
      findsOneWidget,
    );
    await pick(tester, _cloudflare);
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();
    expect(global().dns.proxyServerNameserver, [_custom, _cloudflare]);
    expect(global().dns.nameserver, defaultDns.nameserver);
    expect(global().dns.defaultNameserver, defaultDns.defaultNameserver);
  });

  testWidgets(
    'direct draft appends, reorders and explicitly saves only its role',
    (tester) async {
      const original = Dns(
        directNameserver: [_customEcs, '192.168.1.2'],
        nameserver: ['192.168.1.3'],
        respectRules: true,
        directNameserverFollowPolicy: true,
      );
      await pumpDns(tester, DnsOverrideKey.directNameserver, original);
      await openList(tester, 'Direct Traffic DNS');
      await openPicker(tester);
      expect(find.text('AdGuard · Ads and tracker filtering'), findsWidgets);
      await pick(tester, _adGuard);
      final list = tester.widget<PrismReorderableListView>(
        find.byType(PrismReorderableListView),
      );
      list.onReorderItem(2, 0);
      await tester.pumpAndSettle();
      expect(global().dns, original);
      await tester.tap(find.byTooltip(currentAppLocalizations.save));
      await tester.pumpAndSettle();
      expect(
        global().dns,
        original.copyWith(
          directNameserver: [_adGuard, _customEcs, '192.168.1.2'],
        ),
      );
      expect(global().dnsOverrideKeys, {DnsOverrideKey.directNameserver});
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancel picker and discard draft do not save fallback DNS', (
    tester,
  ) async {
    await pumpDns(
      tester,
      DnsOverrideKey.fallback,
      const Dns(fallback: [_custom]),
      profile: true,
    );
    await openList(tester, 'Fallback DNS');
    await openPicker(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byTooltip(currentAppLocalizations.save), findsNothing);
    await openPicker(tester);
    await pick(tester, _adGuard);
    expect(local().dns.fallback, [_custom]);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text(currentAppLocalizations.cancel));
    await tester.pumpAndSettle();
    expect(local().dns.fallback, [_custom]);
    expect(global().dnsOverrideKeys, isEmpty);
    expect(find.byType(ListEditView), findsNothing);
  });

  testWidgets('a newer DNS list is not overwritten by a stale draft', (
    tester,
  ) async {
    await pumpDns(
      tester,
      DnsOverrideKey.nameserver,
      const Dns(nameserver: [_custom]),
    );
    await openList(tester, 'General DNS');
    await openPicker(tester);
    await pick(tester, _adGuard);
    const newer = ['tls://router.lan:853', '192.168.1.3'];
    container
        .read(patchClashConfigProvider.notifier)
        .update(
          (state) => state.copyWith(dns: state.dns.copyWith(nameserver: newer)),
        );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();
    expect(global().dns.nameserver, newer);
    expect(
      find.textContaining('changed while you were editing it'),
      findsOneWidget,
    );
  });

  testWidgets(
    'Chinese phone picker opens; profile save does not edit global DNS',
    (tester) async {
      await pumpDns(
        tester,
        DnsOverrideKey.nameserver,
        const Dns(nameserver: [_custom]),
        profile: true,
        narrow: true,
        locale: const Locale('zh'),
      );
      await openList(tester, '通用 DNS');
      await openPicker(tester, label: '内置 DNS 地址');
      expect(find.text('DoH · HTTPS 加密'), findsOneWidget);
      await pick(tester, _cloudflare);
      await tester.tap(find.byTooltip(currentAppLocalizations.save));
      await tester.pumpAndSettle();
      expect(local().dns.nameserver, [_custom, _cloudflare]);
      expect(global().dnsOverrideKeys, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'manual Add still rejects duplicates and accepts a private endpoint',
    (tester) async {
      await pumpDns(
        tester,
        DnsOverrideKey.nameserver,
        const Dns(nameserver: [_custom]),
      );
      await openList(tester, 'General DNS');
      final l = currentAppLocalizations;
      await tester.tap(find.byTooltip(l.add));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: find.byType(PopupMenu), matching: find.text(l.add)),
      );
      await tester.pumpAndSettle();
      final editor = find.byType(EntryDialog<String>);
      expect(editor, findsOneWidget);
      final field = find.descendant(
        of: editor,
        matching: find.byType(TextField),
      );
      await tester.enterText(field, _custom);
      await tester.tap(find.text(l.confirm));
      await tester.pumpAndSettle();
      expect(find.text(l.existsTip(l.value)), findsOneWidget);
      expect(global().dns.nameserver, [_custom]);

      const second = 'https://private.example/dns-query#DIRECT';
      await tester.enterText(field, second);
      await tester.tap(find.text(l.confirm));
      await tester.pumpAndSettle();
      expect(editor, findsNothing);
      expect(global().dns.nameserver, [_custom]);
      await tester.tap(find.byTooltip(l.save));
      await tester.pumpAndSettle();
      expect(global().dns.nameserver, [_custom, second]);
    },
  );

  testWidgets('reset restores the prior private endpoints and their order', (
    tester,
  ) async {
    const start = [_custom, '192.168.1.2'];
    await pumpDns(
      tester,
      DnsOverrideKey.nameserver,
      const Dns(nameserver: start),
    );
    await openList(tester, 'General DNS');
    await openPicker(tester);
    await pick(tester, _cloudflare);
    tester
        .widget<PrismReorderableListView>(find.byType(PrismReorderableListView))
        .onReorderItem(0, 2);
    await tester.pumpAndSettle();
    final l = currentAppLocalizations;
    await tester.tap(find.byTooltip(l.reset));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l.reset));
    await tester.pumpAndSettle();
    expect(find.text(_cloudflare), findsNothing);
    expect(
      tester.getTopLeft(find.text(start[0])).dy,
      lessThan(tester.getTopLeft(find.text(start[1])).dy),
    );
    expect(find.byTooltip(l.save), findsNothing);
    expect(global().dns.nameserver, start);
  });

  testWidgets('a mobile rebuilt list also refuses a stale save', (
    tester,
  ) async {
    await pumpDns(
      tester,
      DnsOverrideKey.nameserver,
      const Dns(nameserver: [_custom]),
      narrow: true,
    );
    await openList(tester, 'General DNS');
    await openPicker(tester);
    await pick(tester, _cloudflare);
    const newer = ['192.168.1.3', 'tls://router.lan:853'];
    container
        .read(patchClashConfigProvider.notifier)
        .update(
          (state) => state.copyWith(dns: state.dns.copyWith(nameserver: newer)),
        );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();
    expect(global().dns.nameserver, newer);
    expect(
      find.textContaining('changed while you were editing it'),
      findsOneWidget,
    );
  });
  testWidgets('large text on a small phone still allows selecting a preset', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpDns(
      tester,
      DnsOverrideKey.nameserver,
      const Dns(nameserver: [_custom]),
      viewport: const Size(320, 720),
    );
    await openList(tester, 'General DNS');
    await openPicker(tester);
    await pick(tester, _cloudflare);
    expect(global().dns.nameserver, [_custom]);
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();
    expect(global().dns.nameserver, [_custom, _cloudflare]);
    expect(tester.takeException(), isNull);
  });
}
