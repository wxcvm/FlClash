import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/views/proxies/group_tabs.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/test_app.dart';

void main() {
  for (final (label, names, expected) in [
    ('reordered', ['A very long group A', 'C long', 'D long', 'B long'], 3),
    ('removed', ['A very long group A', 'C long', 'D long'], 0),
    ('ambiguous', ['A very long group A', 'B long', 'B long', 'C long'], 0),
    ('unchanged', ['A very long group A', 'B long', 'C long', 'D long'], 1),
  ]) {
    testWidgets('pending group menu chooses its named group: $label', (
      tester,
    ) async {
      const orig = ['A very long group A', 'B long', 'C long', 'D long'];
      final currentNames = ValueNotifier<List<String>>(orig);
      addTearDown(currentNames.dispose);
      final old = TabController(length: orig.length, vsync: tester);
      final next = TabController(length: names.length, vsync: tester);
      addTearDown(old.dispose);
      addTearDown(next.dispose);
      await tester.pumpWidget(
        HostApp(
          locale: const Locale('en'),
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 220,
              child: ValueListenableBuilder(
                valueListenable: currentNames,
                builder: (_, visible, _) => GroupTabs(
                  controller: identical(visible, orig) ? old : next,
                  groups: [
                    for (final name in visible)
                      Group(name: name, type: GroupType.Selector),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is IconButton && w.tooltip == 'Proxy group',
        ),
      );
      await tester.pumpAndSettle();
      final menu = tester.widget<PopupMenu>(find.byType(PopupMenu).last);
      final activate = menu.items
          .singleWhere((item) => item.label == 'B long')
          .onPressed!;
      currentNames.value = names;
      await tester.pumpAndSettle();
      activate();
      await tester.pumpAndSettle();
      expect(next.index, expected);
      expect(old.index, 0);
      expect(tester.takeException(), isNull);
    });
  }
}
