import 'package:flutter/foundation.dart';

import 'usage_history.dart';
import 'usage_period.dart';

/// Missing coverage is null. A measured interval with no bytes is not missing.
typedef UsageAmount = ({int up, int down, Duration covered});

UsageAmount? usageSum(Iterable<UsageAmount?> values) {
  var up = 0;
  var down = 0;
  var covered = Duration.zero;
  for (final part in values.nonNulls) {
    up += part.up;
    down += part.down;
    covered += part.covered;
  }
  return covered == Duration.zero
      ? null
      : (up: up, down: down, covered: covered);
}

typedef _Reading = ({DateTime time, int up, int down});

/// Short-lived, opt-in hourly deltas of the existing traffic.total snapshots.
/// No storage, identifiers, individual connections, background jobs or extra RPC.
class UsageSession extends ChangeNotifier {
  UsageSession({
    required bool onlyProxy,
    DateTime Function()? now,
    this.history,
  }) : _configuredScope = onlyProxy,
       _now = now ?? DateTime.now;

  static const retentionDays = 62;
  static const _maxGap = Duration(seconds: 3);
  final DateTime Function() _now;
  final UsageHistory? history;
  final _hours = <int, Map<int, UsageAmount>>{};
  bool _enabled = false;
  bool _configuredScope;
  bool? _consentedScope;
  _Reading? _previous;
  int _serial = 0;
  ({int id, DateTime at})? _pending;
  int? _lastDay;

  DateTime get now => _now();
  bool get enabled => _enabled;
  bool hasEarlier(UsageRange range) {
    _trim(now);
    return _hours.keys.any((day) => day < range.from);
  }

  bool get onlyProxy => _consentedScope ?? _configuredScope;
  bool get scopeChanged => enabled && _consentedScope != _configuredScope;
  bool get receiving {
    final previous = _previous;
    if (previous == null) return false;
    final age = now.difference(previous.time);
    return !age.isNegative && age <= _maxGap;
  }

  void setEnabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    _hours.clear();
    _lastDay = null;
    _consentedScope = value ? _configuredScope : null;
    interrupt();
  }

  /// Never broaden a proxy-only opt-in when a general setting changes.
  void setScope(bool onlyProxy) {
    if (onlyProxy == _configuredScope) return;
    _configuredScope = onlyProxy;
    interrupt();
  }

  /// A foreground, owner or runtime transition ends even an in-flight interval.
  void interrupt() {
    _previous = null;
    _pending = null;
    notifyListeners();
  }

  int? beginRead({required bool available, required bool onlyProxy}) {
    if (!enabled || scopeChanged || !available || onlyProxy != this.onlyProxy) {
      if (_previous != null || _pending != null) interrupt();
      return null;
    }
    final id = ++_serial;
    _pending = (id: id, at: now);
    return id;
  }

  static bool _valid(num? n) =>
      n != null &&
      n.isFinite &&
      n >= 0 &&
      n <= 9007199254740991 &&
      n == n.toInt();

  void finishRead(int ticket, {required num? up, required num? down}) {
    final pending = _pending;
    if (pending == null || pending.id != ticket) return;
    _pending = null;
    final time = now;
    final wait = time.difference(pending.at);
    if (!_valid(up) ||
        !_valid(down) ||
        wait.isNegative ||
        wait > _maxGap ||
        pending.at.timeZoneOffset != time.timeZoneOffset ||
        pending.at.hour != time.hour ||
        usageDay(pending.at) != usageDay(time)) {
      interrupt();
      return;
    }
    _trim(time);
    final day = usageDay(time);
    final current = (time: time, up: up!.toInt(), down: down!.toInt());
    final previous = _previous;
    _previous = current;
    if (previous != null) _add(day, previous, current);
    notifyListeners();
  }

  void _add(int day, _Reading previous, _Reading current) {
    final time = current.time;
    final elapsed = time.difference(previous.time);
    final up = current.up - previous.up;
    final down = current.down - previous.down;
    // Drop the whole uncertain interval. Never invent hourly splits, bridge
    // pauses, or add a fresh counter as if it started at zero.
    if (elapsed <= Duration.zero ||
        elapsed > _maxGap ||
        time.timeZoneOffset != previous.time.timeZoneOffset ||
        day != usageDay(previous.time) ||
        time.hour != previous.time.hour ||
        up < 0 ||
        down < 0) {
      return;
    }
    final hours = _hours[day] ??= {};
    final old = hours[time.hour];
    final nextUp = (old?.up ?? 0) + up;
    final nextDown = (old?.down ?? 0) + down;
    // Even the sum over all 744 possible slots must fit in a signed int.
    if (nextUp + nextDown > 9007199254740991) return;
    hours[time.hour] = (
      up: nextUp,
      down: nextDown,
      covered: (old?.covered ?? Duration.zero) + elapsed,
    );
    history?.collect(
      time,
      since: previous.time,
      onlyProxy: onlyProxy,
      up: up,
      down: down,
    );
  }

  void _trim(DateTime time) {
    final day = usageDay(time);
    if (day != _lastDay) {
      final first = usageDay(
        DateTime(time.year, time.month, time.day - retentionDays + 1),
      );
      _hours.removeWhere((key, _) => key < first || key > day);
      _lastDay = day;
    }
  }

  List<UsageAmount?> bars(UsageRange range) {
    _trim(now);
    return List.generate(range.barCount, (index) {
      final day = usageDay(range.dateOfBar(index));
      final hours = _hours[day];
      if (hours == null) return null;
      return range.period == UsagePeriod.day
          ? hours[index]
          : usageSum(hours.values);
    });
  }

  @override
  void dispose() {
    _enabled = false;
    _pending = null;
    _previous = null;
    _hours.clear();
    super.dispose();
  }
}
