/// A view over the bounded Requests feed, not a second traffic collector.
///
/// Each row is a *cumulative* counter for one request. There is no timestamp
/// for its individual bytes. Attribute the entire latest value to the local
/// start time, never to the last screen refresh or to an estimated transfer.
enum UsagePeriod { day, week, month }

enum UsageDimension { app, host, exit }

/// Half-open local calendar interval. In particular a week does not always
/// last 168 hours, and December and January can share one week.
class UsageRange {
  factory UsageRange(UsagePeriod period, DateTime anchor) {
    final local = anchor.toLocal();
    final (y, m, d) = (local.year, local.month, local.day);
    final monday = d - local.weekday + DateTime.monday;
    final (first, end, count) = switch (period) {
      UsagePeriod.day => (DateTime(y, m, d), DateTime(y, m, d + 1), 24),
      UsagePeriod.week => (
        DateTime(y, m, monday),
        DateTime(y, m, monday + 7),
        7,
      ),
      UsagePeriod.month => (
        DateTime(y, m),
        DateTime(y, m + 1),
        DateTime(y, m + 1, 0).day,
      ),
    };
    return UsageRange._(period, first, end, count);
  }

  const UsageRange._(this.period, this.first, this.end, this.barCount);

  final UsagePeriod period;
  final DateTime first;
  final DateTime end;
  final int barCount;

  DateTime get last => DateTime(end.year, end.month, end.day - 1);

  UsageRange get older =>
      UsageRange(period, DateTime(first.year, first.month, first.day - 1));

  UsageRange get newer => UsageRange(period, end);

  /// A repeated hour in autumn shares a bar. A missing hour stays empty.
  int? bucketOf(DateTime start) {
    if (start.isBefore(first) || !start.isBefore(end)) {
      return null;
    }
    final local = start.toLocal();
    return switch (period) {
      UsagePeriod.day => local.hour,
      UsagePeriod.week => local.weekday - DateTime.monday,
      UsagePeriod.month => local.day - 1,
    };
  }

  DateTime dateOf(int index) => period == UsagePeriod.day
      ? first
      : DateTime(first.year, first.month, first.day + index);
}

/// Deliberately does not retain URLs, paths, headers, rules, or bodies.
class UsageObservation {
  UsageObservation({
    required this.id,
    required DateTime start,
    required this.up,
    required this.down,
    required String process,
    required int uid,
    required String host,
    required String destinationIP,
    required List<String> chains,
  }) : start = start.toLocal(),
       app = process.trim().isNotEmpty
           ? process.trim()
           : uid > 0
           ? 'UID $uid'
           : '',
       host = _host(host, destinationIP),
       // As in FIC's topology and request list, the exit comes first.
       // Missing does not mean DIRECT. A later name may be a group.
       exit = chains.firstOrNull?.trim() ?? '';

  final String id;
  final DateTime start;
  final int up;
  final int down;
  final String app;
  final String host;
  final String exit;

  static String _host(String host, String ip) {
    var value = host.trim().toLowerCase();
    if (value.endsWith('.')) {
      value = value.substring(0, value.length - 1);
    }
    // Do not guess a registrable domain by chopping off labels.
    return value.isEmpty ? ip.trim().toLowerCase() : value;
  }

  String name(UsageDimension dimension) => switch (dimension) {
    UsageDimension.app => app,
    UsageDimension.host => host,
    UsageDimension.exit => exit,
  };
}

class UsageSum {
  int _count = 0;
  int _up = 0;
  int _down = 0;
  int _direct = 0;
  int _unknown = 0;

  int get count => _count;
  int get up => _up;
  int get down => _down;
  int get total => _up + _down;

  /// Exit *labels*, not inferred proxy types. A user-defined named adapter
  /// could itself be direct; a missing chain need not be a proxy either.
  int get direct => _direct;
  int get unknown => _unknown;
  int get named => total - direct - unknown;

  void _add(UsageObservation row) {
    _count++;
    _up += row.up;
    _down += row.down;
    if (row.exit == 'DIRECT') {
      _direct += row.up + row.down;
    } else if (row.exit.isEmpty) {
      _unknown += row.up + row.down;
    }
  }
}

typedef UsageRank = ({String name, UsageSum sum});

