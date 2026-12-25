import 'dart:async';

import 'package:fl_clash/core/usage_counter_source.dart';
import 'package:fl_clash/core/usage_total_recorder.dart';
import 'package:flutter_test/flutter_test.dart';

const mihomo = (engine: 'mihomo', epoch: 'live-a', android: true);
const singBox = (engine: 'sing-box', epoch: 'live-b', android: true);
const reconnected = (engine: 'mihomo', epoch: 'live-c', android: true);

typedef _Write = ({DateTime at, UsageRecorderEntry entry});

final class _Writer implements UsageTotalWriter {
  final List<String> operations = [];
  final List<_Write> attempts = [];
  final List<_Write> writes = [];
  String? active;
  bool reject = false;
  bool failWrite = false;
  bool failRetire = false;
  Completer<void>? writeGate;
  Completer<void>? writeEntered;
  Completer<void>? beginGate;
  Completer<void>? beginEntered;

  @override
  Future<bool> beginUnclassifiedEpoch({
    required String engine,
    required String epoch,
  }) async {
    operations.add('begin:$epoch');
    active = epoch;
    beginEntered?.complete();
    await beginGate?.future;
    return true;
  }

  @override
  Future<bool> ingestUnclassified(
    DateTime observedAt,
    UsageRecorderEntry entry,
  ) async {
    final write = (at: observedAt, entry: entry);
    attempts.add(write);
    writeEntered?.complete();
    await writeGate?.future;
    if (failWrite) throw StateError('failed');
    if (reject || active != entry.receipt.epoch) return false;
    writes.add(write);
    return true;
  }

  @override
  Future<bool> finalizeUnclassifiedEpoch({
    required String engine,
    required String epoch,
  }) async {
    operations.add('retire:$epoch');
    if (failRetire) throw StateError('retire failed');
    if (active != epoch) return false;
    active = null;
    return true;
  }

  @override
  Future<void> clearHistory() async {
    operations.add('clear');
    writes.clear();
    active = null;
  }
}

