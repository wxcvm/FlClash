import 'package:fl_clash/features/usage/request_usage.dart';
import 'package:flutter_test/flutter_test.dart';

UsageObservation _row(
  String id, {
  DateTime? start,
  int up = 10,
  int down = 30,
  String app = 'browser',
  int uid = 0,
  String host = 'example.org',
  String ip = '',
  List<String> chains = const ['Alpha', 'Auto'],
}) => UsageObservation(
  id: id,
  start: start ?? DateTime(2026, 12, 13, 4),
  up: up,
  down: down,
  process: app,
  uid: uid,
  host: host,
  destinationIP: ip,
  chains: chains,
);

void main() {
  test('rolling days match detail sums across local boundaries and DST', () {
    for (final anchor in [
      DateTime(2026, 1, 1, 13),
      DateTime(2024, 3, 2),
      DateTime(2026, 3, 10),
      DateTime(2026, 11, 5),
    ]) {
      DateTime date(int offset) =>
          DateTime(anchor.year, anchor.month, anchor.day + offset);
      final snapshot = UsageSnapshot([
        for (var i = -7; i <= 1; i++)
          _row('row-$i', start: date(i).toUtc(), up: 7 + i, down: 10),
        _row('row-0', start: date(0), up: 50, down: 60),
        _row('invalid', start: date(-1), up: -17),
        _row(
          'late',
          start: date(1).subtract(const Duration(microseconds: 1)),
          up: 0,
          down: 0,
        ),
      ]);
      final days = snapshot.recentDays(anchor.toUtc());
      expect(days, hasLength(7));
      for (final (i, sum) in days.indexed) {
        final report = snapshot
            .report(UsageRange(UsagePeriod.day, date(i - 6)))
            .sum;
        expect(
          (sum.total, sum.count, sum.down, sum.up),
          (report.total, report.count, report.down, report.up),
        );
      }
      expect(days.last.total, 110);
      expect(days.last.count, 2);
      expect(days.first.total, 11);
    }
  });

  final day = UsageRange(UsagePeriod.day, DateTime(2026, 12, 13));
  test('intervals use local calendar boundaries, not rolling durations', () {
    final week = UsageRange(UsagePeriod.week, DateTime(2026, 1, 1, 18));
    expect(week.first, DateTime(2025, 12, 29));
    expect(week.last, DateTime(2026, 1, 4));
    expect(week.end, DateTime(2026, 1, 5));
    expect(week.bucketOf(DateTime(2025, 12, 28, 23, 59)), isNull);
    expect(week.bucketOf(week.first), 0);
    expect(week.bucketOf(week.last), 6);
    expect(week.bucketOf(week.end), isNull);
    expect(week.newer.older.first, week.first);
    expect(day.barCount, 24);
    expect(day.bucketOf(day.first.toUtc()), 0);
    expect(day.bucketOf(DateTime(2026, 12, 13, 23, 59).toUtc()), 23);
    expect(day.bucketOf(day.end), isNull);
  });

  test('month lengths and navigation honor leap years', () {
    final march = UsageRange(UsagePeriod.month, DateTime(2024, 3, 31));
    expect(march.barCount, 31);
    final leap = march.older;
    expect(leap.last, DateTime(2024, 2, 29));
    expect(leap.barCount, 29);
    expect(leap.dateOf(28), leap.last);
    expect(leap.bucketOf(DateTime(2024, 2, 29, 23, 59)), 28);
    expect(leap.newer.first, march.first);
    expect(UsageRange(UsagePeriod.month, DateTime(2025, 2)).barCount, 28);
    expect(leap.older.older.first, DateTime(2023, 12));
  });

  test('DST change does not move neighboring days into an hour slot', () {
    for (final date in [DateTime(2026, 3, 8), DateTime(2026, 11, 1)]) {
      final range = UsageRange(UsagePeriod.day, date);
      final next = DateTime(date.year, date.month, date.day + 1);
      expect(range.newer.first, next);
      expect(range.bucketOf(next.subtract(const Duration(minutes: 1))), 23);
      final hours = range.end.difference(range.first).inHours;
      for (var i = 0; i < hours; i++) {
        final instant = range.first.toUtc().add(Duration(hours: i));
        expect(range.bucketOf(instant), instant.toLocal().hour);
      }
    }
  });

  test('latest cumulative report replaces, never adds to prior totals', () {
    final snap = UsageSnapshot([
      _row('x'),
      _row('x', up: 23, down: 103),
      _row('x', start: day.older.first, up: 4, down: 5),
      _row(''),
      _row(''),
    ]);
    expect(snap.count, 4);
    expect(snap.earliest, day.older.first);
    final sum = snap.report(day).sum;
    expect((sum.count, sum.up, sum.down), (3, 43, 163));
    expect(snap.report(day.older).sum.total, 9);
    expect(snap.report(day).sum.total, sum.total);
  });

  test('exact host, IP, UID and exit identity; empty chain is not DIRECT', () {
    final snap = UsageSnapshot([
      _row('a', host: ' Foo.EXAMPLE.Co.UK. ', chains: ['DIRECT', 'Auto']),
      _row('b', host: 'foo.example.co.uk', chains: ['Named direct', 'DIRECT']),
      _row('c', host: '', ip: '2001:DB8::1', app: '', uid: 10002, chains: []),
      _row('d', host: '', app: '', chains: [' ', 'Group']),
    ]);
    final report = snap.report(day);
    final sum = report.sum;
    expect((sum.total, sum.direct, sum.named, sum.unknown), (160, 40, 40, 80));
    final hosts = report.ranking(UsageDimension.host);
    expect(hosts.first.name, 'foo.example.co.uk');
    expect(hosts.first.sum.total, 80);
    expect(hosts.map((row) => row.name), contains('2001:db8::1'));
    expect(
      report.ranking(UsageDimension.app).map((r) => r.name),
      containsAll(['browser', 'UID 10002', '']),
    );
    expect(
      report.ranking(UsageDimension.exit).map((r) => r.name),
      orderedEquals(['', 'DIRECT', 'Named direct']),
    );
  });

  test('hour and intersecting drill-downs do not narrow the context chart', () {
    final snap = UsageSnapshot([
      _row('a'),
      _row('b', start: DateTime(2026, 12, 13, 15), down: 252),
      _row('c', app: 'other'),
      _row('d', host: 'elsewhere.example'),
      _row('e', chains: ['Beta']),
    ]);
    final report = snap.report(
      day,
      selected: 4,
      filters: {
        UsageDimension.app: 'browser',
        UsageDimension.host: 'example.org',
      },
    );
    expect(report.bars[4].total, 80);
    expect(report.bars[15].total, 262);
    expect(report.sum.total, 80);
    expect(report.ranking(UsageDimension.app), isEmpty);
    expect(report.ranking(UsageDimension.exit).map((r) => r.name), [
      'Alpha',
      'Beta',
    ]);
    expect(snap.report(day, selected: 7).sum.count, 0);
    expect(() => snap.report(day, selected: 24), throwsRangeError);
    expect(() => snap.report(day, selected: -1), throwsRangeError);
  });

  test('empty feed, pending and malformed counters stay distinguishable', () {
    final empty = UsageSnapshot([]);
    expect(empty.earliest, isNull);
    expect(empty.report(day).sum.count, 0);
    final pending = UsageSnapshot([
      _row('a', up: 0, down: 0),
      _row('x', up: -4),
    ]);
    expect(pending.skipped, 1);
    final report = pending.report(day);
    expect(report.sum.count, 1);
    expect(report.sum.total, 0);
    expect(report.ranking(UsageDimension.host), isEmpty);
    final huge = UsageSnapshot([
      _row('invalid', up: 0x7fffffffffffffff, down: 1),
      _row('ok'),
      _row('too much', up: 0x7fffffffffffffff, down: 0),
    ]);
    expect(huge.skipped, 2);
    expect(huge.report(day).sum.total, 40);
  });

  test('2000 entries: every bar and ranking conserves observed bytes', () {
    final records = [
      for (var i = 0; i < 2000; i++)
        _row(
          'id-$i',
          up: i * 17,
          down: i * i,
          start: DateTime(2026, 12, 13, i % 24),
          app: 'p${i % 11}',
          host: 'host-$i.example',
          chains: switch (i % 3) {
            0 => ['DIRECT'],
            1 => ['Node-${i % 9}', 'Main'],
            _ => [],
          },
        ),
    ];
    final snap = UsageSnapshot(records);
    final report = snap.report(day);
    final total = records.fold(0, (n, r) => n + r.up + r.down);
    expect(report.sum.total, total);
    expect(report.sum.count, 2000);
    expect(report.sum.direct + report.sum.named + report.sum.unknown, total);
    expect(report.bars.fold(0, (n, bar) => n + bar.total), total);
    for (final dimension in UsageDimension.values) {
      final ranking = report.ranking(dimension);
      expect(ranking.fold(0, (n, row) => n + row.sum.total), total);
      for (var i = 1; i < ranking.length; i++) {
        expect(
          ranking[i - 1].sum.total,
          greaterThanOrEqualTo(ranking[i].sum.total),
        );
      }
    }
    expect(report.ranking(UsageDimension.host).length, 1999);
  });
}
