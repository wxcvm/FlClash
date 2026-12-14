import 'package:fl_clash/features/usage/usage_session.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/widgets/usage_overview.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

Finder day(String label) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.label == label,
);

void main() {
  late DateTime now;
  late UsageSession session;
  late int opened;

  setUp(() {
    now = DateTime(2026, 12, 14, 11);
    session = UsageSession(onlyProxy: true, now: () => now);
    opened = 0;
    addTearDown(session.dispose);
  });

  Future<void> mount(WidgetTester tester, {required bool mobile}) async {
    final size = Size(mobile ? 320 : 1100, 780);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      HostApp(
        locale: mobile ? const Locale('zh', 'CN') : const Locale('en'),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(mobile ? 2 : 1)),
          child: ViewScope(size: size, isMobile: mobile, child: child!),
        ),
        home: DashboardDensityScope(
          density: mobile ? DashboardDensity.mobile : DashboardDensity.standard,
          scale: mobile ? 2 : 1,
          child: Align(
            alignment: Alignment.topCenter,
            child: UsageOverviewCard(session: session, onOpen: () => opened++),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void read(int up, int down) {
    final ticket = session.beginRead(available: true, onlyProxy: true)!;
    session.finishRead(ticket, up: up, down: down);
  }

  const status = ValueKey('usage-overview-status');
  const today = ValueKey('usage-overview-today');

  for (final mobile in [false, true]) {
    testWidgets('opening an off overview does not opt in (mobile=$mobile)', (
      tester,
    ) async {
      await mount(tester, mobile: mobile);
      expect(find.byKey(today), findsNothing);
      await tester.tap(find.byKey(status));
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(session.enabled, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('unknown and observed zero stay distinct (mobile=$mobile)', (
      tester,
    ) async {
      session.setEnabled(true);
      read(4096, 1024);
      now = now.add(const Duration(seconds: 1));
      read(4096, 1024);
      await mount(tester, mobile: mobile);
      final missing = mobile ? '未观测' : 'Not observed';
      expect(day('2026-12-14: 0 B'), findsOneWidget);
      expect(day('2026-12-13: $missing'), findsOneWidget);
      session.setScope(false);
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(status)).data,
        contains(mobile ? '已暂停' : 'Paused'),
      );
      session.setEnabled(false);
      await tester.pump();
      expect(find.byKey(today), findsNothing);
      expect(day('2026-12-14: 0 B'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
