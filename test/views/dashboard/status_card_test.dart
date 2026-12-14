import 'dart:async';

import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/status_options.dart';
import 'package:fl_clash/views/dashboard/status_settings.dart';
import 'package:fl_clash/views/dashboard/widgets/current_outbound_toggle.dart';
import 'package:fl_clash/views/dashboard/widgets/status_card.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

void main() {
  const runtime = StatusCardOptions(
    style: StatusCardStyle.bloom,
    exitAddress: false,
  );
  const enabled = StatusCardOptions(style: StatusCardStyle.bloom);

  test('choice: missing preserves classic; unknown is not an opt-in', () {
    expect(StatusCardOptions.decode(null).encoded, 'classic:exit');
    for (final style in StatusCardStyle.values) {
      for (final flag in [false, true]) {
        final option = StatusCardOptions(style: style, exitAddress: flag);
        expect(
          StatusCardOptions.decode(option.encoded).encoded,
          option.encoded,
        );
      }
    }
    expect(
      () => StatusCardOptions.decode('future:exit'),
      throwsFormatException,
    );
  });

  test(
    'choice: pending read and pending write do not resume checking',
    () async {
      final read = Completer<String?>();
      final write = Completer<bool>();
      final writes = <String>[];
      final controller = StatusCardController(
        read: () => read.future,
        write: (value) {
          writes.add(value);
          return write.future;
        },
      );
      addTearDown(controller.dispose);
      final loading = controller.load();
      await controller.select(enabled);
      expect(controller.busy, isTrue);
      expect(controller.value.exitAddress, isFalse);
      expect(writes, isEmpty);
      read.complete(runtime.encoded);
      await loading;
      final saving = controller.select(enabled);
      await controller.select(const StatusCardOptions());
      expect(writes, ['bloom:exit']);
      expect(controller.value.encoded, runtime.encoded);
      write.complete(true);
      await saving;
      expect(controller.value.encoded, enabled.encoded);
      expect(controller.busy, isFalse);
    },
  );

  test('choice: failed load can be repaired by an explicit choice', () async {
    var failures = 2;
    final controller = StatusCardController(
      read: () async => 'damaged',
      write: (_) async {
        if (failures-- == 2) throw StateError('store unavailable');
        return failures < 0;
      },
    );
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.loadFailed, isTrue);
    for (var i = 0; i < 2; i++) {
      await controller.select(enabled);
      expect(controller.writeFailed, isTrue);
      expect(controller.value.exitAddress, isFalse);
    }
    await controller.select(enabled);
    expect(controller.loadFailed || controller.writeFailed, isFalse);
    expect(controller.value.encoded, enabled.encoded);
  });

  test('choice: a late store read never publishes after disposal', () async {
    final read = Completer<String?>();
    final controller = StatusCardController(
      read: () => read.future,
      write: (_) async => true,
    );
    final loading = controller.load();
    controller.dispose();
    read.complete('bloom:exit');
    await loading;
    expect(controller.value.exitAddress, isFalse);
  });

  testWidgets('choice: both previews are inert except for selecting a style', (
    tester,
  ) async {
    final writes = <String>[];
    final controller = StatusCardController(
      read: () async => null,
      write: (value) async {
        writes.add(value);
        return true;
      },
    );
    addTearDown(controller.dispose);
    await controller.load();
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('zh', 'CN'),
        wrapInProviderScope: true,
        child: StatusSettingsSheet(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('*****'), findsNWidgets(2));
    final bloom = find.byKey(const ValueKey(StatusCardStyle.bloom));
    await tester.ensureVisible(bloom);
    await tester.pumpAndSettle();
    await tester.tap(bloom);
    await tester.pumpAndSettle();
    expect(writes, ['bloom:exit']);
    expect(tester.takeException(), isNull);
  });

  for (final style in StatusCardStyle.values) {
    testWidgets(
      'surface: ${style.name} at 200% scale keeps a readable status and disabled control',
      (tester) async {
        await tester.pumpWidget(
          TestApp(
            locale: const Locale('en'),
            child: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: DashboardDensityScope(
                density: DashboardDensity.mobile,
                scale: 2,
                child: Center(
                  child: SizedBox(
                    width: 288,
                    child: StatusCardSurface(
                      style: style,
                      running: false,
                      suspended: false,
                      rootAccess: false,
                      onPressed: null,
                      child: const StatusCardHeader(
                        running: false,
                        suspended: false,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final status = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text('Not running'),
            matching: find.byType(RichText),
          ),
        );
        expect(
          status.getMaxIntrinsicHeight(status.size.width),
          lessThanOrEqualTo(status.size.height + 0.5),
        );
        if (style == StatusCardStyle.classic) {
          expect(
            tester
                .widget<OutboundStartToggle>(find.byType(OutboundStartToggle))
                .onPressed,
            isNull,
          );
        } else {
          expect(
            tester
                .widget<BloomStartToggle>(find.byType(BloomStartToggle))
                .onPressed,
            isNull,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
