import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/models/usage_history.dart';
import 'package:flutter_test/flutter_test.dart';

UsageUnclassifiedEntry sample(
  String epoch,
  int sequence, {
  String engine = 'mihomo',
  int up = 3,
  int down = 5,
}) => (
  receipt: (engine: engine, epoch: epoch, sequence: sequence),
  up: up,
  down: down,
);

void main() {
  final noon = DateTime(2026, 3, 1, 12);
  final next = DateTime(2026, 3, 2, 1);

  test('retirement compacts hours and survives reopen and clear', () async {
    final directory = await Directory.systemTemp.createTemp('usage-epoch-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/usage.db');
    var database = UsageDatabase(NativeDatabase(file));
    addTearDown(() => database.close());

    await database.ingest(8, [
      UsageSample(
        slot: noon.toUtc(),
        app: '',
        domain: '',
        host: '',
        node: 'node',
        direct: false,
        up: 10,
        down: 20,
      ),
    ]);
    expect(await database.ingestUnclassified(noon, sample('one', 1)), isFalse);
    expect(
      await database.beginUnclassifiedEpoch(engine: 'mihomo', epoch: 'one'),
      isTrue,
    );
    expect(await database.ingestUnclassified(noon, sample('one', 1)), isTrue);
    expect(await database.ingestUnclassified(next, sample('one', 2)), isTrue);
    expect((await database.historyHours(20260301))[12]!.total, 38);
    expect((await database.historyHours(20260302))[1]!.total, 8);
    expect(
      await database.finalizeUnclassifiedEpoch(engine: 'mihomo', epoch: 'one'),
      isTrue,
    );
    expect(
      await database.select(database.usageUnclassifiedReceipts).get(),
      isEmpty,
    );
    expect(
      (await database.select(database.usageUnclassifiedHours).get()).length,
      2,
    );
    expect(await database.hours(20260301), {
      12: const UsageSum(proxyUp: 10, proxyDown: 20),
    });
    expect(
      (await database.historyDays(20260301, 20260302))[20260301]!.total,
      38,
    );
    expect(
      (await database.historyDays(20260301, 20260302))[20260302]!.total,
      8,
    );

    await database.close();
    database = UsageDatabase(NativeDatabase(file));
    expect(
      await database.beginUnclassifiedEpoch(engine: 'mihomo', epoch: 'one'),
      isFalse,
    );
    expect(await database.ingestUnclassified(noon, sample('one', 1)), isFalse);
    expect(await database.ingestUnclassified(next, sample('one', 99)), isFalse);
    expect(
      await database.finalizeUnclassifiedEpoch(engine: 'mihomo', epoch: 'one'),
      isFalse,
    );
    expect(
      await database.beginUnclassifiedEpoch(engine: 'mihomo', epoch: 'two'),
      isTrue,
    );
    expect(await database.ingestUnclassified(noon, sample('two', 1)), isTrue);
    expect((await database.historyHours(20260301))[12]!.total, 46);
    await database.clearHistory();
    await database.close();
    database = UsageDatabase(NativeDatabase(file));
    expect(
      await database.beginUnclassifiedEpoch(engine: 'mihomo', epoch: 'one'),
      isFalse,
    );
    expect(
      await database.beginUnclassifiedEpoch(engine: 'mihomo', epoch: 'two'),
      isFalse,
    );
    expect(await database.ingestUnclassified(noon, sample('two', 2)), isFalse);
    expect(await database.historyDays(20260301, 20260302), isEmpty);
    expect(
      await database.beginUnclassifiedEpoch(engine: 'mihomo', epoch: 'three'),
      isTrue,
    );
    expect(await database.ingestUnclassified(noon, sample('three', 1)), isTrue);
    expect((await database.historyHours(20260301))[12]!.unclassified, 8);
  });

  test(
    'failed compaction rolls back aggregate, receipt removal and retirement',
    () async {
      final database = UsageDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await database.beginUnclassifiedEpoch(engine: 'mihomo', epoch: 'one');
      await database.ingestUnclassified(noon, sample('one', 1));
      await database.customStatement('''
      CREATE TRIGGER test_compaction_failure
        BEFORE DELETE ON usage_unclassified_receipts
        BEGIN SELECT RAISE(ABORT, 'test failure'); END
    ''');
      await expectLater(
        database.finalizeUnclassifiedEpoch(engine: 'mihomo', epoch: 'one'),
        throwsA(anything),
      );
      expect(
        await database.select(database.usageUnclassifiedHours).get(),
        isEmpty,
      );
      expect(
        (await database.select(database.usageUnclassifiedReceipts).get())
            .length,
        1,
      );
      expect(
        await database.beginUnclassifiedEpoch(engine: 'mihomo', epoch: 'one'),
        isTrue,
      );
      expect(
        await database.ingestUnclassified(noon, sample('one', 1)),
        isFalse,
      );
      expect((await database.historyHours(20260301))[12]!.unclassified, 8);
      await database.customStatement('DROP TRIGGER test_compaction_failure');
      expect(
        await database.finalizeUnclassifiedEpoch(
          engine: 'mihomo',
          epoch: 'one',
        ),
        isTrue,
      );
      expect(
        await database.select(database.usageUnclassifiedReceipts).get(),
        isEmpty,
      );
      expect((await database.historyHours(20260301))[12]!.unclassified, 8);
    },
  );

  test(
    'pre-release v2 receipts are compacted and retired on migration',
    () async {
      final directory = await Directory.systemTemp.createTemp('usage-v2-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/usage.db');
      var database = UsageDatabase(
        NativeDatabase(
          file,
          setup: (raw) {
            raw.execute('''
        CREATE TABLE usage_hours (
          day INTEGER NOT NULL, hour INTEGER NOT NULL, direct INTEGER NOT NULL
            CHECK (direct IN (0,1)), up INTEGER NOT NULL, down INTEGER NOT NULL,
          PRIMARY KEY(day,hour,direct)
        );
        CREATE TABLE usage_records (
          day INTEGER NOT NULL, app TEXT NOT NULL, domain TEXT NOT NULL, host TEXT NOT NULL,
          node TEXT NOT NULL, direct INTEGER NOT NULL CHECK (direct IN (0,1)),
          up INTEGER NOT NULL, down INTEGER NOT NULL,
          PRIMARY KEY(day,app,domain,host,node,direct)
        );
        CREATE TABLE usage_marks (name TEXT NOT NULL PRIMARY KEY, value INTEGER NOT NULL);
        CREATE TABLE usage_unclassified_receipts (
          engine TEXT NOT NULL, epoch TEXT NOT NULL, sequence INTEGER NOT NULL,
          day INTEGER NOT NULL, hour INTEGER NOT NULL, up INTEGER NOT NULL, down INTEGER NOT NULL,
          PRIMARY KEY(engine,epoch,sequence)
        );
        INSERT INTO usage_hours VALUES (20260301,12,0,10,20);
        INSERT INTO usage_unclassified_receipts VALUES
          ('mihomo','one',1,20260301,12,3,5),
          ('mihomo','one',2,20260302,1,3,5),
          ('mihomo','two',1,20260301,12,3,5);
        PRAGMA user_version = 2;
      ''');
          },
        ),
      );
      addTearDown(() => database.close());
      expect((await database.historyHours(20260301))[12]!.total, 46);
      expect((await database.historyHours(20260302))[1]!.total, 8);
      expect(
        await database.select(database.usageUnclassifiedReceipts).get(),
        isEmpty,
      );
      expect(
        (await database.select(database.usageUnclassifiedEpochs).get()).every(
          (row) => row.retired,
        ),
        isTrue,
      );
      expect(
        await database.ingestUnclassified(noon, sample('one', 1)),
        isFalse,
      );
      await database.close();
      database = UsageDatabase(NativeDatabase(file));
      expect(
        await database.beginUnclassifiedEpoch(engine: 'mihomo', epoch: 'one'),
        isFalse,
      );
      expect((await database.historyHours(20260301))[12]!.total, 46);
      expect((await database.historyHours(20260302))[1]!.total, 8);
    },
  );
}
