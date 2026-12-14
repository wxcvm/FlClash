import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'usage_period.dart';

typedef UsageHistoryDay = ({DateTime date, bool onlyProxy, int up, int down});
typedef _DayScope = ({int day, bool onlyProxy});

/// Local daily aggregates only. No app, host, node, account, or exact times.
final class UsageHistory extends ChangeNotifier {
  UsageHistory({
    required Future<String?> Function() read,
    required Future<void> Function(String) write,
    DateTime Function()? now,
    Duration saveDelay = const Duration(seconds: 12),
  }) : _read = read,
       _write = write,
       _now = now ?? DateTime.now,
       _saveDelay = saveDelay {
    ready = _load();
  }

  static const daysToKeep = 62;
  static const _limit = 9007199254740991;
  static const maxDocumentLength = 24000;

  final Future<String?> Function() _read;
  final Future<void> Function(String) _write;
  final DateTime Function() _now;
  final Duration _saveDelay;
  final _rows = <_DayScope, UsageHistoryDay>{};
  late final Future<void> ready;
  Timer? _timer;
  Future<void> _tail = Future<void>.value();
  var _enabled = false;
  var _busy = true;
  var _unreadable = false;
  var _writeFailed = false;
  var _paused = false;
  var _stopPending = false;
  var _disposed = false;
  var _dirty = false;
  int _generation = 0;
  DateTime? _collectAfter;

  bool get enabled => _enabled;
  bool get busy => _busy;
  bool get unreadable => _unreadable;
  bool get writeFailed => _writeFailed;

  List<UsageHistoryDay> get days =>
      [
        for (final item in _rows.values)
          if (_inWindow(usageDay(item.date))) item,
      ]..sort((a, b) {
        final byDate = b.date.compareTo(a.date);
        return byDate != 0
            ? byDate
            : (a.onlyProxy ? 1 : 0).compareTo(b.onlyProxy ? 1 : 0);
      });

  bool _inWindow(int day) {
    final now = _now();
    final first = DateTime(now.year, now.month, now.day - daysToKeep + 1);
    return day >= usageDay(first) && day <= usageDay(now);
  }

  static DateTime _date(int day) {
    final y = day ~/ 10000;
    final value = DateTime(y, day ~/ 100 % 100, day % 100);
    if (y < 2000 || usageDay(value) != day) throw const FormatException();
    return value;
  }

  static bool _valid(int up, int down) =>
      up >= 0 && down >= 0 && up <= _limit && down <= _limit - up;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _load() async {
    try {
      final raw = await _read();
      if (_disposed || raw == null) return;
      if (raw.length > maxDocumentLength) throw const FormatException();
      if (jsonDecode(raw) case {
        'v': 1,
        'enabled': final bool enabled,
        'days': final List data,
      } when data.length <= daysToKeep * 2) {
        final checked = <_DayScope, UsageHistoryDay>{};
        for (final row in data) {
          if (row case [
            final int day,
            final bool onlyProxy,
            final int up,
            final int down,
          ] when _valid(up, down)) {
            final date = _date(day);
            if (!_inWindow(day)) {
              _dirty = true;
              continue;
            }
            final key = (day: day, onlyProxy: onlyProxy);
            if (checked.containsKey(key)) throw const FormatException();
            checked[key] = (
              date: date,
              onlyProxy: onlyProxy,
              up: up,
              down: down,
            );
          } else {
            throw const FormatException();
          }
        }
        _rows.addAll(checked);
        _enabled = enabled;
        _collectAfter = _now();
      } else {
        throw const FormatException();
      }
    } catch (_) {
      _dirty = false;
      _unreadable = true;
    } finally {
      _busy = false;
      _notify();
    }
    if (_dirty && !_disposed) _deferWrite();
  }

  /// Called only after the existing foreground counter accepted a delta.
  void collect(
    DateTime at, {
    required DateTime since,
    required bool onlyProxy,
    required int up,
    required int down,
  }) {
    if (_disposed || !_enabled || _busy || _paused || !_valid(up, down)) return;
    if (_collectAfter case final cutoff? when since.isBefore(cutoff)) return;
    final day = usageDay(at);
    if (!_inWindow(day)) return;
    _rows.removeWhere((key, _) => !_inWindow(key.day));
    final key = (day: day, onlyProxy: onlyProxy);
    final old = _rows[key];
    final sumUp = (old?.up ?? 0) + up;
    final sumDown = (old?.down ?? 0) + down;
    if (!_valid(sumUp, sumDown)) return;
    _rows[key] = (
      date: DateTime(at.year, at.month, at.day),
      onlyProxy: onlyProxy,
      up: sumUp,
      down: sumDown,
    );
    _dirty = true;
    _deferWrite();
  }

  void _deferWrite() {
    _timer ??= Timer(_saveDelay, () {
      _timer = null;
      unawaited(flush());
    });
  }

  String _encode(bool enabled, {bool clear = false}) => jsonEncode({
    'v': 1,
    'enabled': enabled,
    'days': [
      if (!clear)
        for (final row in days)
          [usageDay(row.date), row.onlyProxy, row.up, row.down],
    ],
  });

  Future<void> flush() {
    if (_disposed || _busy || _unreadable || _paused || !_dirty) return _tail;
    _timer?.cancel();
    _timer = null;
    final generation = _generation;
    return _tail = _tail.then((_) async {
      if (_disposed || generation != _generation || !_dirty) return;
      _dirty = false;
      final value = _encode(_enabled);
      try {
        await _write(value);
        if (generation == _generation) _writeFailed = false;
      } catch (_) {
        if (generation == _generation) {
          _dirty = true;
          _writeFailed = true;
        }
      }
      _notify();
    });
  }

  Future<void> setEnabled(bool value) => _change(value);
  Future<void> clear() => _change(_enabled && !_stopPending, clear: true);

  Future<void> _change(bool value, {bool clear = false}) async {
    if (_disposed || _busy || (_unreadable && !clear)) return;
    _busy = true;
    _timer?.cancel();
    _timer = null;
    _generation++;
    _notify();
    final operation = _tail.then((_) async {
      if (_disposed) return;
      try {
        await _write(_encode(value, clear: clear));
        _enabled = value;
        _collectAfter = _now();
        _unreadable = false;
        _writeFailed = false;
        _paused = false;
        _stopPending = false;
        _dirty = false;
        if (clear) _rows.clear();
      } catch (_) {
        _writeFailed = true;
        // A failed opt-out must not keep recording in this process.
        if (!value || clear) _paused = true;
        if (!value && !clear) _stopPending = true;
      }
    });
    _tail = operation;
    await operation;
    _busy = false;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