class UsageReport {
  UsageReport._(this.bars, this.sum, this._groups, this.scopeBytes);

  final List<UsageSum> bars;
  final UsageSum sum;
  final Map<UsageDimension, Map<String, UsageSum>> _groups;

  /// All observed bytes for this exact period or selected bar, *before*
  /// app, host or exit filters. The chart, by contrast, is filtered and
  /// always spans the entire period, so it cannot supply this denominator.
  final int scopeBytes;

  List<UsageRank> ranking(UsageDimension dimension) {
    final groups = _groups[dimension];
    if (groups == null) {
      return const [];
    }
    return [
      for (final entry in groups.entries) (name: entry.key, sum: entry.value),
    ]..sort((a, b) {
      final bytes = b.sum.total.compareTo(a.sum.total);
      if (bytes != 0) {
        return bytes;
      }
      return a.name.compareTo(b.name);
    });
  }
}

class UsageSnapshot {
  /// Keep only the latest totals when replayed events have the same identity.
  /// A reused id with a different start time is a distinct request.
  factory UsageSnapshot(Iterable<UsageObservation> source) {
    final rows = <Object, UsageObservation>{};
    var anonymous = 0;
    var skipped = 0;
    for (final item in source) {
      if (item.up < 0 || item.down < 0 || item.up + item.down < 0) {
        skipped++;
        continue;
      }
      final id = item.id.trim();
      rows[id.isEmpty ? anonymous++ : (id, item.start)] = item;
    }
    DateTime? earliest;
    final valid = <UsageObservation>[];
    var bytes = 0;
    for (final row in rows.values) {
      // An invalid counter must never wrap the aggregates into negatives.
      final next = bytes + (row.up + row.down);
      if (next < bytes) {
        skipped++;
        continue;
      }
      bytes = next;
      if (earliest == null || row.start.isBefore(earliest)) {
        earliest = row.start;
      }
      valid.add(row);
    }
    return UsageSnapshot._(valid, earliest, skipped);
  }

  const UsageSnapshot._(this._rows, this.earliest, this.skipped);

  final List<UsageObservation> _rows;
  final DateTime? earliest;
  final int skipped;

  int get count => _rows.length;

  /// Seven local calendar days ending today, irrespective of week boundaries.
  /// The ring can evict rows: a missing day is not evidence of zero traffic.
  List<UsageSum> recentDays(DateTime anchor) {
    final now = anchor.toLocal();
    final first = DateTime(now.year, now.month, now.day - 6);
    final end = DateTime(now.year, now.month, now.day + 1);
    final days = List.generate(7, (_) => UsageSum());
    for (final row in _rows) {
      if (row.start.isBefore(first) || !row.start.isBefore(end)) continue;
      final offset = (now.weekday - row.start.weekday) % 7;
      days[6 - offset]._add(row);
    }
    return days;
  }

  /// The chart always spans the full range. Figures and rankings reflect
  /// one selected hour/day when requested. Each drill-down intersects, never
  /// unions, its app, host and exit filters.
  UsageReport report(
    UsageRange range, {
    int? selected,
    Map<UsageDimension, String> filters = const {},
  }) {
    if (selected != null) {
      RangeError.checkValueInInterval(selected, 0, range.barCount - 1);
    }
    final bars = List.generate(range.barCount, (_) => UsageSum());
    final sum = UsageSum();
    var scopeBytes = 0;
    final groups = {
      for (final dimension in UsageDimension.values)
        if (!filters.containsKey(dimension)) dimension: <String, UsageSum>{},
    };
    for (final row in _rows) {
      final index = range.bucketOf(row.start);
      if (index == null) continue;
      final inScope = selected == null || index == selected;
      if (inScope) scopeBytes += row.up + row.down;
      if (filters.entries.any((f) => row.name(f.key) != f.value)) {
        continue;
      }
      bars[index]._add(row);
      if (!inScope) {
        continue;
      }
      sum._add(row);
      if (row.up == 0 && row.down == 0) {
        continue;
      }
      for (final entry in groups.entries) {
        final name = row.name(entry.key);
        (entry.value[name] ??= UsageSum())._add(row);
      }
    }
    return UsageReport._(bars, sum, groups, scopeBytes);
  }
}
