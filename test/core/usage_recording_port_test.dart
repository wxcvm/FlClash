import 'dart:async';

import 'package:fl_clash/core/usage_counter_source.dart';
import 'package:fl_clash/core/usage_recording_port.dart';
import 'package:fl_clash/core/usage_total_recorder.dart';
import 'package:flutter_test/flutter_test.dart';

const mihomo = (engine: 'mihomo', epoch: 'android:1', android: true);
const singBox = (engine: 'sing-box', epoch: 'android:2', android: true);

final class _TestTimer implements Timer {
  _TestTimer(this.callback);
  final void Function() callback;
  bool _active = true;
  int _tick = 0;

  @override
  bool get isActive => _active;

  @override
  int get tick => _tick;

  @override
  void cancel() => _active = false;

  void fire() {
    if (!_active) return;
    _active = false;
    _tick++;
    callback();
  }
}

final class _Writer implements UsageTotalWriter {
  final List<UsageRecorderEntry> writes = [];
  String? epoch;

  @override
  Future<bool> beginUnclassifiedEpoch({
    required String engine,
    required String epoch,
  }) async {
    this.epoch = epoch;
    return true;
  }

  @override
  Future<bool> finalizeUnclassifiedEpoch({
    required String engine,
    required String epoch,
  }) async {
    if (this.epoch != epoch) return false;
    this.epoch = null;
    return true;
  }

  @override
  Future<bool> ingestUnclassified(
    DateTime observedAt,
    UsageRecorderEntry entry,
  ) async {
    if (epoch != entry.receipt.epoch) return false;
    writes.add(entry);
    return true;
  }

  @override
  Future<void> clearHistory() async {
    writes.clear();
    epoch = null;
  }
}

void main() {
  test('Android authority requires settled known identity', () {
    UsageSourceIdentity? authority({
      bool unavailable = false,
      String state = 'STARTED',
      String engine = 'mihomo',
      int startedAt = 1,
      bool nativeOwner = false,
      bool suspended = false,
    }) => androidUsageIdentity(
      unavailable: unavailable,
      state: state,
      engine: engine,
      startedAt: startedAt,
      nativeOwner: nativeOwner,
      mihomoSuspended: suspended,
    );
    expect(authority(), mihomo);
    expect(authority(unavailable: true), isNull);
    expect(authority(state: 'STARTING'), isNull);
    expect(authority(state: 'STOPPING'), isNull);
    expect(authority(startedAt: 0), isNull);
    expect(authority(engine: 'concord'), isNull);
    expect(authority(nativeOwner: true), isNull);
    expect(authority(suspended: true), isNull);
    expect(
      authority(engine: 'sing-box', startedAt: 2, nativeOwner: true),
      singBox,
    );
  });

  test('raw Mihomo totals reject absent and non-integer counters', () {
    const mapper = UsageCounterSourceMapper();
    UsageSourceReading read(Object? result, {bool onlyProxy = false}) =>
        mapper.fromMihomoResponse(
          actual: mihomo,
          started: true,
          consent: mihomo,
          observed: mihomo,
          sequence: 1,
          onlyProxy: onlyProxy,
          response: result,
        );
    for (final invalid in [
      null,
      {'up': 1},
      {'down': 1},
      {'up': 0.0, 'down': 1},
      {'up': 1, 'down': -1},
    ]) {
      expect(read(invalid).state, UsageSourceState.unavailable);
      expect(read(invalid).sample, isNull);
    }
    final zero = read({'up': 0, 'down': 0});
    expect(zero.state, UsageSourceState.ready);
    expect((zero.sample!.up, zero.sample!.down), (0, 0));
    expect(
      read({'up': 1, 'down': 2}, onlyProxy: true).state,
      UsageSourceState.unavailable,
    );
  });

  late UsageSourceIdentity? actual;
  late UsageAggregateOwner owner;
  late _Writer writer;
  late List<_TestTimer> timers;
  late int reads;
  late int up;
  late int token;
  late Completer<void>? readGate;

  setUp(() {
    actual = mihomo;
    writer = _Writer();
    timers = [];
    reads = 0;
    up = 100;
    token = 0;
    readGate = null;
    final recorder = UsageTotalRecorder(
      authority: () => actual,
      read: (identity, sequence) async {
        reads++;
        await readGate?.future;
        const mapper = UsageCounterSourceMapper();
        return identity.engine == 'mihomo'
            ? mapper.fromMihomoResponse(
                actual: actual,
                started: actual != null,
                consent: identity,
                observed: identity,
                sequence: sequence,
                onlyProxy: false,
                response: {'up': up, 'down': 0},
              )
            : mapper.fromAndroidSingBox(
                actual: actual,
                started: actual != null,
                consent: identity,
                observed: identity,
                sequence: sequence,
                snapshot: {
                  'status': {
                    'trafficAvailable': true,
                    'uploadTotal': up,
                    'downloadTotal': 0,
                  },
                },
              );
      },
      writer: writer,
      newRecordingEpoch: () => 'epoch-${++token}',
      now: DateTime.now,
    );
    owner = UsageAggregateOwner(
      recorder,
      timerFactory: (_, fire) {
        final timer = _TestTimer(fire);
        timers.add(timer);
        return timer;
      },
    );
  });

  test(
    'only consent arms one timer, page reads share same collection',
    () async {
      final port = owner.bind(mihomo);
      await port.collect();
      expect(reads, 0);
      expect(timers, isEmpty);
      await port.start();
      expect(reads, 1);
      expect(timers, hasLength(1));
      await port.start();
      expect(timers, hasLength(1));
      readGate = Completer<void>();
      up += 5;
      timers.single.fire();
      final same = port.collect();
      final duplicate = port.collect();
      expect(identical(same, duplicate), isTrue);
      readGate!.complete();
      await same;
      await Future<void>.delayed(Duration.zero);
      expect(reads, 2);
      expect(writer.writes.single.up, 5);
      expect(timers.where((timer) => timer.isActive), hasLength(1));
      await port.stop();
      expect(port.active, isFalse);
      expect(timers.where((timer) => timer.isActive), isEmpty);
    },
  );

  test(
    'new identity needs consent, stale port cannot stop or start it',
    () async {
      final old = owner.bind(mihomo);
      await old.start();
      actual = singBox;
      await owner.reconcile();
      expect(old.active, isFalse);
      expect(writer.epoch, isNull);
      final fresh = owner.bind(singBox);
      await fresh.collect();
      expect(reads, 1);
      await fresh.start();
      expect(fresh.active, isTrue);
      await old.stop();
      await expectLater(old.start(), throwsStateError);
      expect(fresh.active, isTrue);
      up += 3;
      await fresh.collect();
      expect(writer.writes.single.receipt.engine, 'sing-box');
      expect(writer.writes.single.receipt.epoch, 'epoch-2');
    },
  );

  test('clear while a read is pending fences and retires the owner', () async {
    final port = owner.bind(mihomo);
    await port.start();
    readGate = Completer<void>();
    up += 5;
    final reading = port.collect();
    final clear = owner.clear();
    readGate!.complete();
    await Future.wait([reading, clear]);
    expect(writer.writes, isEmpty);
    expect(writer.epoch, isNull);
    expect(port.active, isFalse);
    expect(timers.where((timer) => timer.isActive), isEmpty);
  });
}
