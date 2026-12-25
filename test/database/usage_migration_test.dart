import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/models/usage_history.dart';
import 'package:flutter_test/flutter_test.dart';

const UsageUnclassifiedEntry first = (
  receipt: (engine: 'mihomo', epoch: 'session-1', sequence: 7),
  up: 3,
  down: 5,
);

void main() {
  test(
    'v1 classified rows and replay mark survive migration and reopen',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'usage-migration-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/usage.db');
      final slot = DateTime(2026, 3, 1, 12);
      var database = UsageDatabase(
        NativeDatabase(
          file,
          setup: (raw) {
            raw.execute('''
            CREATE TABLE usage_hours (
              day INTEGER NOT NULL, hour INTEGER NOT NULL, direct INTEGER NOT NULL
                CHECK (direct IN (0, 1)), up INTEGER NOT NULL, down INTEGER NOT NULL,
              PRIMARY KEY (day, hour, direct)
            );
            CREATE TABLE usage_records (
              day INTEGER NOT NULL, app TEXT NOT NULL, domain TEXT NOT NULL,
              host TEXT NOT NULL, node TEXT NOT NULL, direct INTEGER NOT NULL
                CHECK (direct IN (0, 1)), up INTEGER NOT NULL, down INTEGER NOT NULL,
              PRIMARY KEY (day, app, domain, host, node, direct)
            );
            CREATE TABLE usage_marks (
              name TEXT NOT NULL PRIMARY KEY, value INTEGER NOT NULL
            );
            INSERT INTO usage_hours VALUES (20260301, 12, 0, 40, 60);
            INSERT INTO usage_records VALUES
              (20260301, 'browser', 'domain', 'host', 'node', 0, 40, 60);
            INSERT INTO usage_marks VALUES ('batch', 7), ('openDay', 20260301);
            PRAGMA user_version = 1;
          ''');
          },
        ),
      );
      addTearDown(() => database.close());
      const classified = UsageSum(proxyUp: 40, proxyDown: 60);
      expect(await database.hours(20260301), {12: classified});
      expect(await database.ranking(UsageDimension.node, 20260301, 20260301), [
        (name: 'node', up: 40, down: 60),
      ]);
      await database.ingest(7, [
        UsageSample(
          slot: slot.toUtc(),
          app: 'browser',
          domain: 'domain',
          host: 'host',
          node: 'node',
          direct: false,
          up: 40,
          down: 60,
        ),
      ]);
      expect(await database.hours(20260301), {12: classified});
      expect(
        await database.beginUnclassifiedEpoch(
          engine: 'mihomo',
          epoch: 'session-1',
        ),
        isTrue,
      );
      expect(await database.ingestUnclassified(slot, first), isTrue);
      expect(await database.ingestUnclassified(slot, first), isFalse);
      await database.close();
      database = UsageDatabase(NativeDatabase(file));
      expect(await database.ingestUnclassified(slot, first), isFalse);
      expect(await database.hours(20260301), {12: classified});
      final totals = (await database.historyDays(
        20260301,
        20260301,
      ))[20260301]!;
      expect(totals.total, 108);
      expect(totals.classifiedTotal, 100);
      expect(totals.unclassifiedUp, 3);
      expect(totals.unclassifiedDown, 5);
      expect(totals.proxyPercent, isNull);
      expect(await database.ranking(UsageDimension.node, 20260301, 20260301), [
        (name: 'node', up: 40, down: 60),
      ]);
    },
  );

  test(
    'unknown receipt identity is transactional and scoped per source',
    () async {
      final database = UsageDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final date = DateTime(2026, 3, 1, 12);
      expect(await database.historyRecorded(), isFalse);
      expect(
        await database.beginUnclassifiedEpoch(
          engine: 'mihomo',
          epoch: 'session-1',
        ),
        isTrue,
      );
      final replay = await Future.wait([
        database.ingestUnclassified(date, first),
        database.ingestUnclassified(date, first),
      ]);
      expect(replay, unorderedEquals([true, false]));
      expect(await database.recorded(), isFalse);
      expect(await database.historyRecorded(), isTrue);
      await expectLater(
        database.ingestUnclassified(date, (
          receipt: first.receipt,
          up: 4,
          down: 5,
        )),
        throwsStateError,
      );
      await expectLater(
        database.ingestUnclassified(date, (
          receipt: first.receipt,
          up: -1,
          down: 5,
        )),
        throwsArgumentError,
      );
      expect(
        await database.beginUnclassifiedEpoch(
          engine: 'mihomo',
          epoch: 'session-2',
        ),
        isTrue,
      );
      expect(
        await database.ingestUnclassified(date, (
          receipt: (engine: 'mihomo', epoch: 'session-2', sequence: 7),
          up: 3,
          down: 5,
        )),
        isTrue,
      );
      expect(
        await database.beginUnclassifiedEpoch(
          engine: 'sing-box',
          epoch: 'session-1',
        ),
        isTrue,
      );
      expect(
        await database.ingestUnclassified(date, (
          receipt: (engine: 'sing-box', epoch: 'session-1', sequence: 7),
          up: 3,
          down: 5,
        )),
        isTrue,
      );
      final totals = (await database.historyHours(20260301))[12]!;
      expect(totals.total, 24);
      expect(totals.proxy, 0);
      expect(totals.direct, 0);
      expect(totals.proxyPercent, isNull);
      expect(
        await database.ranking(UsageDimension.app, 20260301, 20260301),
        isEmpty,
      );
      expect(await database.ingestUnclassified(date, first), isFalse);
      expect(
        await database.beginUnclassifiedEpoch(
          engine: 'mihomo',
          epoch: 'session-1',
        ),
        isFalse,
      );
      await database.clearHistory();
      expect(await database.ingestUnclassified(date, first), isFalse);
      expect(
        await database.beginUnclassifiedEpoch(
          engine: 'sing-box',
          epoch: 'session-1',
        ),
        isFalse,
      );
      expect(await database.historyHours(20260301), isEmpty);
      expect(await database.historyDays(20260301, 20260301), isEmpty);
      expect(await database.historyRecorded(), isFalse);
    },
  );
}
