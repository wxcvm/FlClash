import 'dart:math';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/features.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

TrackerInfo _row(
  String id,
  int second,
  int download, {
  int upload = 0,
  int? speed,
  int? upSpeed,
}) => TrackerInfo(
  id: id,
  metadata: const Metadata(network: 'tcp', host: 'sample.test'),
  start: DateTime.utc(2026, 1, 1, 0, 0, second),
  upload: upload,
  download: download,
  uploadSpeed: upSpeed,
  downloadSpeed: speed,
  rule: 'MATCH',
  rulePayload: '',
  chains: const ['DIRECT'],
);

List<String> _topFirst(ConnectionRows rows) => [
  for (var i = rows.length - 1; i >= 0; i--)
    if (rows.rowAt(i) case MinuteRecord(:final item)) item,
];

void main() {
  test('ordering adapts to status without losing the requested sort', () {
    final filters = connectionFilters();
    addTearDown(filters.dispose);
    expect(filters.orders, [ConnectionOrder.time, ConnectionOrder.total]);
    filters
      ..status = ConnectionStatus.active
      ..order = ConnectionOrder.speed;
    expect(filters.shownOrder, ConnectionOrder.speed);
    filters.status = ConnectionStatus.all;
    expect(filters.shownOrder, ConnectionOrder.total);
    filters.status = ConnectionStatus.failed;
    expect(filters.shownOrder, ConnectionOrder.time);
    expect(filters.orders, isEmpty);
    expect(filters.mergesRepeats, isTrue);
    filters.status = ConnectionStatus.active;
    expect(filters.shownOrder, ConnectionOrder.speed);
  });

  test(
    'totals include upload, handle ties, remove minute headers and keep stable string keys',
    () {
      final rows = ConnectionRows();
      addTearDown(rows.dispose);
      final log = ConnectionLog(12).open([
        _row('first', 0, 640, upload: 160),
        _row('same', 0, 800),
        _row('last', 61, 200),
      ]);
      rows.follow(log);
      expect(rows.length, 5);
      rows.showWhere(null, order: ConnectionOrder.total);
      expect(rows.length, 3);
      expect(_topFirst(rows), ['same', 'first', 'last']);
      expect(rows.indexOfKey(rows.keyOf('same')), 2);
      expect(rows.indexOfKey(const MinuteHeader(0, '', 0).key), isNull);
      rows.update(log.updateTraffic({'last': (upload: 1000, download: 200)}));
      expect(_topFirst(rows), ['last', 'same', 'first']);
      expect(rows.indexOfKey(rows.keyOf('same')), 1);
      rows.showWhere(null);
      expect(rows.length, 5);
      expect(_topFirst(rows), ['last', 'same', 'first']);
    },
  );

  test(
    'speed reacts to fresh traffic only, holds while hovered and releases even without new rows',
    () {
      final rows = ConnectionRows();
      addTearDown(rows.dispose);
      final a = _row('slow', 0, 900, speed: 1);
      final b = _row('up', 1, 20, upSpeed: 9);
      final c = _row('idle', 2, 800);
      var log = ConnectionLog(20).open([a, b, c]);
      rows
        ..follow(log)
        ..showWhere((item) => item.isActive, order: ConnectionOrder.speed);
      expect(_topFirst(rows), ['up', 'slow', 'idle']);
      rows.hovered = true;
      log = log.sync([
        a.copyWith(downloadSpeed: 20),
        b,
        c,
      ], DateTime.utc(2026, 1, 2));
      rows.update(log);
      expect(_topFirst(rows), ['up', 'slow', 'idle']);
      rows.hovered = false;
      expect(_topFirst(rows), ['slow', 'up', 'idle']);
      log = log.close(['slow'], DateTime.utc(2026, 1, 3));
      rows.update(log);
      expect(_topFirst(rows), ['up', 'idle']);
      expect(rows.indexOfKey(rows.keyOf('slow')), isNull);
      expect(rows.shownActive.map((row) => row.id), ['up', 'idle']);
    },
  );

  test(
    'bulk updates preserve hovered ranks and release new rows with fresh totals',
    () {
      final rows = ConnectionRows();
      addTearDown(rows.dispose);
      var log = ConnectionLog(500).open([_row('a', 0, 30), _row('b', 1, 10)]);
      rows
        ..follow(log)
        ..showWhere(null, order: ConnectionOrder.total)
        ..hovered = true;
      log = log.updateTraffic({'b': (upload: 0, download: 90)}).open([
        for (var i = 0; i < 160; i++) _row('new$i', i + 5, 1),
      ]);
      rows.update(log);
      expect(_topFirst(rows), ['a', 'b']);
      rows.hovered = false;
      expect(rows.length, 162);
      expect(_topFirst(rows).take(2), ['b', 'a']);
      var changes = 0;
      rows.addListener(() => changes++);
      rows.update(log.updateTraffic({'b': (upload: 0, download: 100)}));
      expect(changes, 0);
    },
  );

  test('failed rows still merge after switching back from a ranked list', () {
    final rows = ConnectionRows();
    addTearDown(rows.dispose);
    const failure = ConnectionFailure(kind: ConnectionFailureKind.timeout);
    rows
      ..follow(
        ConnectionLog(10).open([
          for (var i = 0; i < 3; i++)
            _row(
              'fail$i',
              i,
              i,
            ).copyWith(closedAt: DateTime.utc(2026, 1, 2), failure: failure),
        ]),
      )
      ..showWhere(null, order: ConnectionOrder.total);
    rows.showWhere(
      ConnectionStatus.failed.holds,
      repeatKeyOf: trackerRepeatKeyOf,
    );
    expect(_topFirst(rows), ['fail2']);
    expect(rows.repeats, {'fail2': 3});
  });

  test(
    'ranked, filtered rows and reverse indexes match a fresh sort over mixed updates',
    () {
      final random = Random(73913);
      var log = ConnectionLog(340);
      final rows = ConnectionRows();
      addTearDown(rows.dispose);
      bool visible(TrackerInfo info) => int.parse(info.id.substring(1)).isEven;
      rows
        ..follow(log)
        ..showWhere(visible, order: ConnectionOrder.total);
      for (var round = 0; round < 40; round++) {
        final count = round == 0 ? 220 : 8;
        log = log.open([
          for (var i = 0; i < count; i++)
            _row('r${round * 300 + i}', round * 300 + i, random.nextInt(512)),
        ]);
        log = log.updateTraffic({
          for (final entry in log.list)
            if (random.nextBool())
              entry.id: (
                upload: random.nextInt(300),
                download: random.nextInt(200),
              ),
        });
        if (round % 4 == 0) {
          log = log.close(
            log.list.where((row) => row.isActive).take(23).map((row) => row.id),
            DateTime.utc(2026, 1, 3),
          );
        }
        rows.update(log);
        final sorted = log.list.where(visible).toList()
          ..sort((a, b) {
            final score = (b.download + b.upload).compareTo(
              a.download + a.upload,
            );
            return score != 0 ? score : b.start.compareTo(a.start);
          });
        expect(
          _topFirst(rows),
          sorted.map((row) => row.id),
          reason: 'round $round',
        );
        for (final (i, row) in sorted.indexed) {
          expect(rows.indexOfKey(rows.keyOf(row.id)), sorted.length - 1 - i);
        }
      }
      rows.follow(ConnectionLog(1));
      expect(rows.length, 0);
    },
  );
}
