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
}
