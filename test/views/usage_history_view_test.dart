import 'package:fl_clash/features/usage/usage_history.dart';
import 'package:fl_clash/features/usage/usage_session.dart';
import 'package:fl_clash/views/usage/usage.dart';
import 'package:fl_clash/views/usage/usage_history.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  for (final (width, scale, zh) in [(320.0, 2.0, true), (1280.0, 1.0, false)]) {
    testWidgets('history opt-in and confirmed clearing at $width/$scale', (
      tester,
    ) async {
      final today = DateTime(2026, 12, 14, 11);
      var now = today;
      String? disk;
      final history = UsageHistory(
        read: () async => disk,
        write: (s) async => disk = s,
        now: () => now,
      );
      addTearDown(history.dispose);
      await history.ready;
      final session = UsageSession(
        onlyProxy: true,
        now: () => now,
        history: history,
      );
      addTearDown(session.dispose);
      final size = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        HostApp(
          locale: zh ? const Locale('zh', 'CN') : const Locale('en'),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: ViewScope(size: size, isMobile: width < 700, child: child!),
          ),
          home: UsageView(session: session),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(String name) async {
        final item = find.byKey(ValueKey(name));
        await Scrollable.ensureVisible(tester.element(item), alignment: .45);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tap('usage-history-entry');
      expect(find.byType(UsageHistoryView), findsOneWidget);
      expect(disk, isNull);
      await tap('usage-history-toggle');
      expect(history.enabled, isTrue);
      expect(session.enabled, isFalse);

      now = now.add(const Duration(seconds: 1));
      history.collect(now, since: today, onlyProxy: true, up: 120, down: 60);
      await history.flush();
      await tester.pumpAndSettle();
      expect(
        find.text('2026-12-14 · ${zh ? '仅代理' : 'Proxy only'}'),
        findsOneWidget,
      );
      expect(find.text('${zh ? '上传' : 'Up'} 120 B'), findsOneWidget);
      await tap('usage-history-clear');
      expect(disk, contains('120'));
      await tap('usage-history-cancel');
      expect(disk, contains('120'));
      await tap('usage-history-clear');
      await tap('usage-history-confirm');
      expect(disk, isNot(contains('120')));
      expect(history.enabled, isTrue);
      expect(
        find.text(zh ? '没有已记录的用量。' : 'No recorded totals yet.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
