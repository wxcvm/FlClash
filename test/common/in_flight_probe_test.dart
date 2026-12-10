import 'dart:async';

import 'package:fl_clash/common/in_flight_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('same key overlaps but retry after completion starts again', () async {
    final probes = InFlightProbe<String, int>();
    final first = Completer<int>();
    var launches = 0;
    Future<int> start() {
      launches++;
      return launches == 1 ? first.future : Future.value(-1);
    }

    final bulk = probes.run('same', start);
    final single = probes.run('same', start);
    expect(launches, 1);
    first.complete(12);
    expect(await Future.wait([bulk, single]), [12, 12]);
    expect(await probes.run('same', start), -1);
    expect(launches, 2);
  });

  test('one caller stopping observation does not cancel siblings', () async {
    final probes = InFlightProbe<String, int>();
    final reply = Completer<int>();
    final unused = probes.run('same', () => reply.future);
    final observed = probes.run('same', () => throw StateError('duplicate'));
    unawaited(unused);
    reply.complete(4);
    expect(await observed, 4);
  });

  test('an old profile result cannot retire a new generation', () async {
    final probes = InFlightProbe<String, int>();
    final first = Completer<int>();
    final second = Completer<int>();
    final old = probes.run('same', () => first.future);
    probes.clear();
    final fresh = probes.run('same', () => second.future);
    first.complete(9);
    expect(await old, 9);
    final joined = probes.run('same', () => throw StateError('duplicate'));
    second.complete(15);
    expect(await Future.wait([fresh, joined]), [15, 15]);
  });

  test('core, endpoint and timeout are independently scoped', () async {
    final probes = InFlightProbe<(Object, String, int), int>();
    final a = Object();
    final b = Object();
    expect(
      await Future.wait([
        probes.run((a, 'one', 5), () async => 1),
        probes.run((b, 'one', 5), () async => 2),
        probes.run((a, 'two', 5), () async => 3),
        probes.run((a, 'one', 8), () async => 4),
      ]),
      [1, 2, 3, 4],
    );
  });

  test('connection error stays a failure and is not cached', () async {
    final probes = InFlightProbe<String, int>();
    final reply = Completer<int>();
    final failure = StateError('synthetic transport failure');
    final one = probes.run('same', () => reply.future);
    final two = probes.run('same', () => throw StateError('duplicate'));
    final expectations = [
      expectLater(one, throwsA(same(failure))),
      expectLater(two, throwsA(same(failure))),
    ];
    reply.completeError(failure);
    await Future.wait(expectations);
    expect(await probes.run('same', () async => 9), 9);
  });
}
