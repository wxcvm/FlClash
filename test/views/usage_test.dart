import 'package:fl_clash/features/usage/usage_session.dart';
import 'package:fl_clash/views/usage/usage.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  late DateTime now;
  late UsageSession session;

  setUp(() {
    now = DateTime(2026, 12, 14, 12);
    session = UsageSession(onlyProxy: false, now: () => now);
    addTearDown(session.dispose);
  });

  void read(int up, int down) {
    now = now.add(const Duration(seconds: 1));
    session.finishRead(
      session.beginRead(available: true, onlyProxy: false)!,
      up: up,
      down: down,
    );
  }

  Future<void> mount(
    WidgetTester tester, {
    bool entry = false,
    double width = 390,
    double scale = 1,
    bool zh = true,
    bool dark = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final page = UsageView(session: session);
    await tester.pumpWidget(
      HostApp(
        locale: zh ? const Locale('zh', 'CN') : const Locale('en'),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: width < 700,
            child: child!,
          ),
        ),
        home: entry ? Center(child: UsageEntry(builder: (_) => page)) : page,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder item) async {
    await Scrollable.ensureVisible(tester.element(item), alignment: 0.50);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();
  }

  Finder key(String name) => find.byKey(ValueKey('usage-$name'));

  for (final width in [390.0, 1280.0]) {
    testWidgets('tools entry opens the actual usage page at $width', (
      tester,
    ) async {
      await mount(tester, entry: true, width: width);
      await tap(tester, key('entry'));
      expect(find.byType(UsageView), findsOneWidget);
      expect(find.text('统计未开启'), findsOneWidget);
      expect(key('total'), findsNothing);
      await tap(tester, key('toggle'));
      expect(session.enabled, isTrue);
      read(100000, 200000);
      await tester.pump();
      expect(key('total'), findsNothing);
      read(101024, 202048);
      await tester.pump();
      expect(find.text('3.00 KiB'), findsOneWidget);
      expect(find.text('有效覆盖  00:00:01'), findsOneWidget);
      await tap(tester, key('toggle'));
      expect(key('total'), findsNothing);
      expect(session.enabled, isFalse);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'day, week, month, selected and missing bars show measured totals only',
    (tester) async {
      session.setEnabled(true);
      now = DateTime(2026, 12, 13, 9);
      read(12, 34);
      read(15, 41);
      now = DateTime(2026, 12, 14, 9);
      read(100, 200);
      read(108, 204);
      await mount(tester);
      expect(find.text('12 B'), findsOneWidget);
      await tap(tester, key('prev'));
      expect(find.text('10 B'), findsOneWidget);
      await tap(tester, key('next'));
      await tap(tester, find.text('周'));
      expect(find.text('12 B'), findsOneWidget);
      expect(key('bar-7'), findsNothing);
      await tap(tester, find.text('月'));
      expect(find.text('22 B'), findsOneWidget);
      expect(key('bar-30'), findsOneWidget);
      await tap(tester, key('bar-12'));
      expect(find.text('10 B'), findsOneWidget);
      await tap(tester, key('bar-0'));
      expect(key('total'), findsNothing);
      expect(find.text('暂无有效区间'), findsOneWidget);
      await tap(tester, find.text('查看整期'));
      expect(find.text('22 B'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('scope changes and pauses do not masquerade as zero', (
    tester,
  ) async {
    session.setEnabled(true);
    await mount(tester);
    expect(find.textContaining('等待前台'), findsOneWidget);
    expect(key('total'), findsNothing);
    read(120, 90);
    read(120, 90);
    await tester.pump();
    expect(find.text('0 B'), findsOneWidget);
    session.setScope(true);
    await tester.pump();
    expect(find.textContaining('统计范围已改变'), findsOneWidget);
    expect(find.text('0 B'), findsOneWidget);
    session.setEnabled(false);
    await tester.pump();
    expect(key('total'), findsNothing);
    expect(find.text('Mihomo · 仅代理'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final width in [320.0, 1280.0]) {
    for (final zh in [true, false]) {
      for (final dark in [true, false]) {
        testWidgets('large text $width / zh=$zh / dark=$dark', (tester) async {
          session.setEnabled(true);
          read(12, 34);
          read(1123456789212, 2534567890123);
          await mount(tester, width: width, scale: 2, zh: zh, dark: dark);
          await tap(tester, find.text(zh ? '周' : 'Week'));
          expect(key('bar-6'), findsOneWidget);
          expect(key('bar-7'), findsNothing);
          await tap(tester, find.text(zh ? '月' : 'Month'));
          expect(key('bar-30'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        });
      }
    }
  }
}
