import 'package:fl_clash/core/usage_counter_source.dart';
import 'package:fl_clash/core/usage_total_counter.dart';
import 'package:flutter_test/flutter_test.dart';

const mihomo = (engine: 'mihomo', epoch: 'one', android: true);
const singBox = (engine: 'sing-box', epoch: 'two', android: true);
const desktopSingBox = (engine: 'sing-box', epoch: 'two', android: false);
const concord = (engine: 'concord', epoch: 'three', android: true);
const mapper = UsageCounterSourceMapper();

UsageSourceReading mihomoReading({
  UsageSourceIdentity? actual = mihomo,
  bool started = true,
  UsageSourceIdentity? consent = mihomo,
  UsageSourceIdentity observed = mihomo,
  int sequence = 1,
  bool onlyProxy = false,
  int up = 10,
  int down = 20,
}) => mapper.fromMihomo(
  actual: actual,
  started: started,
  consent: consent,
  observed: observed,
  sequence: sequence,
  onlyProxy: onlyProxy,
  up: up,
  down: down,
);

UsageSourceReading singReading(
  Map<Object?, Object?> snapshot, {
  UsageSourceIdentity? actual = singBox,
  bool started = true,
  UsageSourceIdentity? consent = singBox,
  UsageSourceIdentity observed = singBox,
  int sequence = 1,
}) => mapper.fromAndroidSingBox(
  actual: actual,
  started: started,
  consent: consent,
  observed: observed,
  sequence: sequence,
  snapshot: snapshot,
);

void main() {
  test('Mihomo total is consent-bound and retains exact integer counts', () {
    expect(mihomoReading(consent: null).state, UsageSourceState.disabled);
    expect(mihomoReading(onlyProxy: true).state, UsageSourceState.unavailable);
    expect(mihomoReading(up: -1).state, UsageSourceState.unavailable);
    final reading = mihomoReading();
    expect(reading.state, UsageSourceState.ready);
    expect((reading.sample!.up, reading.sample!.down), (10, 20));
    expect(reading.sample!.epoch, 'one');
  });

  test('missing, stopped, or stale actual identity cannot be ready', () {
    expect(mihomoReading(actual: null).state, UsageSourceState.unavailable);
    expect(mihomoReading(started: false).state, UsageSourceState.unavailable);
    expect(
      mihomoReading(observed: singBox).state,
      UsageSourceState.unavailable,
    );
    expect(mihomoReading(sequence: -1).state, UsageSourceState.unavailable);
    expect(mihomoReading(actual: concord).state, UsageSourceState.unsupported);
  });

  test('native totals must be two integers in the same valid snapshot', () {
    final bad = [
      <Object?, Object?>{},
      {
        'status': {'trafficAvailable': true, 'uploadTotal': 9},
      },
      {
        'status': {
          'trafficAvailable': false,
          'uploadTotal': 9,
          'downloadTotal': 10,
        },
      },
      {
        'status': {
          'trafficAvailable': true,
          'uploadTotal': 9.0,
          'downloadTotal': 10,
        },
      },
      {
        'status': {
          'trafficAvailable': true,
          'uploadTotal': 9,
          'downloadTotal': double.nan,
        },
      },
      {
        'status': {
          'trafficAvailable': true,
          'uploadTotal': -1,
          'downloadTotal': 10,
        },
      },
    ];
    for (final snapshot in bad) {
      final reading = singReading(snapshot);
      expect(reading.state, UsageSourceState.unavailable);
      expect(reading.sample, isNull);
    }
    final reading = singReading({
      'status': {
        'trafficAvailable': true,
        'uploadTotal': 0,
        'downloadTotal': 0,
      },
      'rateAvailable': false,
    });
    expect(reading.state, UsageSourceState.ready);
    expect((reading.sample!.up, reading.sample!.down), (0, 0));
  });

  test('sing-box only uses Android authoritative identity and consent', () {
    const snapshot = {
      'status': {
        'trafficAvailable': true,
        'uploadTotal': 9,
        'downloadTotal': 10,
      },
    };
    expect(
      singReading(snapshot, actual: desktopSingBox).state,
      UsageSourceState.unsupported,
    );
    expect(
      singReading(snapshot, consent: mihomo).state,
      UsageSourceState.disabled,
    );
    expect(
      singReading(snapshot, observed: mihomo).state,
      UsageSourceState.unavailable,
    );
    expect(
      singReading(snapshot, started: false).state,
      UsageSourceState.unavailable,
    );
    final reading = singReading(snapshot, sequence: 2);
    expect(reading.sample!.engine, 'sing-box');
    expect(reading.sample!.epoch, 'two');
    expect(reading.sample!.sequence, 2);
  });

  test('same-epoch mapped data feeds the pure counter without false split', () {
    final counter = TotalUsageCounter()
      ..enable(engine: mihomo.engine, epoch: mihomo.epoch);
    final initial = mihomoReading();
    expect(counter.observe(initial.sample!), isNull);
    final next = mihomoReading(sequence: 2, up: 11, down: 24);
    final delta = counter.observe(next.sample!)!;
    expect((delta.up, delta.down), (1, 4));
    expect(delta.classification, TotalUsageClassification.unknown);
    expect(counter.observe(next.sample!), isNull);
  });
}
