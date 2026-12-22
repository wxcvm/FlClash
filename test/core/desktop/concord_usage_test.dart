import 'package:drift/native.dart';
import 'package:fl_clash/core/api/core_api.dart';
import 'package:fl_clash/core/api/dto.dart';
import 'package:fl_clash/core/desktop/concord_usage.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:flutter_test/flutter_test.dart';

class _Api extends Fake implements CoreApi {
  int takes = 0;
  int stops = 0;
  int acks = 0;
  bool failStop = false;

  @override
  Future<UsageBatch> takeUsage() async {
    takes++;
    if (acks >= 2) return const UsageBatch();
    return UsageBatch(
      id: 42,
      entries: [
        UsageEntry(
          slot: DateTime(2026, 12, 1, 12).millisecondsSinceEpoch,
          app: 'browser',
          domain: 'example.org',
          host: 'example.org',
          node: 'DIRECT',
          direct: true,
          up: 11,
          down: 27,
        ),
      ],
    );
  }

  @override
  Future<void> ackUsage(int id) async {
    expect(id, 42);
    if (++acks == 1) throw StateError('ack lost');
  }

  @override
  Future<void> stopUsage() async {
    stops++;
    if (failStop) throw StateError('stop lost');
  }
}

void main() {
  test('usage opt-in, replay after lost ack, flush, clear and close', () async {
    final db = UsageDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final api = _Api();
    final usage = ConcordUsage(api, db);
    await usage.collect();
    expect(api.takes, 0);
    await expectLater(usage.start(), throwsStateError);
    expect(usage.failed, isTrue);
    expect(await db.recorded(), isTrue);
    await Future.wait([usage.collect(), usage.close()]);
    expect(usage.active, isFalse);
    expect(api.acks, 2);
    expect(api.stops, 1);
    final day = (await db.days(20261201, 20261201))[20261201]!;
    expect((day.directUp, day.directDown), (11, 27));
    await db.clearHistory();
    expect(await db.recorded(), isFalse);
    expect(await db.ranking(UsageDimension.host, 20261201, 20261201), isEmpty);
    await expectLater(usage.start(), throwsStateError);
  });
  test(
    'failed stop disables collection and explicit stop retries without take',
    () async {
      final db = UsageDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final api = _Api()..acks = 2;
      final usage = ConcordUsage(api, db);
      await usage.start();
      api.failStop = true;
      await expectLater(usage.stop(), throwsStateError);
      expect(usage.active, isFalse);
      expect(usage.failed, isTrue);
      final takes = api.takes;
      await usage.collect();
      expect(api.takes, takes);
      api.failStop = false;
      await usage.stop();
      expect(api.stops, 2);
      expect(api.takes, takes);
      await usage.start();
      expect(usage.active, isTrue);
      expect(api.takes, takes + 1);
      await usage.close();
      expect(usage.active, isFalse);
    },
  );

  test('close after a failed stop retries the remote stop only', () async {
    final db = UsageDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final api = _Api()..acks = 2;
    final usage = ConcordUsage(api, db);
    await usage.start();
    api.failStop = true;
    await expectLater(usage.stop(), throwsStateError);
    final takes = api.takes;
    api.failStop = false;
    await usage.close();
    expect(usage.active, isFalse);
    expect(usage.closed, isTrue);
    expect(api.stops, 2);
    expect(api.takes, takes);
    await expectLater(usage.start(), throwsStateError);
  });
  testWidgets('failed stop leaves no periodic collecting timer', (
    tester,
  ) async {
    final db = UsageDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final api = _Api()..acks = 2;
    final usage = ConcordUsage(api, db);
    await usage.start();
    await tester.pump(const Duration(seconds: 30));
    expect(api.takes, 2);
    api.failStop = true;
    await expectLater(usage.stop(), throwsStateError);
    final takes = api.takes;
    await tester.pump(const Duration(minutes: 1));
    expect(usage.active, isFalse);
    expect(api.takes, takes);
    api.failStop = false;
    await usage.close();
  });
}
