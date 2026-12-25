import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/preferences.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/usage_history.dart';
import 'package:fl_clash/models/usage_period.dart';
import 'package:fl_clash/providers/usage_history.dart';
import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/core/usage_recording_port.dart';
import 'package:fl_clash/providers/usage_recorder.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/usage.dart';
import 'package:fl_clash/providers/usage_availability.dart';
import 'package:fl_clash/views/usage/usage.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/usage/usage_detail.dart';
import 'package:fl_clash/views/usage/usage_summary.dart';
import 'package:fl_clash/ui/list_item.dart';
import 'package:prism_ui/prism_ui.dart'
    show DecorationListItem, Switch, TonalButton;
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';
import '../helpers/preferences.dart';
import '../helpers/app_paths.dart';

UsageSample _sample(DateTime slot, String app, {bool direct = false}) =>
    UsageSample(
      slot: slot.toUtc(),
      app: app,
      domain: '$app.example',
      host: 'a.$app.example',
      node: 'HK',
      direct: direct,
      up: 1024,
      down: 1024,
    );

Future<void> _settle(WidgetTester tester) async {
  for (var turn = 0; turn < 6; turn++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }
}

// Drift answers on real async time while the view advances on the test
// clock, so each turn yields to both.
Future<void> _until(WidgetTester tester, bool Function() holds) async {
  for (var turn = 0; !holds(); turn++) {
    if (turn == 100) {
      fail('the expected state never came');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

bool _shows(Finder finder) => finder.evaluate().isNotEmpty;

class _CountingUsageAction extends Fake implements UsageRecorderPort {
  @override
  bool active = false;
  @override
  bool failed = false;
  int starts = 0;
  int stops = 0;
  @override
  Future<void> start() async {
    starts++;
    active = true;
  }

  @override
  Future<void> stop() async {
    stops++;
    active = false;
  }

  var collects = 0;

  @override
  Future<void> collect() async => collects++;
}

void main() {
  late Directory home;
  setUpAll(() async {
    home = Directory.systemTemp.createTempSync('flclash-usage-view-');
    await useAppPaths(home);
    db.database = db.Database(NativeDatabase.memory());
  });
  tearDownAll(() async {
    await db.database.close();
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  setUp(() {
    usageDatabase = UsageDatabase(NativeDatabase.memory());
  });

  for (final scenario in [
    (
      width: 400.0,
      availability: UsageAvailability.unknown,
      selected: StartupCore.mihomo,
      active: null,
      recording: false,
      loading: true,
    ),
    (
      width: 1200.0,
      availability: UsageAvailability.unsupported,
      selected: StartupCore.mihomo,
      active: 'Mihomo',
      recording: false,
      loading: false,
    ),
    (
      width: 400.0,
      availability: UsageAvailability.available,
      selected: StartupCore.mihomo,
      active: 'Mihomo',
      recording: false,
      loading: false,
    ),
    (
      width: 400.0,
      availability: UsageAvailability.available,
      selected: StartupCore.singBox,
      active: 'sing-box',
      recording: true,
      loading: false,
    ),
    (
      width: 1200.0,
      availability: UsageAvailability.available,
      selected: StartupCore.concord,
      active: 'Concord',
      recording: true,
      loading: false,
    ),
  ]) {
    testWidgets('live Mihomo display is an independent preference: $scenario', (
      tester,
    ) async {
      tester.view.physicalSize = Size(scenario.width, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await mockPreferences();
      final throughTools = scenario.availability != UsageAvailability.available;
      final usage = _CountingUsageAction()..active = scenario.recording;
      final today = DateTime.now();
      if (scenario.recording) {
        await tester.runAsync(
          () => usageDatabase.ingest(1, [
            _sample(today, 'browser'),
            _sample(today, 'local', direct: true),
          ]),
        );
      }
      Future<(int, int, int)> totals() async {
        final day = usageDay(today);
        final sums = await usageDatabase.historyDays(day, day);
        final sample = sums[day] ?? const UsageHistoryTotals();
        return (sample.proxy, sample.direct, sample.unclassified);
      }

      final before = await tester.runAsync(totals);
      var clears = 0;
      final container = ProviderContainer(
        overrides: [
          packageIconSourceProvider.overrideWithValue(null),
          safeModeProvider.overrideWithValue(true),
          profilesProvider.overrideWith(TestProfiles.new),
          viewSizeProvider.overrideWithBuild(
            (_, _) => Size(scenario.width, 1600),
          ),
          usageRuntimeProvider.overrideWithValue((
            selected: scenario.selected,
            active: scenario.active,
            availability: scenario.availability,
          )),
          usageRecorderProvider.overrideWithValue(
            scenario.availability == UsageAvailability.available ? usage : null,
          ),
          usageClearHistoryProvider.overrideWithValue(() async => clears++),
          if (scenario.loading)
            usageHistoryRecordedProvider.overrideWith(
              (_) => Stream<bool>.multi((_) {}),
            ),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      container.read(viewSizeProvider.notifier).value = Size(
        scenario.width,
        1600,
      );
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(onlyStatisticsProxy: false));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(
            child: throughTools ? const ToolsView() : const UsageView(),
          ),
        ),
      );
      await tester.pump();
      if (throughTools) {
        final entry = find.text('Traffic usage');
        await tester.scrollUntilVisible(
          entry,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(find.byType(UsageView), findsOneWidget);
        if (scenario.width == 400) {
          await _until(
            tester,
            () => tester.getRect(find.byType(UsageView)).left.abs() < 1,
          );
        }
      }
      if (!scenario.loading) {
        await _until(
          tester,
          () => _shows(
            find.text(
              scenario.recording
                  ? 'Week'
                  : scenario.availability == UsageAvailability.available
                  ? 'Turn on'
                  : 'Not recording',
            ),
          ),
        );
      }
      final collects = usage.collects;
      final originalPeriod = container.read(appSettingProvider).usagePeriod;
      final settings = find.byTooltip('Mihomo · Live status');
      expect(settings, findsOneWidget);
      await tester.tap(settings);
      await tester.pump();
      final description = find.text(
        'Mihomo dashboard and Android notification only. History is unchanged.',
        findRichText: true,
      );
      expect(description, findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(description).didExceedMaxLines,
        isFalse,
      );
      final target = find.descendant(
        of: find.widgetWithText(DecorationListItem, 'Only count proxy traffic'),
        matching: find.byType(Switch),
      );
      expect(target, findsOneWidget);
      Future<void> toggle() async {
        expect(
          tester.widget<Switch>(target).value,
          container.read(appSettingProvider).onlyStatisticsProxy,
        );
        await tester.tap(target);
        await tester.pump();
        await tester.pump();
      }

      await toggle();
      expect(container.read(appSettingProvider).onlyStatisticsProxy, isTrue);
      expect(usage.active, scenario.recording);
      expect(usage.starts, 0);
      expect(usage.stops, 0);
      expect(usage.collects, collects);
      expect(clears, 0);
      expect(container.read(appSettingProvider).usagePeriod, originalPeriod);
      expect(await tester.runAsync(totals), before);
      await toggle();
      expect(container.read(appSettingProvider).onlyStatisticsProxy, isFalse);
      expect(usage.collects, collects);
      expect(await tester.runAsync(totals), before);
      await tester.tap(settings);
      await tester.pump();
      expect(target, findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(usageDatabase.close);
      await tester.pump(const Duration(seconds: 1));
    });
  }
  testWidgets('takes once as it is shown and each time it is shown again, and '
      'leaves the minutes to the app', (tester) async {
    final usage = _CountingUsageAction()..active = true;
    final onTop = ValueNotifier(true);
    addTearDown(onTop.dispose);
    await tester.pumpWidget(
      TestApp(
        overrides: [
          packageIconSourceProvider.overrideWithValue(null),
          usageRuntimeProvider.overrideWithValue((
            selected: StartupCore.concord,
            active: 'Concord',
            availability: UsageAvailability.available,
          )),
          usageRecorderProvider.overrideWithValue(usage),
        ],
        child: ValueListenableBuilder(
          valueListenable: onTop,
          builder: (_, enabled, child) =>
              TickerMode(enabled: enabled, child: child!),
          child: const UsageView(),
        ),
      ),
    );
    await tester.pump();
    expect(usage.collects, 1);
    await tester.pump(const Duration(minutes: 5));
    expect(usage.collects, 1);

    onTop.value = false;
    await tester.pump();
    onTop.value = true;
    await tester.pump();
    await tester.pump();
    expect(usage.collects, 2);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(usage.collects, 3);
    await tester.pump(const Duration(minutes: 5));
    expect(usage.collects, 3);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(usageDatabase.close);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'new Android owners require fresh consent and reject stale clear',
    (tester) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final singBox = _CountingUsageAction();
      final mihomo = _CountingUsageAction();
      final runtime = ValueNotifier<UsageRuntime>((
        selected: StartupCore.singBox,
        active: 'sing-box',
        availability: UsageAvailability.available,
      ));
      final port = ValueNotifier<UsageRecorderPort?>(singBox);
      addTearDown(runtime.dispose);
      addTearDown(port.dispose);
      var clears = 0;
      await tester.runAsync(
        () => usageDatabase.ingest(1, [_sample(DateTime.now(), 'browser')]),
      );
      await tester.pumpWidget(
        TestApp(
          overrides: [
            packageIconSourceProvider.overrideWithValue(null),
            usageRuntimeProvider.overrideWith((ref) {
              runtime.addListener(ref.invalidateSelf);
              ref.onDispose(() => runtime.removeListener(ref.invalidateSelf));
              return runtime.value;
            }),
            usageRecorderProvider.overrideWith((ref) {
              port.addListener(ref.invalidateSelf);
              ref.onDispose(() => port.removeListener(ref.invalidateSelf));
              return port.value;
            }),
            usageClearHistoryProvider.overrideWithValue(() async {
              clears++;
              await usageDatabase.clearHistory();
            }),
          ],
          child: const UsageView(),
        ),
      );
      await _until(tester, () => _shows(find.text('Turn on')));
      expect(singBox.starts, 0);
      expect(singBox.collects, 0);
      expect(
        find.textContaining('Turn on to record usage by app'),
        findsNothing,
      );
      final staleEnable = tester
          .widget<TonalButton>(
            find.byWidgetPredicate(
              (widget) => widget is TonalButton && widget.label == 'Turn on',
            ),
          )
          .onPressed!;
      await tester.tap(find.text('Turn on'));
      await _until(tester, () => _shows(find.text('Turn off')));
      expect(singBox.starts, 1);
      expect(singBox.active, isTrue);
      final staleDisable = tester
          .widget<ListItem>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is ListItem &&
                  widget.title is Text &&
                  (widget.title as Text).data == 'Turn off',
            ),
          )
          .onTap!;
      await tester.tap(find.text('Turn off'));
      await _until(tester, () => _shows(find.text('Turn on')));
      expect(singBox.stops, 1);

      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      runtime.value = (
        selected: StartupCore.singBox,
        active: null,
        availability: UsageAvailability.unknown,
      );
      port.value = null;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await _settle(tester);
      expect(clears, 0);
      expect(find.text('Turn on'), findsNothing);
      expect(find.text('Turn off'), findsNothing);
      expect(find.text('browser'), findsOneWidget);
      expect(await tester.runAsync(usageDatabase.historyRecorded), isTrue);

      runtime.value = (
        selected: StartupCore.singBox,
        active: 'Mihomo',
        availability: UsageAvailability.available,
      );
      port.value = mihomo;
      await _until(tester, () => _shows(find.text('Turn on')));
      expect(mihomo.active, isFalse);
      expect(mihomo.starts, 0);
      expect(mihomo.collects, 0);
      staleEnable();
      staleDisable();
      await tester.pump();
      expect(mihomo.starts, 0);
      expect(mihomo.stops, 0);
      await tester.tap(find.text('Turn on'));
      await _until(tester, () => _shows(find.text('Turn off')));
      expect(mihomo.starts, 1);
      staleDisable();
      await tester.pump();
      expect(mihomo.active, isTrue);
      expect(mihomo.stops, 0);
      mihomo.failed = true;
      await tester.pump(const Duration(minutes: 1));
      await _until(tester, () => _shows(find.text('Unavailable')));
      expect(mihomo.collects, 0);
      expect(find.text('Turn off'), findsOneWidget);
      await tester.tap(find.text('Turn off'));
      await _until(tester, () => _shows(find.text('Turn on')));
      expect(mihomo.stops, 1);
      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await _until(tester, () => !_shows(find.byType(UsageSummary)));
      expect(clears, 1);
      expect(await tester.runAsync(usageDatabase.historyRecorded), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(usageDatabase.close);
      await tester.pump(const Duration(seconds: 1));
    },
  );
  testWidgets('a half percent proxied rounds up', (tester) async {
    final now = DateTime.now();
    final noon = DateTime(now.year, now.month, now.day, 12);
    await tester.runAsync(
      () => usageDatabase.ingest(1, [
        for (final (direct, up) in [(false, 29), (true, 171)])
          UsageSample(
            slot: noon.toUtc(),
            app: 'browser',
            domain: 'browser.example',
            host: '',
            node: direct ? 'DIRECT' : 'HK',
            direct: direct,
            up: up,
            down: 0,
          ),
      ]),
    );

    await tester.pumpWidget(
      TestApp(
        overrides: [packageIconSourceProvider.overrideWithValue(null)],
        child: const UsageView(),
      ),
    );
    await _until(tester, () => _shows(find.text('15%')));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(usageDatabase.close);
    await tester.pump(const Duration(seconds: 1));
  });

  for (final (size, delayed, visible, settled) in [
    (const Size(390, 844), false, 5, 10),
    (const Size(390, 844), true, 5, 10),
    (const Size(390, 420), false, 0, 5),
    (const Size(1100, 850), false, 15, 15),
  ]) {
    testWidgets(
      'usage starts with visible ranking sections at $size (delayed: $delayed)',
      (tester) async {
        addTearDown(usageDatabase.close);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final ready = Completer<void>();
        if (!delayed) ready.complete();
        await tester.pumpWidget(
          TestApp(
            overrides: [
              packageIconSourceProvider.overrideWithValue(null),
              usageRuntimeProvider.overrideWithValue((
                selected: StartupCore.concord,
                active: 'Concord',
                availability: UsageAvailability.available,
              )),
              usageRecorderProvider.overrideWithValue(
                _CountingUsageAction()..active = true,
              ),
              usageHistoryBarsProvider.overrideWith(
                (_, range) => Stream.value(
                  List.filled(
                    range.barCount,
                    const UsageHistoryTotals(proxyDown: 1024),
                  ),
                ),
              ),
              usageTopProvider.overrideWith((_, args) async* {
                await ready.future;
                yield (
                  rows: [
                    for (var i = 0; i < 5; i++)
                      (name: '${args.$1.name}$i', up: 100, down: 100),
                  ],
                  count: 5,
                );
              }),
              for (var i = 0; i < 5; i++)
                appLabelProvider(
                  'app$i',
                ).overrideWithValue(const AsyncData(null)),
            ],
            child: const UsageView(),
          ),
        );
        final summary = find.byType(UsageSummary);
        if (delayed) {
          await tester.pump(const Duration(milliseconds: 100));
          expect(summary, findsNothing);
          ready.complete();
        }
        for (var i = 0; i < 5 && !_shows(summary); i++) {
          await tester.pump();
        }
        expect(summary, findsOneWidget);
        final rows = find.byType(UsageRankRow, skipOffstage: false);
        final initial = rows.evaluate().toSet();
        expect(initial.length, visible);
        if (visible == 5) {
          expect(
            tester.widgetList<UsageRankRow>(rows).map((row) => row.dimension),
            everyElement(UsageDimension.app),
          );
        }
        final chart = tester.getRect(summary);
        var rebuilds = 0;
        final previous = debugOnRebuildDirtyWidget;
        debugOnRebuildDirtyWidget = (element, _) {
          if (initial.contains(element)) rebuilds++;
        };
        addTearDown(() => debugOnRebuildDirtyWidget = previous);
        await tester.pumpAndSettle();
        expect(rows.evaluate().toSet(), containsAll(initial));
        expect(rebuilds, 0);
        expect(tester.getRect(summary), chart);
        expect(rows, findsNWidgets(settled));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }

  testWidgets('shows the totals and rankings of the period', (tester) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final noon = DateTime(now.year, now.month, now.day, 12);
    await tester.runAsync(
      () => usageDatabase.ingest(1, [
        _sample(noon, 'browser'),
        _sample(noon, 'mail', direct: true),
      ]),
    );

    await tester.pumpWidget(
      TestApp(
        overrides: [packageIconSourceProvider.overrideWithValue(null)],
        child: const UsageView(),
      ),
    );
    await _settle(tester);

    expect(find.text('4 KB'), findsWidgets);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('browser'), findsOneWidget);
    expect(find.text('mail.example'), findsOneWidget);
    expect(find.text('Direct'), findsWidgets);

    await tester.tap(find.text('Week'));
    await _settle(tester);

    expect(find.text('This week'), findsOneWidget);
    expect(find.text('browser'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(usageDatabase.close);
    await tester.pump(const Duration(seconds: 1));
  });

  for (final classified in [true, false]) {
    testWidgets('unclassified history is visible without an invented share '
        '(classified: $classified)', (tester) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final now = DateTime.now();
      final noon = DateTime(now.year, now.month, now.day, 12);
      await tester.runAsync(() async {
        if (classified) {
          await usageDatabase.ingest(1, [_sample(noon, 'browser')]);
        }
        await usageDatabase.beginUnclassifiedEpoch(
          engine: 'sing-box',
          epoch: 'session',
        );
        await usageDatabase.ingestUnclassified(noon, (
          receipt: (engine: 'sing-box', epoch: 'session', sequence: 1),
          up: 3072,
          down: 1024,
        ));
      });
      final semantics = tester.ensureSemantics();

      await tester.pumpWidget(
        TestApp(
          overrides: [
            packageIconSourceProvider.overrideWithValue(null),
            usageClearHistoryProvider.overrideWithValue(
              usageDatabase.clearHistory,
            ),
            usageRuntimeProvider.overrideWithValue((
              selected: StartupCore.singBox,
              active: 'sing-box',
              availability: UsageAvailability.unsupported,
            )),
          ],
          child: const UsageView(),
        ),
      );
      await _until(tester, () => _shows(find.byType(UsageSummary)));
      final summary = tester.widget<UsageSummary>(find.byType(UsageSummary));
      final totals = historySumOf(summary.history!);
      expect(totals.total, classified ? 6144 : 4096);
      expect(totals.unclassified, 4096);
      expect(find.text('Unknown'), findsWidgets);
      expect(find.textContaining(RegExp(r'^\d+%$')), findsNothing);
      expect(find.text('browser'), classified ? findsOneWidget : findsNothing);
      expect(
        find.bySemanticsLabel(RegExp(r'12:00 – 13:00, .*KB')),
        findsOneWidget,
      );
      expect(find.text('Turn on'), findsNothing);
      await tester.tap(find.bySemanticsLabel(RegExp(r'12:00 – 13:00, .*KB')));
      await _until(tester, () {
        final view = tester.widget<UsageSummary>(find.byType(UsageSummary));
        return view.selected == 12;
      });
      expect(find.textContaining(RegExp(r'^\d+%$')), findsNothing);

      await tester.tap(find.text('Week'));
      await _until(tester, () {
        final view = tester.widget<UsageSummary>(find.byType(UsageSummary));
        return view.range.period == UsagePeriod.week;
      });
      final week = tester.widget<UsageSummary>(find.byType(UsageSummary));
      expect(historySumOf(week.history!).total, totals.total);
      final day = find.bySemanticsLabel(
        RegExp('^${DateFormat.MMMd('en').format(noon)} .*KB'),
      );
      expect(day, findsOneWidget);
      await tester.tap(day);
      await _until(tester, () {
        final view = tester.widget<UsageSummary>(find.byType(UsageSummary));
        return view.selected != null;
      });
      expect(find.textContaining(RegExp(r'^\d+%$')), findsNothing);

      if (classified) {
        await tester.ensureVisible(find.text('browser'));
        await tester.tap(find.text('browser'));
        await _until(tester, () => _shows(find.byType(UsageDetailSheet)));
        expect(find.textContaining('% of total'), findsNothing);
        Navigator.of(tester.element(find.byType(UsageDetailSheet))).pop();
        await _settle(tester);
      }
      await tester.ensureVisible(find.text('Clear all'));
      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await _until(tester, () => !_shows(find.byType(UsageSummary)));
      expect(await tester.runAsync(usageDatabase.historyRecorded), isFalse);
      semantics.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(usageDatabase.close);
      await tester.pump(const Duration(seconds: 1));
    });
  }
  testWidgets('names an app by its label where it has one', (tester) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final noon = DateTime(now.year, now.month, now.day, 12);
    await tester.runAsync(
      () => usageDatabase.ingest(1, [
        _sample(noon, 'com.example.mail'),
        _sample(noon, 'com.example.gone'),
        _sample(noon, ''),
      ]),
    );

    await tester.pumpWidget(
      TestApp(
        overrides: [
          packageIconSourceProvider.overrideWithValue(null),
          appLabelProvider(
            'com.example.mail',
          ).overrideWithValue(const AsyncData('Mail')),
          appLabelProvider(
            'com.example.gone',
          ).overrideWithValue(const AsyncData(null)),
        ],
        child: const UsageView(),
      ),
    );
    await _settle(tester);

    expect(find.text('Mail'), findsOneWidget);
    expect(find.text('com.example.mail'), findsNothing);
    expect(find.text('com.example.gone'), findsOneWidget);
    expect(find.text('Unknown'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(usageDatabase.close);
    await tester.pump(const Duration(seconds: 1));
  });

  for (final (row, shown, hidden) in [
    (
      'browser',
      ['browser.example', 'HK', 'App details', '33% of total'],
      ['mail', 'mail.example', '.example', 'a.browser.example'],
    ),
    (
      'browser.example',
      ['browser', 'HK', 'a.browser.example', 'Domain details'],
      ['mail', 'Unknown'],
    ),
    ('HK', ['browser', 'browser.example', 'Unknown', '.example'], ['mail']),
    ('Unknown', ['.example', 'HK'], ['browser', 'browser.example']),
  ]) {
    testWidgets('a tap on $row opens what passed through it', (tester) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final now = DateTime.now();
      final noon = DateTime(now.year, now.month, now.day, 12);
      await tester.runAsync(
        () => usageDatabase.ingest(1, [
          _sample(noon, 'browser'),
          _sample(noon, 'mail', direct: true),
          _sample(noon, ''),
        ]),
      );

      await tester.pumpWidget(
        TestApp(
          overrides: [packageIconSourceProvider.overrideWithValue(null)],
          child: const UsageView(),
        ),
      );
      await _until(tester, () => _shows(find.text(row)));
      expect(
        tester.widget<UsageFigures>(find.byType(UsageFigures)).ringSize,
        76,
      );
      await tester.tap(find.text(row));
      final sheet = find.byType(UsageDetailSheet);
      Finder inSheet(String text) =>
          find.descendant(of: sheet, matching: find.text(text));
      await _until(tester, () => _shows(inSheet(shown.first)));

      expect(sheet, findsOneWidget);
      expect(inSheet(row), findsWidgets);
      expect(inSheet('Today'), findsOneWidget);
      final figures = find.descendant(
        of: sheet,
        matching: find.byType(UsageFigures),
      );
      expect(tester.widget<UsageFigures>(figures).ringSize, 70);
      expect(inSheet('100%'), findsOneWidget);
      expect(inSheet('2 KB'), findsWidgets);
      for (final text in shown) {
        expect(inSheet(text), findsOneWidget, reason: text);
      }
      for (final text in hidden) {
        expect(inSheet(text), findsNothing, reason: text);
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(usageDatabase.close);
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('a day picked on the chart narrows the detail to it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final now = DateTime.now();
    final noon = DateTime(now.year, now.month, now.day, 12);
    final other = noon.add(Duration(days: noon.day == 1 ? 1 : -1));
    await tester.runAsync(
      () => usageDatabase.ingest(1, [
        _sample(noon, 'browser'),
        UsageSample(
          slot: other.toUtc(),
          app: 'browser',
          domain: 'old.example',
          host: '',
          node: 'HK',
          direct: false,
          up: 1024,
          down: 1024,
        ),
      ]),
    );

    await tester.pumpWidget(
      TestApp(
        overrides: [packageIconSourceProvider.overrideWithValue(null)],
        child: const UsageView(),
      ),
    );
    await _until(tester, () => _shows(find.text('Month')));
    await tester.tap(find.text('Month'));
    await _until(tester, () => _shows(find.text('old.example')));
    expect(find.text('browser.example'), findsOneWidget);

    await tester.tap(
      find.bySemanticsLabel(RegExp('^${DateFormat.MMMd('en').format(noon)} ')),
    );
    await _until(
      tester,
      () =>
          _shows(find.text('browser')) &&
          _shows(find.text('browser.example')) &&
          !_shows(find.text('old.example')),
    );
    await tester.tap(find.text('browser'));
    final sheet = find.byType(UsageDetailSheet);
    Finder inSheet(String text) =>
        find.descendant(of: sheet, matching: find.text(text));
    await _until(tester, () => _shows(inSheet('browser.example')));

    expect(inSheet('browser.example'), findsOneWidget);
    expect(inSheet('old.example'), findsNothing);
    expect(inSheet('2 KB'), findsWidgets);

    semantics.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(usageDatabase.close);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('an hour picked on the chart leaves the detail on its day', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final now = DateTime.now();
    final noon = DateTime(now.year, now.month, now.day, 12);
    await tester.runAsync(
      () => usageDatabase.ingest(1, [
        _sample(noon, 'browser'),
        UsageSample(
          slot: noon.subtract(const Duration(hours: 4)).toUtc(),
          app: 'browser',
          domain: 'early.example',
          host: '',
          node: 'HK',
          direct: false,
          up: 1024,
          down: 1024,
        ),
      ]),
    );

    await tester.pumpWidget(
      TestApp(
        overrides: [packageIconSourceProvider.overrideWithValue(null)],
        child: const UsageView(),
      ),
    );
    await _until(tester, () => _shows(find.text('early.example')));
    await tester.tap(
      find.bySemanticsLabel(
        RegExp('^${DateFormat.MMMd('en').format(noon)} 12:00'),
      ),
    );
    await _until(
      tester,
      () =>
          _shows(find.text('browser')) &&
          _shows(find.textContaining('Today, all day')),
    );
    await tester.tap(find.text('browser'));
    final sheet = find.byType(UsageDetailSheet);
    Finder inSheet(String text) =>
        find.descendant(of: sheet, matching: find.text(text));
    await _until(tester, () => _shows(inSheet('early.example')));

    expect(inSheet('Today, all day'), findsOneWidget);
    expect(inSheet('browser.example'), findsOneWidget);
    expect(inSheet('early.example'), findsOneWidget);

    semantics.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(usageDatabase.close);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'a write under an open detail keeps the widgets of the rows it left alone',
    (tester) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final now = DateTime.now();
      final noon = DateTime(now.year, now.month, now.day, 12);
      await tester.runAsync(
        () => usageDatabase.ingest(1, [
          for (var i = 0; i < 3; i++) _sample(noon, 'browser'),
          for (var i = 0; i < 2; i++) _sample(noon, 'mail'),
          _sample(noon, 'chat'),
        ]),
      );

      await tester.pumpWidget(
        TestApp(
          overrides: [packageIconSourceProvider.overrideWithValue(null)],
          child: const UsageView(),
        ),
      );
      await _until(tester, () => _shows(find.text('chat')));
      await tester.tap(find.text('browser'));
      final sheet = find.byType(UsageDetailSheet);
      Map<String, UsageRankRow> underneath() => {
        for (final element
            in find.byType(UsageRankRow, skipOffstage: false).evaluate())
          if (find
              .descendant(of: sheet, matching: find.byWidget(element.widget))
              .evaluate()
              .isEmpty)
            '${(element.widget as UsageRankRow).dimension.name} '
                    '${(element.widget as UsageRankRow).rank.name}':
                element.widget as UsageRankRow,
      };
      const expected = {
        'app browser',
        'app mail',
        'app chat',
        'domain browser.example',
        'domain mail.example',
        'domain chat.example',
        'node HK',
      };
      await _until(
        tester,
        () =>
            _shows(
              find.descendant(
                of: sheet,
                matching: find.text('browser.example'),
              ),
            ) &&
            underneath().keys.toSet().containsAll(expected),
      );

      expect(sheet, findsOneWidget);
      final before = underneath();
      expect(before.keys.toSet(), expected);

      await tester.runAsync(
        () => usageDatabase.ingest(2, [
          UsageSample(
            slot: noon.toUtc(),
            app: 'mail',
            domain: 'mail.example',
            host: '',
            node: 'JP',
            direct: false,
            up: 1,
            down: 0,
          ),
        ]),
      );
      bool grew(Map<String, UsageRankRow> rows, String key) =>
          rows[key]?.rank.up == before[key]!.rank.up + 1;
      await _until(tester, () {
        final rows = underneath();
        return rows.containsKey('node JP') &&
            grew(rows, 'app mail') &&
            grew(rows, 'domain mail.example');
      });

      final after = underneath();
      expect(after.keys, containsAll(before.keys));
      expect(after.keys.toSet().difference(before.keys.toSet()), {'node JP'});
      expect(
        {
          for (final key in before.keys)
            if (!identical(before[key], after[key])) key,
        },
        {'app mail', 'domain mail.example'},
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(usageDatabase.close);
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('a switch of period keeps the page drawn while it reads', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final noon = DateTime(now.year, now.month, now.day, 12);
    await tester.runAsync(
      () => usageDatabase.ingest(1, [_sample(noon, 'browser')]),
    );

    await tester.pumpWidget(
      TestApp(
        overrides: [packageIconSourceProvider.overrideWithValue(null)],
        child: const UsageView(),
      ),
    );
    await _until(tester, () => _shows(find.text('browser')));
    await tester.tap(find.text('Week'));
    await tester.pump();

    expect(find.text('browser'), findsOneWidget);
    expect(find.text('browser.example'), findsOneWidget);
    await _until(tester, () => _shows(find.text('This week')));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(usageDatabase.close);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a page reopened shows the period last picked at its newest', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [packageIconSourceProvider.overrideWithValue(null)],
    );
    addTearDown(container.dispose);
    container.listen(appSettingProvider, (_, _) {}, fireImmediately: true);
    await tester.runAsync(
      () => usageDatabase.ingest(1, [_sample(DateTime.now(), 'browser')]),
    );

    Future<void> open() async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(child: UsageView()),
        ),
      );
      await _settle(tester);
    }

    await open();
    await tester.tap(find.text('Month'));
    await _until(tester, () => _shows(find.text('This month')));
    await tester.tap(find.byTooltip('Previous'));
    await _settle(tester);
    expect(find.text('This month'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await open();

    expect(container.read(appSettingProvider).usagePeriod, UsagePeriod.month);
    expect(find.text('This month'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(usageDatabase.close);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the names folded together open nothing', (tester) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final noon = DateTime(now.year, now.month, now.day, 12);
    await tester.runAsync(
      () => usageDatabase.ingest(1, [
        UsageSample(
          slot: noon.toUtc(),
          app: 'browser',
          domain: '',
          host: '',
          node: 'HK',
          direct: false,
          up: 1024,
          down: 1024,
        ),
      ]),
    );

    await tester.pumpWidget(
      TestApp(
        overrides: [packageIconSourceProvider.overrideWithValue(null)],
        child: const UsageView(),
      ),
    );
    await _until(tester, () => _shows(find.text('Other')));
    await tester.tap(find.text('Other'));
    await _settle(tester);

    expect(find.byType(UsageDetailSheet), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(usageDatabase.close);
    await tester.pump(const Duration(seconds: 1));
  });

  test(
    'desktop usage respects controller state and native owner precedence',
    () {
      addTearDown(usageDatabase.close);
      for (final status in CoreStatus.values) {
        for (final running in [false, true]) {
          for (final suspended in [false, true]) {
            for (final switching in [false, true]) {
              for (final recovering in [false, true]) {
                for (final owner in [null, ...NativeCoreKind.values]) {
                  final actual = desktopUsageRuntime(
                    selected: StartupCore.concord,
                    externalCore: owner,
                    switching: switching,
                    recoveryPending: recovering,
                    mihomoRunning: running,
                    mihomoSuspended: suspended,
                    mihomoStatus: status,
                    recorderAvailable: true,
                  );
                  final expected = switching
                      ? UsageAvailability.changing
                      : recovering
                      ? UsageAvailability.unknown
                      : owner == NativeCoreKind.concord
                      ? UsageAvailability.available
                      : owner != null
                      ? UsageAvailability.unsupported
                      : !running || suspended
                      ? UsageAvailability.disconnected
                      : status == CoreStatus.connecting
                      ? UsageAvailability.changing
                      : status == CoreStatus.disconnected
                      ? UsageAvailability.unknown
                      : UsageAvailability.unsupported;
                  expect(actual.availability, expected);
                  expect(actual.selected, StartupCore.concord);
                  if (owner != null) {
                    expect(actual.active, switch (owner) {
                      NativeCoreKind.concord => 'Concord',
                      NativeCoreKind.singBox => 'sing-box',
                      NativeCoreKind.xray => 'Xray',
                      NativeCoreKind.hysteria2 => 'Hysteria2',
                    });
                  } else {
                    expect(
                      actual.active,
                      expected == UsageAvailability.unsupported
                          ? 'Mihomo'
                          : null,
                    );
                  }
                }
              }
            }
          }
        }
      }
    },
  );

  for (final scenario in [
    (status: CoreStatus.connecting, suspended: false, expected: 'Connecting…'),
    (
      status: CoreStatus.disconnected,
      suspended: false,
      expected: 'Unavailable',
    ),
    (status: CoreStatus.connected, suspended: true, expected: 'Disconnected'),
  ]) {
    testWidgets('desktop usage hides falsely active Mihomo: $scenario', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        TestApp(
          overrides: [
            usageRecorderProvider.overrideWithValue(null),
            packageIconSourceProvider.overrideWithValue(null),
            isStartProvider.overrideWithValue(true),
            suspendProvider.overrideWithValue(scenario.suspended),
            coreStatusProvider.overrideWithBuild((_, _) => scenario.status),
          ],
          child: const UsageView(),
        ),
      );
      await _until(tester, () => _shows(find.text('Not recording')));
      expect(find.textContaining(scenario.expected), findsWidgets);
      expect(find.textContaining('Core: Mihomo'), findsNothing);
      expect(find.text('Turn on'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(usageDatabase.close);
    });
  }

  for (final history in [false, true]) {
    final state = history ? 'keeps its history' : 'is empty';
    testWidgets('a page not recording $state and turns it on', (tester) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final now = DateTime.now();
      final noon = DateTime(now.year, now.month, now.day, 12);
      if (history) {
        await tester.runAsync(
          () => usageDatabase.ingest(1, [_sample(noon, 'browser')]),
        );
      }

      await tester.pumpWidget(
        TestApp(
          overrides: [
            usageRuntimeProvider.overrideWithValue((
              selected: StartupCore.concord,
              active: 'Concord',
              availability: UsageAvailability.available,
            )),
            usageRecorderProvider.overrideWithValue(_CountingUsageAction()),
            packageIconSourceProvider.overrideWithValue(null),
          ],
          child: const UsageView(),
        ),
      );
      await _until(
        tester,
        () => _shows(find.text('Traffic statistics are off')),
      );

      expect(find.text('Week'), history ? findsOneWidget : findsNothing);
      if (history) {
        await _until(tester, () => _shows(find.text('browser')));
      }

      await tester.tap(find.text('Turn on'));
      await _until(tester, () => _shows(find.text('Week')));
      await _settle(tester);

      expect(find.text('Traffic statistics are off'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(usageDatabase.close);
      await tester.pump(const Duration(seconds: 1));
    });
  }

  test('usage runtime never treats selected core as active', () {
    addTearDown(usageDatabase.close);
    final cases = [
      (
        active: null,
        changing: false,
        known: true,
        available: false,
        expected: UsageAvailability.disconnected,
      ),
      (
        active: 'Concord',
        changing: false,
        known: false,
        available: true,
        expected: UsageAvailability.unknown,
      ),
      (
        active: 'Concord',
        changing: true,
        known: false,
        available: true,
        expected: UsageAvailability.changing,
      ),
      (
        active: 'Mihomo',
        changing: false,
        known: true,
        available: false,
        expected: UsageAvailability.unsupported,
      ),
      (
        active: 'Concord',
        changing: false,
        known: true,
        available: false,
        expected: UsageAvailability.unknown,
      ),
      (
        active: 'Concord',
        changing: false,
        known: true,
        available: true,
        expected: UsageAvailability.available,
      ),
    ];
    for (final item in cases) {
      final actual = usageRuntime(
        selected: StartupCore.concord,
        active: item.active,
        changing: item.changing,
        known: item.known,
        recorderAvailable: item.available,
      );
      expect(actual.availability, item.expected);
      expect(actual.active, item.active);
    }
  });

  for (final history in [false, true]) {
    testWidgets('unsupported active core shows history only: $history', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      if (history) {
        await tester.runAsync(
          () => usageDatabase.ingest(1, [_sample(DateTime.now(), 'browser')]),
        );
      }
      await tester.pumpWidget(
        TestApp(
          overrides: [
            usageRuntimeProvider.overrideWithValue((
              selected: StartupCore.concord,
              active: 'Mihomo',
              availability: UsageAvailability.unsupported,
            )),
            usageRecorderProvider.overrideWithValue(null),
            packageIconSourceProvider.overrideWithValue(null),
          ],
          child: const UsageView(),
        ),
      );
      await _until(tester, () => _shows(find.text('Not recording')));
      expect(find.textContaining('Mihomo'), findsOneWidget);
      expect(
        find.text('Connect with Concord to use this feature'),
        findsNothing,
      );
      expect(find.text('Turn on'), findsNothing);
      expect(find.text('Week'), history ? findsOneWidget : findsNothing);
      if (history) {
        expect(find.text('browser'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final failing in [false, true]) {
    testWidgets('a tap on the chart left from the last period does nothing '
        'while the next one reads (rankings ${failing ? 'failing' : 'read'})', (
      tester,
    ) async {
      addTearDown(usageDatabase.close);
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final semantics = tester.ensureSemantics();
      final week = Completer<void>();
      await tester.pumpWidget(
        TestApp(
          overrides: [
            packageIconSourceProvider.overrideWithValue(null),
            usageRuntimeProvider.overrideWithValue((
              selected: StartupCore.concord,
              active: 'Concord',
              availability: UsageAvailability.available,
            )),
            usageRecorderProvider.overrideWithValue(
              _CountingUsageAction()..active = true,
            ),
            usageHistoryBarsProvider.overrideWith(
              (_, range) => Stream.value(
                List.filled(
                  range.barCount,
                  const UsageHistoryTotals(proxyDown: 1024),
                ),
              ),
            ),
            usageTopProvider.overrideWith((_, args) async* {
              if (args.$2 != args.$3) {
                await week.future;
                if (failing) {
                  throw StateError('unreadable');
                }
              }
              yield (rows: const <UsageRank>[], count: 0);
            }),
          ],
          child: const UsageView(),
        ),
      );
      await _until(tester, () => _shows(find.byType(UsageSummary)));
      UsageSummary summary() =>
          tester.widget<UsageSummary>(find.byType(UsageSummary));
      expect(summary().range.period, UsagePeriod.day);

      await tester.tap(find.text('Week'));
      await tester.pump();
      final hour = find.bySemanticsLabel(RegExp(r' 12:00 – 13:00, '));
      expect(hour, findsOneWidget);
      await tester.tap(hour);
      await tester.pump();
      expect(summary().range.period, UsagePeriod.day);
      expect(summary().selected, isNull);

      week.complete();
      await _until(tester, () => summary().range.period == UsagePeriod.week);
      expect(summary().selected, isNull);
      final day = find.bySemanticsLabel(
        RegExp(
          '^${DateFormat.MMMd('en').format(summary().range.dateOfBar(2))} ',
        ),
      );
      await tester.tap(day);
      await _until(tester, () => summary().selected == 2);

      semantics.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('a detail that cannot be read says so', (tester) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    final noon = DateTime(now.year, now.month, now.day, 12);
    await tester.runAsync(usageDatabase.close);
    usageDatabase = _UnreadableSums(NativeDatabase.memory());
    await tester.runAsync(
      () => usageDatabase.ingest(1, [_sample(noon, 'browser')]),
    );

    await tester.pumpWidget(
      TestApp(
        overrides: [packageIconSourceProvider.overrideWithValue(null)],
        child: const UsageView(),
      ),
    );
    await _until(tester, () => _shows(find.text('browser')));
    await tester.tap(find.text('browser'));
    final sheet = find.byType(UsageDetailSheet);
    await _until(
      tester,
      () => _shows(find.descendant(of: sheet, matching: find.text('Error'))),
    );

    expect(
      find.descendant(of: sheet, matching: find.text('Error')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('browser.example')),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(usageDatabase.close);
    await tester.pump(const Duration(seconds: 1));
  });
}

class _UnreadableSums extends UsageDatabase {
  _UnreadableSums(super.executor);

  @override
  Future<Map<int, UsageSum>> daysOf(UsageItem item, int from, int to) async =>
      throw StateError('unreadable');
}
