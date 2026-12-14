import 'package:fl_clash/features/usage/request_usage.dart';
import 'package:fl_clash/views/usage/usage_panel.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

UsageObservation _request(
  String id, {
  int hour = 10,
  int day = 13,
  int down = 75,
  String app = 'Browser',
  String host = 'example.org',
  List<String> chain = const ['DIRECT'],
}) => UsageObservation(
  id: id,
  start: DateTime(2026, 12, day, hour),
  up: 25,
  down: down,
  process: app,
  uid: 0,
  host: host,
  destinationIP: '',
  chains: chain,
);

final _sample = UsageSnapshot([
  _request('a'),
  _request(
    'b',
    hour: 14,
    app: 'Music',
    host: 'audio.test',
    down: 275,
    chain: ['West', 'Group'],
  ),
  _request('c', day: 12, chain: []),
  _request('d', day: 1, down: 175),
]);

Future<void> _pump(
  WidgetTester tester, {
  UsageSnapshot? snapshot,
  Size size = const Size(1100, 1050),
  Locale locale = const Locale('en'),
  double scale = 1,
  ValueNotifier<UsageSnapshot>? changes,
  ValueNotifier<DateTime>? clock,
}) async {
  final scroll = ScrollController();
  addTearDown(scroll.dispose);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  var period = UsagePeriod.day;
  await tester.pumpWidget(
    TestApp(
      locale: locale,
      child: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: ListenableBuilder(
            listenable: Listenable.merge([changes, clock]),
            builder: (context, _) => StatefulBuilder(
              builder: (context, rebuild) => UsagePanel(
                snapshot: changes?.value ?? snapshot ?? _sample,
                capacity: 2000,
                today: clock?.value ?? DateTime(2026, 12, 13, 17),
                period: period,
                onPeriod: (value) => rebuild(() => period = value),
                formatBytes: (bytes) => '$bytes B',
                controller: scroll,
                padding: const EdgeInsets.all(16),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'calendar navigation and all three dimensions use the same sample',
    (tester) async {
      await _pump(tester);
      expect(find.text('400 B'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(find.text('↓ 350 B'), findsOneWidget);
      expect(find.text('↑ 50 B'), findsOneWidget);
      for (final text in [
        'Apps & processes',
        'Hosts & IPs',
        'Exits',
        'Music',
        'audio.test',
        'West',
      ]) {
        expect(find.text(text), findsOneWidget);
      }
      await _tap(tester, find.byTooltip('Earlier'));
      expect(find.text('2026-12-12'), findsOneWidget);
      expect(find.text('Unknown exit  100 B'), findsOneWidget);
      await _tap(tester, find.byTooltip('Later'));
      expect(find.text('2026-12-13'), findsOneWidget);
      await _tap(tester, find.text('Week'));
      expect(find.text('500 B'), findsOneWidget);
      expect(find.byKey(const ValueKey('usage-bar-7')), findsNothing);
      await _tap(tester, find.text('Month'));
      expect(find.text('700 B'), findsOneWidget);
      expect(find.byKey(const ValueKey('usage-bar-30')), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('usage-bar-11')));
      expect(find.text('2026-12-12'), findsOneWidget);
      expect(find.text('Unknown exit  100 B'), findsOneWidget);
      await _tap(tester, find.text('Day'));
      expect(find.text('400 B'), findsOneWidget);
    },
  );

  testWidgets(
    'hourly bars have proportional heights; tap and scrub apply to all lists',
    (tester) async {
      await _pump(tester);
      Finder bar(int hour) => find.byKey(ValueKey('usage-bar-$hour'));
      double height(int hour) => tester
          .getSize(
            find
                .descendant(of: bar(hour), matching: find.byType(DecoratedBox))
                .last,
          )
          .height;
      expect(height(10), greaterThan(0));
      expect(height(14), closeTo(height(10) * 3, .1));
      expect(height(8), 0);
      await _tap(tester, bar(10));
      expect(find.text('10:00 – 11:00'), findsOneWidget);
      expect(find.text('audio.test'), findsNothing);
      expect(find.text('100%'), findsOneWidget);
      await _tap(tester, bar(9));
      expect(
        find.text('No matching recent requests in this period'),
        findsOneWidget,
      );
      expect(find.text('Exits'), findsNothing);
      await tester.dragFrom(
        tester.getCenter(bar(9)),
        tester.getCenter(bar(14)) - tester.getCenter(bar(9)),
      );
      await tester.pumpAndSettle();
      expect(find.text('14:00 – 15:00'), findsOneWidget);
      expect(find.text('audio.test'), findsOneWidget);
      await _tap(tester, find.byTooltip('Clear time filter'));
      expect(find.text('400 B'), findsOneWidget);
    },
  );

  testWidgets(
    'ranking drill-down intersects filters and reset clears stale names',
    (tester) async {
      final changes = ValueNotifier(_sample);
      addTearDown(changes.dispose);
      await _pump(tester, changes: changes);
      await _tap(tester, find.text('Music'));
      expect(find.text('Browser'), findsNothing);
      expect(find.text('audio.test'), findsOneWidget);
      await _tap(tester, find.text('audio.test'));
      expect(find.text('West'), findsOneWidget);
      expect(find.text('example.org'), findsNothing);
      await _tap(tester, find.text('Music'));
      expect(find.text('Music'), findsOneWidget);
      await _tap(tester, find.text('audio.test'));
      expect(find.text('400 B'), findsOneWidget);
      await _tap(tester, find.text('Music'));
      changes.value = UsageSnapshot([]);
      await tester.pumpAndSettle();
      expect(find.text('Music'), findsNothing);
      expect(
        find.text('No matching recent requests in this period'),
        findsOneWidget,
      );
      changes.value = _sample;
      await tester.pumpAndSettle();
      expect(find.text('400 B'), findsOneWidget);
    },
  );

  testWidgets(
    'search all rankings lazily, then drill into a row beyond the first five',
    (tester) async {
      final rows = UsageSnapshot([
        for (var i = 0; i < 2000; i++) _request('r$i', app: 'App-$i', down: i),
      ]);
      await _pump(tester, snapshot: rows);
      expect(find.text('App-10'), findsNothing);
      await _tap(tester, find.text('View all (2000)'));
      expect(find.byType(EditableText), findsOneWidget);
      expect(find.text('App-10'), findsNothing);
      await tester.enterText(find.byType(EditableText), 'none');
      await tester.pumpAndSettle();
      expect(find.text('No matching records'), findsOneWidget);
      await tester.enterText(find.byType(EditableText), '  aPP-1234 ');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('App-1234'));
      expect(find.text('↓ 1234 B'), findsOneWidget);
      expect(find.text('App-1234'), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
      await _tap(tester, find.text('App-1234'));
      expect(find.text('View all (2000)'), findsOneWidget);
    },
  );

  testWidgets('a local day rollover resets the selected hour', (tester) async {
    final clock = ValueNotifier(DateTime(2026, 12, 13, 23, 59));
    addTearDown(clock.dispose);
    await _pump(tester, clock: clock);
    await _tap(tester, find.byKey(const ValueKey('usage-bar-10')));
    expect(find.text('10:00 – 11:00'), findsOneWidget);
    clock.value = DateTime(2026, 12, 14);
    await tester.pumpAndSettle();
    expect(find.text('10:00 – 11:00'), findsNothing);
    expect(find.text('2026-12-14'), findsOneWidget);
    await _tap(tester, find.byTooltip('Earlier'));
    expect(find.text('400 B'), findsOneWidget);
    await _tap(tester, find.text('Return to current'));
    expect(find.text('2026-12-14'), findsOneWidget);
  });

  testWidgets('zero-byte rows are not presented as a measured ranking', (
    tester,
  ) async {
    final pending = UsageSnapshot([
      UsageObservation(
        id: 'p',
        start: DateTime(2026, 12, 13),
        up: 0,
        down: 0,
        process: 'Pending',
        uid: 0,
        host: 'new.test',
        destinationIP: '',
        chains: [],
      ),
    ]);
    await _pump(tester, snapshot: pending, locale: const Locale('zh', 'CN'));
    expect(find.text('1 条请求，尚无可统计字节'), findsOneWidget);
    expect(find.text('Pending'), findsNothing);
    expect(find.text('0%'), findsNothing);
  });

  for (final width in [320.0, 420.0, 920.0, 1400.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('long labels, $width logical pixels at scale $scale', (
        tester,
      ) async {
        final zh = width == 320 || width == 920;
        final locale = zh ? const Locale('zh', 'CN') : const Locale('en');
        final rows = UsageSnapshot([
          _request(
            'a',
            host: '${'x' * 90}.test',
            app: '大' * 48,
            down: 12345678901234,
            chain: ['VERY-LONG-' * 16],
          ),
          _request('b', app: 'Browser', down: 999999999, chain: []),
          _request('c', app: 'Music'),
        ]);
        await _pump(
          tester,
          snapshot: rows,
          size: Size(width, 2400),
          locale: locale,
          scale: scale,
        );
        await _tap(tester, find.text(zh ? '月' : 'Month'));
        expect(find.text(zh ? '出口节点' : 'Exits'), findsOneWidget);
        await _tap(tester, find.text('大' * 48));
        expect(find.text('大' * 48), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('detail share follows the selected scope, not the DIRECT ring', (
    tester,
  ) async {
    await _pump(tester);
    await _tap(tester, find.text('Music'));
    expect(find.text('75% of recorded bytes'), findsOneWidget);
    expect(find.text('Observed in period: 400 B'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget); // No DIRECT bytes in Music.
    await _tap(tester, find.byKey(const ValueKey('usage-bar-14')));
    expect(find.text('100% of recorded bytes'), findsOneWidget);
    expect(find.text('Observed in period: 300 B'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('usage-bar-10')));
    expect(find.textContaining('of recorded bytes'), findsNothing);
    expect(find.text('Observed in period: 100 B'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('usage-bar-9')));
    expect(find.textContaining('Observed in period:'), findsNothing);
    await _tap(tester, find.text('Week'));
    expect(find.text('60% of recorded bytes'), findsOneWidget);
    await _tap(tester, find.text('Month'));
    expect(find.text('43% of recorded bytes'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('usage-bar-12')));
    expect(find.text('75% of recorded bytes'), findsOneWidget);
    await _tap(tester, find.text('Music'));
    expect(find.textContaining('of recorded bytes'), findsNothing);
    expect(find.text('400 B'), findsOneWidget);
  });

  testWidgets('three intersecting filters share one live denominator', (
    tester,
  ) async {
    final rows = [
      _request('a', host: 'one.test', down: 125),
      _request('b', host: 'one.test', down: 25, chain: ['West']),
      _request('c', host: 'two.test'),
      _request('d', app: 'Music', host: 'three.test', down: 275),
    ];
    final changes = ValueNotifier(UsageSnapshot(rows));
    addTearDown(changes.dispose);
    await _pump(tester, changes: changes, locale: const Locale('zh', 'CN'));
    await _tap(tester, find.text('Browser'));
    expect(find.text('筛选占比 50%'), findsOneWidget);
    await _tap(tester, find.text('one.test'));
    expect(find.text('筛选占比 33%'), findsOneWidget);
    await _tap(tester, find.text('West'));
    expect(find.text('筛选占比 8%'), findsOneWidget);
    expect(find.text('本时段已记录 600 B'), findsOneWidget);
    changes.value = UsageSnapshot([
      ...rows,
      _request('d', app: 'Music', host: 'three.test', down: 675),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('筛选占比 5%'), findsOneWidget);
    expect(find.text('本时段已记录 1000 B'), findsOneWidget);
    changes.value = UsageSnapshot([]);
    await tester.pumpAndSettle();
    expect(find.textContaining('筛选占比'), findsNothing);
    expect(find.textContaining('本时段已记录'), findsNothing);
    expect(find.text('one.test'), findsNothing);
    expect(find.text('B'), findsNothing);
  });

  testWidgets('View all search does not change the period denominator', (
    tester,
  ) async {
    final rows = UsageSnapshot([
      for (var i = 0; i < 6; i++) _request('r$i', host: 'set-$i.test'),
      _request('d', app: 'Music', host: 'other.test', down: 375),
    ]);
    await _pump(tester, snapshot: rows);
    await _tap(tester, find.text('Browser'));
    await _tap(tester, find.text('View all (6)'));
    for (final search in ['not-found', 'set-5']) {
      await tester.enterText(find.byType(EditableText), search);
      await tester.pumpAndSettle();
      expect(find.text('Observed in period: 1000 B'), findsOneWidget);
      expect(find.text('60% of recorded bytes'), findsOneWidget);
    }
    await _tap(tester, find.text('set-5.test'));
    expect(find.text('10% of recorded bytes'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
  });

  testWidgets('a refresh cannot redirect an in-flight tap to another app', (
    tester,
  ) async {
    final changes = ValueNotifier(_sample);
    addTearDown(changes.dispose);
    await _pump(tester, changes: changes);
    final held = await tester.startGesture(
      tester.getCenter(find.text('Music')),
    );
    await tester.pump(const Duration(milliseconds: 70));
    changes.value = UsageSnapshot([
      _request('a', down: 675),
      _request('b', app: 'Music', host: 'audio.test', down: 275),
    ]);
    await tester.pump();
    await held.up();
    await tester.pumpAndSettle();
    expect(find.text('Music'), findsOneWidget);
    expect(find.text('Browser'), findsOneWidget);
    await _tap(tester, find.text('Music'));
    expect(find.text('Browser'), findsNothing);
    expect(find.text('30% of recorded bytes'), findsOneWidget);
  });
}
