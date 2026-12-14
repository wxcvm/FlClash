import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/features.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/connection/requests.dart';
import 'package:fl_clash/views/connection/requests_memory.dart';
import 'package:fl_clash/views/connection/topology.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/glyph_finders.dart';
import '../helpers/preferences.dart';
import '../helpers/status_menu.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late SharedPreferences store;
  late List<TrackerInfo> entries;
  late int queries;
  setUp(() async {
    await mockPreferences();
    store = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
    container.listen(patchClashConfigProvider, (_, _) {});
    container.listen(requestsProvider, (_, _) {});
    entries = [];
    queries = 0;
  });
  tearDown(() => container.dispose());

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(600, 1000),
    RequestsSegment? segment,
    ConnectionStatus? status,
    bool topology = false,
    ScrollController? controller,
    Locale locale = const Locale('en'),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container.read(viewSizeProvider.notifier).update((_) => size);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          locale: locale,
          child: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: RequestsView(
                segment: segment,
                status: status,
                initialTopology: topology,
                scrollController: controller,
                connectionsReader: () async => entries,
                httpQuery:
                    ({int? before, int? since, required int limit}) async {
                      queries++;
                      return const MitmQueryPage(capturing: true, version: 1);
                    },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  }

  Future<void> reopen(WidgetTester tester) async {
    await close(tester);
    await preferences.rebind();
    await open(tester);
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  Future<void> order(WidgetTester tester, String from, String to) async {
    await tap(tester, from);
    await tester.tap(
      find.descendant(of: find.byType(PopupMenu), matching: find.text(to)),
    );
    await tester.pumpAndSettle();
  }

  ConditionFilterController<T, S> filters<T extends Object, S extends Enum>(
    WidgetTester tester,
  ) => tester
      .widget<ConditionFilterRow<T, S>>(find.byType(ConditionFilterRow<T, S>))
      .controller;
  Map<String, Object?> saved() => {
    for (final key in store.getKeys())
      if (key.startsWith('requests.v1.')) key: store.get(key),
  };
  testWidgets(
    'an untouched view writes nothing; no polling or capture preference is added',
    (tester) async {
      await open(tester);
      expect(shownStatusText(tester), 'All 0');
      expect(find.text('Time'), findsOneWidget);
      expect(saved(), isEmpty);
      expect(queries, 0);
      await close(tester);
      expect(saved(), isEmpty);
    },
  );

  testWidgets(
    'main entry remembers tab, status and order separately, even across a desktop reopen',
    (tester) async {
      await open(tester);
      await pickStatus(tester, 'Active 0');
      await order(tester, 'Time', 'Speed');
      await tap(tester, 'DNS');
      await pickStatus(tester, 'Cache 0');
      await close(tester);
      await open(tester, size: const Size(1300, 900));
      expect(shownStatusText(tester), 'Cache 0');
      await tap(tester, 'Connections');
      expect(shownStatusText(tester), 'Active 0');
      expect(find.text('Speed'), findsOneWidget);
      await pickStatus(tester, 'All 0');
      await reopen(tester);
      expect(find.text('Total traffic'), findsOneWidget);
      await pickStatus(tester, 'Failed 0');
      expect(find.text('Total traffic'), findsNothing);
      expect(find.text('Speed'), findsNothing);
      await pickStatus(tester, 'Active 0');
      expect(find.text('Speed'), findsOneWidget);
      await close(tester);
    },
  );
  testWidgets(
    'saved totals change rendered order and restored statuses apply to the very first rows',
    (tester) async {
      entries = [
        for (final (id, second, download) in [
          ('big', 1, 900),
          ('small', 2, 10),
        ])
          TrackerInfo(
            id: id,
            start: DateTime.utc(2026, 1, 1, 0, 0, second),
            download: download,
            metadata: Metadata(network: 'tcp', host: '$id.test'),
            chains: const ['DIRECT'],
            rule: 'MATCH',
            rulePayload: '',
          ),
      ];
      for (final row in entries) {
        container.read(requestsProvider.notifier).addRequest(row);
      }
      await open(tester);
      await order(tester, 'Time', 'Total traffic');
      await reopen(tester);
      expect(find.byType(RecordMinuteHeader), findsNothing);
      expect(
        tester.getTopLeft(find.text('big.test')).dy,
        lessThan(tester.getTopLeft(find.text('small.test')).dy),
      );
      await pickStatus(tester, 'Failed 0');
      await reopen(tester);
      expect(find.text('big.test'), findsNothing);
      expect(find.text('small.test'), findsNothing);
      await close(tester);
    },
  );
  testWidgets(
    'condition dialog adds a supported choice, clear all removes it after reopening',
    (tester) async {
      await open(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(ConditionFilterRow<TrackerInfo, ConnectionStatus>),
          matching: find.byGlyph(AppGlyphs.add),
        ),
      );
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      await tester.tap(
        find.descendant(of: dialog, matching: find.text('Protocol')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(of: dialog, matching: find.byType(EditableText)),
        'tcp',
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(TextButton, 'Add'));
      await tester.pumpAndSettle();
      await reopen(tester);
      expect(filters<TrackerInfo, ConnectionStatus>(tester).conditions, [
        ConnectionCondition(ConnectionField.net, 'tcp'),
      ]);
      await tap(tester, 'Clear all');
      await reopen(tester);
      expect(
        filters<TrackerInfo, ConnectionStatus>(tester).conditions,
        isEmpty,
      );
      expect(find.byType(ConditionBlock<TrackerInfo>), findsNothing);
      await close(tester);
    },
  );
  testWidgets(
    'fixed choice operators and facets survive; names, paths, IP, searches and free text do not',
    (tester) async {
      await open(tester);
      final fixed = ConnectionCondition(
        ConnectionField.net,
        'udp',
        match: ConditionMatch.equals,
        excludes: true,
      );
      const facet = RecordFilter(RecordFacetKind.network, 'tcp');
      filters<TrackerInfo, ConnectionStatus>(tester)
        ..addCondition(fixed)
        ..add(facet)
        ..addCondition(
          ConnectionCondition(ConnectionField.host, 'private.test'),
        )
        ..addCondition(ConnectionCondition(ConnectionField.ip, '192.0.2.20'))
        ..addCondition(ConnectionCondition(ConnectionField.net, 'tcp-private'))
        ..add(const RecordFilter(RecordFacetKind.app, 'private-app'));
      tester
          .widget<Scaffold>(find.byType(Scaffold).last)
          .searchState!
          .onSearch('private-search');
      await tester.pumpAndSettle();
      expect(saved(), {
        'requests.v1.connections.filters':
            '[["net","udp","equals",true],["network","tcp"]]',
      });
      await reopen(tester);
      final current = filters<TrackerInfo, ConnectionStatus>(tester);
      expect(current.conditions, [fixed]);
      expect(current.filters, [facet]);
      current.clearConditions();
      await tester.pumpAndSettle();
      await tap(tester, 'DNS');
      final pick = RecordCondition(
        DnsField.type,
        'AAAA',
        match: ConditionMatch.equals,
      );
      filters<DnsQuery, DnsStatus>(tester)
        ..addCondition(pick)
        ..addCondition(RecordCondition(DnsField.domain, 'private.test'))
        ..addCondition(
          RecordCondition(DnsField.upstream, 'https://private.test/dns-query'),
        );
      await reopen(tester);
      expect(filters<DnsQuery, DnsStatus>(tester).conditions, [pick]);
      expect(saved().toString(), isNot(contains('private')));
      await close(tester);
    },
  );
  testWidgets(
    'unknown and mistyped settings remain harmless, and corrupt data is not copied on write',
    (tester) async {
      await store.setString('requests.v1.tab', 'old');
      await store.setInt('requests.v1.connections.status', 2);
      await store.setString('requests.v1.order', 'automatic');
      await store.setString(
        'requests.v1.connections.filters',
        '[["host","private.test","equals",false],["net","tcp","future",false],["type","AAAA"],null,7]',
      );
      await store.setString('requests.v1.dns.filters', '{');
      await store.setString('requests.v1.dns.status', 'cached');
      await open(tester);
      expect(shownStatusText(tester), 'All 0');
      expect(find.text('Time'), findsOneWidget);
      expect(
        filters<TrackerInfo, ConnectionStatus>(tester).conditions,
        isEmpty,
      );
      expect(filters<TrackerInfo, ConnectionStatus>(tester).filters, isEmpty);
      filters<TrackerInfo, ConnectionStatus>(
        tester,
      ).addCondition(ConnectionCondition(ConnectionField.net, 'tcp'));
      expect(
        store.getString('requests.v1.connections.filters'),
        '[["net","tcp","contains",false]]',
      );
      await tester.pumpAndSettle();
      await tap(tester, 'DNS');
      expect(shownStatusText(tester), 'Cache 0');
      expect(filters<DnsQuery, DnsStatus>(tester).conditions, isEmpty);
      await close(tester);
    },
  );
  testWidgets(
    'a dashboard entry opens unfiltered and writes only the option changed, not the whole sheet',
    (tester) async {
      await store.setString('requests.v1.tab', 'dns');
      await store.setString('requests.v1.connections.status', 'failed');
      await store.setString('requests.v1.order', 'speed');
      await store.setString(
        'requests.v1.connections.filters',
        '[["network","udp"]]',
      );
      final previous = saved();
      await open(tester, status: ConnectionStatus.active);
      expect(shownStatusText(tester), 'Active 0');
      expect(find.text('Time'), findsOneWidget);
      expect(filters<TrackerInfo, ConnectionStatus>(tester).filters, isEmpty);
      expect(saved(), previous);
      await order(tester, 'Time', 'Total traffic');
      await close(tester);
      expect(saved(), {...previous, 'requests.v1.order': 'total'});
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await open(tester, controller: controller);
      expect(shownStatusText(tester), 'All 0');
      expect(find.text('Time'), findsOneWidget);
      await close(tester);
      await open(
        tester,
        segment: RequestsSegment.connections,
        topology: true,
        status: ConnectionStatus.active,
      );
      expect(find.byType(ConnectionTopology), findsOneWidget);
      expect(shownStatusText(tester), 'Active 0');
      await close(tester);
      await open(tester);
      expect(filters<DnsQuery, DnsStatus>(tester).status, DnsStatus.all);
      await close(tester);
    },
  );
  testWidgets(
    'a remembered HTTP tab never enables capture or reads it while disabled',
    (tester) async {
      await store.setString('requests.v1.tab', 'http');
      await open(tester);
      expect(find.text('HTTP'), findsNothing);
      expect(shownStatusText(tester), 'All 0');
      expect(queries, 0);
      expect(container.read(patchClashConfigProvider).mitm.capture, isFalse);
      expect(saved(), {'requests.v1.tab': 'http'});
      await close(tester);
    },
  );
  testWidgets(
    'narrow Chinese screen wraps a restored order beside the status without overflow',
    (tester) async {
      await store.setString('requests.v1.order', 'total');
      await open(
        tester,
        size: const Size(320, 700),
        locale: const Locale('zh'),
        scale: 1.6,
      );
      expect(find.text('总流量'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    },
  );
  if (rsFeature) {
    void capture(bool on) => container
        .read(patchClashConfigProvider.notifier)
        .update(
          (state) => state.copyWith(
            mitm: state.mitm.copyWith(enable: true, capture: on),
          ),
        );

    testWidgets(
      'capture hidden while selected temporarily falls back; next reopen can restore HTTP',
      (tester) async {
        capture(true);
        await open(tester);
        await tap(tester, 'HTTP');
        await pickStatus(tester, 'Rewritten 0');
        filters<MitmExchangeSummary, HttpRequestStatus>(tester)
          ..addCondition(RecordCondition(HttpField.method, 'POST'))
          ..addCondition(RecordCondition(HttpField.host, 'private.test'))
          ..addCondition(
            RecordCondition(HttpField.path, '/private?token=private'),
          );
        await tester.pumpAndSettle();
        expect(queries, greaterThan(0));
        expect(saved().toString(), isNot(contains('private')));
        capture(false);
        await tester.pumpAndSettle();
        expect(find.text('HTTP'), findsNothing);
        expect(shownStatusText(tester), 'All 0');
        final before = queries;
        await reopen(tester);
        expect(queries, before);
        expect(store.getString('requests.v1.tab'), 'http');
        capture(true);
        await reopen(tester);
        expect(shownStatusText(tester), 'Rewritten 0');
        expect(
          filters<MitmExchangeSummary, HttpRequestStatus>(tester).conditions,
          [RecordCondition(HttpField.method, 'POST')],
        );
        await close(tester);
      },
    );
  }
  test('stored fields never cross tabs', () {
    final active = connectionFilters();
    final dns = dnsFilters();
    addTearDown(active.dispose);
    addTearDown(dns.dispose);
    RequestsMemory.bind(RequestsSegment.connections, active);
    RequestsMemory.bind(RequestsSegment.dns, dns);
    active.status = ConnectionStatus.active;
    dns.status = DnsStatus.failed;
    expect(saved(), {
      'requests.v1.connections.status': 'active',
      'requests.v1.dns.status': 'failed',
    });
  });
}
