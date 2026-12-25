import 'package:fl_clash/models/usage_history.dart';
import 'package:flutter_test/flutter_test.dart';

UsageUnclassifiedEntry entry({
  String engine = 'mihomo',
  String epoch = 'session-1',
  int sequence = 1,
  int up = 5,
  int down = 10,
}) => (
  receipt: (engine: engine, epoch: epoch, sequence: sequence),
  up: up,
  down: down,
);

void main() {
  test('legacy classified totals remain unchanged', () {
    final history = UsageHistoryAccumulator(
      const UsageHistoryTotals(proxyUp: 40, proxyDown: 40, directDown: 20),
    );
    expect(history.totals.proxyPercent, 80);
    expect(history.add(entry()), isTrue);
    expect(history.totals.proxy, 80);
    expect(history.totals.direct, 20);
    expect(history.totals.classifiedTotal, 100);
    expect(history.totals.unclassified, 15);
    expect(history.totals.up, 45);
    expect(history.totals.down, 70);
    expect(history.totals.total, 115);
    expect(history.totals.proxyPercent, isNull);
  });

  test('unclassified-only data never looks proxied or direct', () {
    final totals = const UsageHistoryTotals().addUnclassified(up: 1, down: 2);
    expect(totals.proxy, 0);
    expect(totals.direct, 0);
    expect(totals.classifiedTotal, 0);
    expect(totals.total, 3);
    expect(totals.proxyPercent, isNull);
    expect(const UsageHistoryTotals().proxyPercent, isNull);
  });

  test('replayed receipts are counted exactly once across sources', () {
    final history = UsageHistoryAccumulator(const UsageHistoryTotals());
    expect(history.add(entry()), isTrue);
    expect(history.add(entry()), isFalse);
    expect(history.add(entry(engine: 'sing-box')), isTrue);
    expect(history.add(entry(epoch: 'session-2')), isTrue);
    expect(history.add(entry(sequence: 2)), isTrue);
    expect(history.add(entry()), isFalse);
    expect(history.totals.total, 60);
  });

  test('conflicting receipt and invalid deltas do not change totals', () {
    final history = UsageHistoryAccumulator(const UsageHistoryTotals());
    history.add(entry());
    expect(() => history.add(entry(up: 8)), throwsStateError);
    expect(() => history.add(entry(up: -1)), throwsArgumentError);
    expect(() => history.add(entry(epoch: '')), throwsArgumentError);
    expect(() => history.add(entry(sequence: -1)), throwsArgumentError);
    expect(history.totals.total, 15);
  });

  test('zero receipt is remembered without changing existing history', () {
    final history = UsageHistoryAccumulator(
      const UsageHistoryTotals(proxyDown: 7),
    );
    final zero = entry(up: 0, down: 0);
    expect(history.add(zero), isTrue);
    expect(history.add(zero), isFalse);
    expect(history.totals.proxyPercent, 100);
    expect(history.totals.total, 7);
  });
}
