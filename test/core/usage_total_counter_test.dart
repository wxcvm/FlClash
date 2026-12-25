import 'package:fl_clash/core/usage_total_counter.dart';
import 'package:flutter_test/flutter_test.dart';

TotalCounterSample sample(
  int sequence,
  int up,
  int down, {
  String engine = 'mihomo',
  String epoch = 'one',
}) => TotalCounterSample(
  engine: engine,
  epoch: epoch,
  sequence: sequence,
  up: up,
  down: down,
);

void main() {
  late TotalUsageCounter counter;

  setUp(() => counter = TotalUsageCounter());

  test('consent is explicit and the first sample is a baseline', () {
    expect(counter.observe(sample(1, 100, 200)), isNull);
    counter.enable(engine: 'mihomo', epoch: 'one');
    expect(counter.observe(sample(2, 110, 220)), isNull);
    final delta = counter.observe(sample(3, 115, 240))!;
    expect(delta.up, 5);
    expect(delta.down, 20);
    expect(delta.classification, TotalUsageClassification.unknown);
    expect(delta.engine, 'mihomo');
    expect(delta.epoch, 'one');
    expect(delta.sequence, 3);
  });

  test('duplicate, stale and zero deltas do not double count', () {
    counter.enable(engine: 'mihomo', epoch: 'one');
    counter.observe(sample(5, 10, 20));
    expect(counter.observe(sample(5, 200, 300)), isNull);
    expect(counter.observe(sample(4, 1, 2)), isNull);
    expect(counter.observe(sample(6, 10, 20)), isNull);
    final delta = counter.observe(sample(7, 11, 22))!;
    expect((delta.up, delta.down), (1, 2));
  });

  test('counter reset invalidates until there is fresh consent', () {
    counter.enable(engine: 'mihomo', epoch: 'one');
    counter.observe(sample(1, 100, 200));
    expect(counter.observe(sample(2, 0, 201)), isNull);
    expect(counter.enabled, isFalse);
    expect(counter.observe(sample(3, 500, 600)), isNull);
    counter.enable(engine: 'mihomo', epoch: 'one');
    expect(counter.observe(sample(4, 500, 600)), isNull);
    final delta = counter.observe(sample(5, 502, 604))!;
    expect((delta.up, delta.down), (2, 4));
  });

  test('engine or epoch change fails closed', () {
    counter.enable(engine: 'mihomo', epoch: 'one');
    counter.observe(sample(1, 100, 200));
    expect(counter.observe(sample(2, 110, 220, epoch: 'two')), isNull);
    expect(counter.enabled, isFalse);
    expect(counter.observe(sample(3, 120, 240)), isNull);
    counter.enable(engine: 'mihomo', epoch: 'two');
    expect(counter.observe(sample(1, 30, 40, epoch: 'two')), isNull);
    expect(
      counter.observe(sample(2, 40, 50, engine: 'concord', epoch: 'two')),
      isNull,
    );
    expect(counter.enabled, isFalse);
  });

  test('negative counter is not accepted as a baseline', () {
    counter.enable(engine: 'mihomo', epoch: 'one');
    expect(counter.observe(sample(1, -1, 0)), isNull);
    expect(counter.enabled, isFalse);
    counter.enable(engine: 'mihomo', epoch: 'one');
    expect(counter.observe(sample(-1, 0, 0)), isNull);
    expect(counter.observe(sample(1, 10, 20)), isNull);
    expect(counter.observe(sample(2, 10, 19)), isNull);
    expect(counter.enabled, isFalse);
  });

  test('disable discards the baseline; duplicate enable is idempotent', () {
    counter.enable(engine: 'mihomo', epoch: 'one');
    counter.observe(sample(1, 10, 20));
    counter.enable(engine: 'mihomo', epoch: 'one');
    expect(counter.observe(sample(2, 11, 22))?.up, 1);
    counter.disable();
    expect(counter.observe(sample(3, 30, 40)), isNull);
    counter.enable(engine: 'mihomo', epoch: 'one');
    expect(counter.observe(sample(4, 30, 40)), isNull);
  });
}
