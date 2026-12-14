import 'package:fl_clash/features/usage/request_usage.dart';
import 'package:fl_clash/features/usage/usage_session.dart';
import 'package:fl_clash/views/usage/recent_usage.dart';
import 'package:fl_clash/views/usage/usage.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'the real statistics entry reads only on open and manual refresh',
    (tester) async {
      final day = DateTime(2026, 12, 14, 10);
      final session = UsageSession(onlyProxy: true, now: () => day);
      addTearDown(session.dispose);
      var process = 'Browser';
      var readings = 0;
      final size = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        HostApp(
          locale: const Locale('en'),
          builder: (context, child) =>
              ViewScope(size: size, isMobile: true, child: child!),
          home: UsageView(
            session: session,
            recentBuilder: (_) => RecentUsageView(
              read: () {
                readings++;
                return (
                  snapshot: UsageSnapshot([
                    UsageObservation(
                      id: 'fixture',
                      start: day,
                      up: 100,
                      down: 50,
                      process: process,
                      uid: 0,
                      host: 'example.test',
                      destinationIP: '',
                      chains: const ['Example exit'],
                    ),
                  ]),
                  capacity: 2000,
                  today: day,
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(readings, 0);

      final entry = find.byKey(const ValueKey('recent-usage-entry'));
      await Scrollable.ensureVisible(tester.element(entry), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byType(RecentUsageView), findsOneWidget);
      expect(readings, 1);
      expect(session.enabled, isFalse);
      process = 'Music';
      await tester.pump(const Duration(seconds: 6));
      expect(readings, 1);
      await tester.tap(find.byKey(const ValueKey('recent-usage-refresh')));
      await tester.pumpAndSettle();
      expect(readings, 2);
      expect(find.text('Recent request rankings'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
