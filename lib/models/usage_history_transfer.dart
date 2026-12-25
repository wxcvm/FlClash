import 'dart:convert';
import 'dart:typed_data';

import 'package:fl_clash/models/usage_history.dart';

enum UsageHistoryTransferChannel { localFile, remoteBackup }

typedef UsageHistoryTransferHour = ({
  int day,
  int hour,
  UsageHistoryTotals totals,
});

const maxUsageHistoryTransferBytes = 8 * 1024 * 1024;
const maxUsageHistoryTransferHours = 24 * 366 * 10;
const _maxTransferTotal = 9007199254740991;
const _format = 'flclash-usage-hourly';
const _version = 1;

abstract final class UsageHistoryTransfer {
  static Uint8List encode(
    Iterable<UsageHistoryTransferHour> hours, {
    required UsageHistoryTransferChannel channel,
    bool approved = false,
  }) {
    _requireLocal(channel, approved);
    final sorted = _validate(hours);
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode([
          _format,
          _version,
          [
            for (final row in sorted)
              [
                row.day,
                row.hour,
                row.totals.proxyUp,
                row.totals.proxyDown,
                row.totals.directUp,
                row.totals.directDown,
                row.totals.unclassifiedUp,
                row.totals.unclassifiedDown,
              ],
          ],
        ]),
      ),
    );
    if (bytes.length > maxUsageHistoryTransferBytes) {
      throw const FormatException('History transfer exceeds size limit');
    }
    return bytes;
  }

  static List<UsageHistoryTransferHour> decode(
    Uint8List bytes, {
    required UsageHistoryTransferChannel channel,
    bool approved = false,
  }) {
    _requireLocal(channel, approved);
    if (bytes.length > maxUsageHistoryTransferBytes) {
      throw const FormatException('History transfer exceeds size limit');
    }
    _validateNesting(bytes);
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! List ||
        decoded.length != 3 ||
        decoded[0] != _format ||
        decoded[1] is! int ||
        decoded[1] != _version ||
        decoded[2] is! List) {
      throw const FormatException('Unsupported history transfer format');
    }
    final rows = decoded[2] as List;
    if (rows.length > maxUsageHistoryTransferHours) {
      throw const FormatException('Too many history hours');
    }
    return _validate(rows.map(_decodeHour));
  }

  static void _requireLocal(
    UsageHistoryTransferChannel channel,
    bool approved,
  ) {
    if (channel != UsageHistoryTransferChannel.localFile || !approved) {
      throw StateError('Explicit local history transfer approval required');
    }
  }

  static void _validateNesting(Uint8List bytes) {
    var depth = 0;
    for (final byte in bytes) {
      if (byte == 0x7b || byte == 0x7d) {
        throw const FormatException('History transfer has unexpected objects');
      }
      if (byte == 0x5b) depth++;
      if (byte == 0x5d) depth--;
      if (depth < 0 || depth > 3) {
        throw const FormatException('History transfer nesting invalid');
      }
    }
    if (depth != 0)
      throw const FormatException('History transfer nesting invalid');
  }

  static UsageHistoryTransferHour _decodeHour(Object? row) {
    if (row is! List ||
        row.length != 8 ||
        !row.every((value) => value is int)) {
      throw const FormatException('Invalid history hour');
    }
    final values = row.cast<int>();
    return (
      day: values[0],
      hour: values[1],
      totals: UsageHistoryTotals(
        proxyUp: values[2],
        proxyDown: values[3],
        directUp: values[4],
        directDown: values[5],
        unclassifiedUp: values[6],
        unclassifiedDown: values[7],
      ),
    );
  }

  static List<UsageHistoryTransferHour> _validate(
    Iterable<UsageHistoryTransferHour> rows,
  ) {
    final unique = <(int, int)>{};
    final result = <UsageHistoryTransferHour>[];
    var total = 0;
    for (final row in rows) {
      if (result.length >= maxUsageHistoryTransferHours ||
          !_validDay(row.day) ||
          row.hour < 0 ||
          row.hour > 23 ||
          !unique.add((row.day, row.hour))) {
        throw const FormatException('Invalid or duplicate history hour');
      }
      final values = [
        row.totals.proxyUp,
        row.totals.proxyDown,
        row.totals.directUp,
        row.totals.directDown,
        row.totals.unclassifiedUp,
        row.totals.unclassifiedDown,
      ];
      for (final value in values) {
        if (value < 0 || value > _maxTransferTotal - total) {
          throw const FormatException('History traffic totals out of range');
        }
        total += value;
      }
      result.add(row);
    }
    result.sort((a, b) {
      final ordered = a.day.compareTo(b.day);
      return ordered == 0 ? a.hour.compareTo(b.hour) : ordered;
    });
    return List.unmodifiable(result);
  }

  static bool _validDay(int day) {
    if (day < 19700101 || day > 99991231) return false;
    final year = day ~/ 10000;
    final month = day ~/ 100 % 100;
    final date = day % 100;
    final normalized = DateTime.utc(year, month, date);
    return normalized.year == year &&
        normalized.month == month &&
        normalized.day == date;
  }
}
