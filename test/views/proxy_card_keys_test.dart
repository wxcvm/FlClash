import 'package:fl_clash/views/proxies/card_keys.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('duplicates do not invalidate unrelated card keys', () {
    final old = ProxyCardKeys(['x', 'steady', 'x']);
    final next = ProxyCardKeys(['x', 'x', 'steady']);
    expect(old.keyAt(0), isNot(old.keyAt(2)));
    expect(old.findIndex(old.keyAt(0)), 0);
    expect(old.findIndex(old.keyAt(2)), 2);
    expect(next.findIndex(old.keyAt(0)), isNull);
    expect(next.findIndex(old.keyAt(2)), isNull);
    expect(next.findIndex(old.keyAt(1)), 2);
    expect(next.findIndex(const ValueKey('x')), isNull);
  });

  test('transitions between unique, duplicate and removed do not alias', () {
    final old = ProxyCardKeys(['node::0', 'node', 'keep']);
    final next = ProxyCardKeys(['node', 'node', 'keep', 'node::0']);
    final last = ProxyCardKeys(['node::0', 'node']);
    expect(next.findIndex(old.keyAt(0)), 3);
    expect(next.findIndex(old.keyAt(1)), isNull);
    expect(last.findIndex(next.keyAt(0)), isNull);
    expect(last.findIndex(next.keyAt(1)), isNull);
    expect(last.findIndex(next.keyAt(2)), isNull);
    expect(last.findIndex(old.keyAt(1)), 1);
  });

  for (final gridView in [false, true]) {
    testWidgets('sliver retains only unambiguous rows (gridView=$gridView)', (
      tester,
    ) async {
      var next = 0;
      Widget probe(ProxyCardKeys keys, int index) =>
          _Probe(key: keys.keyAt(index), make: () => next++);
      Widget build(ProxyCardKeys keys) {
        const layout = SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisExtent: 50,
        );
        return Directionality(
          textDirection: TextDirection.ltr,
          child: gridView
              ? GridView.builder(
                  gridDelegate: layout,
                  itemCount: 3,
                  findChildIndexCallback: keys.findIndex,
                  itemBuilder: (_, i) => probe(keys, i),
                )
              : CustomScrollView(
                  slivers: [
                    SliverGrid(
                      gridDelegate: layout,
                      delegate: SliverChildBuilderDelegate(
                        (_, i) => probe(keys, i),
                        childCount: 3,
                        findChildIndexCallback: keys.findIndex,
                      ),
                    ),
                  ],
                ),
        );
      }

      final old = ProxyCardKeys(['dup', 'steady', 'dup']);
      await tester.pumpWidget(build(old));
      Text lookup(Key key) => tester.widget<Text>(
        find.descendant(of: find.byKey(key), matching: find.byType(Text)),
      );
      final stable = lookup(old.keyAt(1)).data;
      final first = lookup(old.keyAt(0)).data;
      final last = lookup(old.keyAt(2)).data;
      final updated = ProxyCardKeys(['dup', 'dup', 'steady']);
      await tester.pumpWidget(build(updated));
      expect(lookup(updated.keyAt(2)).data, stable);
      expect(lookup(updated.keyAt(0)).data, isNot(anyOf(first, last)));
      expect(lookup(updated.keyAt(1)).data, isNot(anyOf(first, last)));
      expect(tester.takeException(), isNull);
    });
  }
}

class _Probe extends StatefulWidget {
  const _Probe({super.key, required this.make});

  final int Function() make;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  late final _serial = widget.make();

  @override
  Widget build(BuildContext context) => Text('row $_serial');
}
