import 'dart:convert';
import 'dart:typed_data';

import 'package:fl_clash/models/usage_history.dart';
import 'package:fl_clash/models/usage_history_transfer.dart';
import 'package:flutter_test/flutter_test.dart';

const local = UsageHistoryTransferChannel.localFile;
const remote = UsageHistoryTransferChannel.remoteBackup;
const fixture = (
  day: 20260301,
  hour: 12,
  totals: UsageHistoryTotals(
    proxyUp: 40,
    proxyDown: 60,
    directUp: 2,
    directDown: 3,
    unclassifiedUp: 7,
    unclassifiedDown: 8,
  ),
);

Uint8List bytes(Object? value) =>
    Uint8List.fromList(utf8.encode(jsonEncode(value)));

void main() {
  test('explicit local approval is required in both directions', () {
    final archive = UsageHistoryTransfer.encode(
      [fixture],
      channel: local,
      approved: true,
    );
    expect(
      () => UsageHistoryTransfer.encode([fixture], channel: local),
      throwsStateError,
    );
    expect(
      () => UsageHistoryTransfer.encode(
        [fixture],
        channel: remote,
        approved: true,
      ),
      throwsStateError,
    );
    expect(
      () => UsageHistoryTransfer.decode(archive, channel: local),
      throwsStateError,
    );
    expect(
      () =>
          UsageHistoryTransfer.decode(archive, channel: remote, approved: true),
      throwsStateError,
    );
  });

  test('only hourly aggregates round trip, with route uncertainty intact', () {
    final archive = UsageHistoryTransfer.encode(
      [fixture],
      channel: local,
      approved: true,
    );
    expect(jsonDecode(utf8.decode(archive)), [
      'flclash-usage-hourly',
      1,
      [
        [20260301, 12, 40, 60, 2, 3, 7, 8],
      ],
    ]);
    final restored = UsageHistoryTransfer.decode(
      archive,
      channel: local,
      approved: true,
    ).single;
    expect(restored.day, fixture.day);
    expect(restored.hour, fixture.hour);
    expect(restored.totals.classifiedTotal, 105);
    expect(restored.totals.unclassified, 15);
    expect(restored.totals.total, 120);
    expect(restored.totals.proxyPercent, isNull);
  });

  test('duplicate hourly bins cannot be merged or silently added', () {
    final row = [20260301, 12, 1, 2, 3, 4, 5, 6];
    expect(
      () => UsageHistoryTransfer.encode(
        [fixture, fixture],
        channel: local,
        approved: true,
      ),
      throwsFormatException,
    );
    expect(
      () => UsageHistoryTransfer.decode(
        bytes([
          'flclash-usage-hourly',
          1,
          [row, row],
        ]),
        channel: local,
        approved: true,
      ),
      throwsFormatException,
    );
  });

  test('hour and date ordering is deterministic', () {
    const earlier = (
      day: 20240229,
      hour: 0,
      totals: UsageHistoryTotals(proxyUp: 1),
    );
    final a = UsageHistoryTransfer.encode(
      [fixture, earlier],
      channel: local,
      approved: true,
    );
    final b = UsageHistoryTransfer.encode(
      [earlier, fixture],
      channel: local,
      approved: true,
    );
    expect(a, b);
    final rows = UsageHistoryTransfer.decode(a, channel: local, approved: true);
    expect(rows.map((row) => row.day), [20240229, 20260301]);
    expect(() => rows.clear(), throwsUnsupportedError);
  });

  test(
    'rejects malformed versions, unexpected metadata, invalid numeric bins',
    () {
      final invalid = <Object?>[
        ['flclash-usage-hourly', 2, []],
        ['flclash-usage-hourly', 1.0, []],
        ['flclash-usage-hourly', 1, [], 'unexpected'],
        [
          'flclash-usage-hourly',
          1,
          [
            [20260229, 0, 1, 0, 0, 0, 0, 0],
          ],
        ],
        [
          'flclash-usage-hourly',
          1,
          [
            [20260301, 24, 1, 0, 0, 0, 0, 0],
          ],
        ],
        [
          'flclash-usage-hourly',
          1,
          [
            [20260301, 0, -1, 0, 0, 0, 0, 0],
          ],
        ],
        [
          'flclash-usage-hourly',
          1,
          [
            [20260301, 0, 1.0, 0, 0, 0, 0, 0],
          ],
        ],
        [
          'flclash-usage-hourly',
          1,
          [
            [20260301, 0, 1, 0, 0, 0, 0, 0, 'synthetic name'],
          ],
        ],
        [
          'flclash-usage-hourly',
          1,
          [
            {'metadata': 'synthetic'},
          ],
        ],
        [
          'flclash-usage-hourly',
          1,
          [
            [20260301, 0, 9007199254740991, 1, 0, 0, 0, 0],
          ],
        ],
        [
          'flclash-usage-hourly',
          1,
          [
            [20260301, 0, 9007199254740991, 0, 0, 0, 0, 0],
            [20260301, 1, 1, 0, 0, 0, 0, 0],
          ],
        ],
        [
          'flclash-usage-hourly',
          1,
          [
            [
              [[]],
            ],
          ],
        ],
      ];
      for (final doc in invalid) {
        expect(
          () => UsageHistoryTransfer.decode(
            bytes(doc),
            channel: local,
            approved: true,
          ),
          throwsFormatException,
        );
      }
    },
  );

  test('oversized transfer fails before decoding', () {
    expect(
      () => UsageHistoryTransfer.decode(
        Uint8List(maxUsageHistoryTransferBytes + 1),
        channel: local,
        approved: true,
      ),
      throwsFormatException,
    );
    expect(
      () => UsageHistoryTransfer.decode(
        Uint8List.fromList([0xff]),
        channel: local,
        approved: true,
      ),
      throwsFormatException,
    );
  });
}