void main() {
  late UsageSourceIdentity? status;
  late UsageTotalRecorder recorder;
  late _Writer writer;
  late DateTime instant;
  late int reads;
  late int up;
  late int down;
  late int epoch;
  late bool failRead;
  late Completer<void>? readGate;
  late Completer<void>? readEntered;

  setUp(() {
    status = mihomo;
    writer = _Writer();
    instant = DateTime.utc(2026, 1, 1);
    reads = 0;
    up = 100;
    down = 200;
    epoch = 0;
    failRead = false;
    readGate = null;
    readEntered = null;
    recorder = UsageTotalRecorder(
      authority: () => status,
      read: (identity, sequence) async {
        reads++;
        readEntered?.complete();
        await readGate?.future;
        if (failRead) throw StateError('read failed');
        final mapper = const UsageCounterSourceMapper();
        return identity.engine == 'mihomo'
            ? mapper.fromMihomo(
                actual: status,
                started: status != null,
                consent: identity,
                observed: identity,
                sequence: sequence,
                onlyProxy: false,
                up: up,
                down: down,
              )
            : mapper.fromAndroidSingBox(
                actual: status,
                started: status != null,
                consent: identity,
                observed: identity,
                sequence: sequence,
                snapshot: {
                  'status': {
                    'trafficAvailable': true,
                    'uploadTotal': up,
                    'downloadTotal': down,
                  },
                },
              );
      },
      writer: writer,
      newRecordingEpoch: () => 'record-${++epoch}',
      now: () => instant,
    );
  });

  test('no collection until explicit start, baseline then one delta', () async {
    await recorder.collect();
    expect(reads, 0);
    await recorder.start(mihomo);
    expect(recorder.active, isTrue);
    expect(writer.writes, isEmpty);
    up += 3;
    down += 5;
    await Future.wait([recorder.collect(), recorder.collect()]);
    expect(writer.writes, hasLength(1));
    expect(writer.writes.single.entry, (
      receipt: (engine: 'mihomo', epoch: 'record-1', sequence: 1),
      up: 3,
      down: 5,
    ));
    await recorder.stop();
    expect(recorder.active, isFalse);
    expect(writer.operations, ['begin:record-1', 'retire:record-1']);
    await recorder.collect();
    expect(writer.writes, hasLength(1));
  });

  test(
    'read failure preserves baseline and can recover within consent',
    () async {
      await recorder.start(mihomo);
      up = 105;
      failRead = true;
      await expectLater(recorder.collect(), throwsStateError);
      expect(recorder.active, isTrue);
      expect(writer.writes, isEmpty);
      failRead = false;
      up = 111;
      await recorder.collect();
      expect(writer.writes.single.entry.up, 11);
    },
  );

  test('session switch while read pending rejects late data', () async {
    await recorder.start(mihomo);
    readGate = Completer<void>();
    readEntered = Completer<void>();
    final collection = recorder.collect();
    await readEntered!.future;
    status = singBox;
    final loss = recorder.reconcile();
    readGate!.complete();
    await Future.wait([collection, loss]);
    expect(recorder.active, isFalse);
    expect(writer.writes, isEmpty);
    expect(writer.operations, ['begin:record-1', 'retire:record-1']);
    readGate = null;
    readEntered = null;
    await recorder.collect();
    expect(recorder.active, isFalse);
    await recorder.start(singBox);
    up += 7;
    await recorder.collect();
    expect(writer.writes.single.entry.receipt.engine, 'sing-box');
    expect(writer.writes.single.entry.receipt.epoch, 'record-2');
    expect(writer.writes.single.entry.up, 7);
  });

  test('stop fences in-flight read synchronously', () async {
    await recorder.start(mihomo);
    readGate = Completer<void>();
    readEntered = Completer<void>();
    up += 5;
    final collection = recorder.collect();
    await readEntered!.future;
    final stopped = recorder.stop();
    expect(recorder.active, isFalse);
    readGate!.complete();
    await Future.wait([collection, stopped]);
    expect(writer.attempts, isEmpty);
    expect(writer.active, isNull);
  });

  test(
    'stop during begin retires ambiguous recording with no writes',
    () async {
      writer.beginGate = Completer<void>();
      writer.beginEntered = Completer<void>();
      final started = recorder.start(mihomo);
      await writer.beginEntered!.future;
      final stopped = recorder.stop();
      writer.beginGate!.complete();
      await Future.wait([started, stopped]);
      expect(recorder.active, isFalse);
      expect(writer.writes, isEmpty);
      expect(writer.operations, ['begin:record-1', 'retire:record-1']);
    },
  );

  test(
    'retry uses same receipt and observation time, not fresh read',
    () async {
      await recorder.start(mihomo);
      writer.failWrite = true;
      up += 8;
      await expectLater(recorder.collect(), throwsStateError);
      final first = writer.attempts.single;
      instant = DateTime.utc(2026, 1, 2);
      writer.failWrite = false;
      await recorder.collect();
      expect(reads, 2);
      expect(writer.attempts.last, first);
      expect(writer.writes.single, first);
      up += 9;
      await recorder.collect();
      expect(writer.writes.last.entry.up, 9);
    },
  );

  test(
    'stop drops pending ambiguous receipt and restart uses fresh token',
    () async {
      await recorder.start(mihomo);
      writer.failWrite = true;
      up += 4;
      await expectLater(recorder.collect(), throwsStateError);
      await recorder.stop();
      writer.failWrite = false;
      await recorder.collect();
      expect(writer.attempts, hasLength(1));
      await recorder.start(mihomo);
      up++;
      await recorder.collect();
      expect(writer.writes.single.entry.receipt.epoch, 'record-2');
      expect(writer.writes.single.entry.up, 1);
    },
  );

  test('retired or ambiguous replay rejection fails closed', () async {
    await recorder.start(mihomo);
    writer.reject = true;
    up++;
    await expectLater(recorder.collect(), throwsStateError);
    expect(recorder.active, isFalse);
    writer.reject = false;
    await recorder.collect();
    expect(writer.attempts, hasLength(1));
  });

  test(
    'clear waits for begun write then retires, with no new writes',
    () async {
      await recorder.start(mihomo);
      up++;
      writer.writeGate = Completer<void>();
      writer.writeEntered = Completer<void>();
      final collection = recorder.collect();
      await writer.writeEntered!.future;
      final cleared = recorder.clear();
      expect(recorder.active, isFalse);
      writer.writeGate!.complete();
      await Future.wait([collection, cleared]);
      expect(writer.attempts, hasLength(1));
      expect(writer.writes, isEmpty);
      expect(writer.operations, ['begin:record-1', 'retire:record-1', 'clear']);
      await recorder.collect();
      expect(writer.attempts, hasLength(1));
    },
  );

  test('counter reset and reconnect need fresh consent and baseline', () async {
    await recorder.start(mihomo);
    up = 0;
    await expectLater(recorder.collect(), throwsStateError);
    expect(recorder.active, isFalse);
    status = reconnected;
    await recorder.collect();
    expect(writer.writes, isEmpty);
    await recorder.start(reconnected);
    up = 3;
    await recorder.collect();
    expect(writer.writes.single.entry.up, 3);
    expect(writer.writes.single.entry.receipt.epoch, 'record-2');
  });

  test('failed retirement blocks replacing recording until resolved', () async {
    await recorder.start(mihomo);
    writer.failRetire = true;
    await expectLater(recorder.stop(), throwsStateError);
    expect(recorder.active, isFalse);
    await expectLater(recorder.start(mihomo), throwsStateError);
    expect(writer.operations.where((event) => event.startsWith('begin:')), [
      'begin:record-1',
    ]);
    writer.failRetire = false;
    await recorder.start(mihomo);
    expect(recorder.active, isTrue);
    expect(writer.operations.last, 'begin:record-2');
  });
  test('failed or superseded baseline never opens a recording', () async {
    failRead = true;
    await expectLater(recorder.start(mihomo), throwsStateError);
    expect(recorder.active, isFalse);
    expect(writer.operations, isEmpty);
    failRead = false;
    readGate = Completer<void>();
    readEntered = Completer<void>();
    final starting = recorder.start(mihomo);
    await readEntered!.future;
    status = singBox;
    final loss = recorder.reconcile();
    readGate!.complete();
    await Future.wait([starting, loss]);
    expect(recorder.active, isFalse);
    expect(writer.operations, isEmpty);
  });
}
