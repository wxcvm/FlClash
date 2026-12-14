import 'package:fl_clash/features/usage/usage_period.dart';
import 'package:fl_clash/features/usage/usage_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DateTime now;
  late UsageSession session;
  UsageRange range([UsagePeriod period = UsagePeriod.day, int offset = 0]) =>
      UsageRange(period, offset, now);

  UsageAmount? sum([UsagePeriod period = UsagePeriod.day, int offset = 0]) =>
      usageSum(session.bars(range(period, offset)));

  int? begin({bool available = true, bool onlyProxy = false}) =>
      session.beginRead(available: available, onlyProxy: onlyProxy);

  void sample(num? up, num? down, {int seconds = 1}) {
    now = now.add(Duration(seconds: seconds));
    final ticket = begin();
    if (ticket != null) session.finishRead(ticket, up: up, down: down);
  }

  setUp(() {
    now = DateTime(2026, 12, 14, 12);
    session = UsageSession(onlyProxy: false, now: () => now);
    addTearDown(session.dispose);
  });

  test('off by default; opening and a first snapshot cannot backfill', () {
    expect(begin(), isNull);
    sample(120000, 850000);
    expect(sum(), isNull);
    session.setEnabled(true);
    sample(200000, 960000);
    expect(sum(), isNull);
    sample(200040, 960020);
    expect(sum(), (up: 40, down: 20, covered: const Duration(seconds: 1)));
  });

  test('measured zero is distinct from an unobserved hour', () {
    session.setEnabled(true);
    sample(12, 34);
    sample(12, 34);
    final bars = session.bars(range());
    expect(bars, hasLength(24));
    expect(bars[11], isNull);
    expect(bars[12], (up: 0, down: 0, covered: const Duration(seconds: 1)));
  });

  test('calendar Monday, leap month and year rollover match the preview', () {
    now = DateTime(2027, 1, 3);
    expect(range(UsagePeriod.week).from, 20261228);
    expect(range(UsagePeriod.week).to, 20270103);
    expect(range(UsagePeriod.week).dateOfBar(4), DateTime(2027, 1));
    expect(range(UsagePeriod.month, 1).to, 20261231);
    now = DateTime(2024, 3);
    expect(range(UsagePeriod.month, 1).barCount, 29);
    expect(range(UsagePeriod.day, 1).to, 20240229);
  });

  test(
    'no extrapolation across a reset, long pause, backward or frozen clock',
    () {
      session.setEnabled(true);
      sample(12, 34);
      sample(11, 500);
      sample(100, 700, seconds: 4);
      sample(201, 701, seconds: -1);
      sample(240, 780, seconds: 0);
      expect(sum(), isNull);
      sample(244, 799);
      expect(sum(), (up: 4, down: 19, covered: const Duration(seconds: 1)));
    },
  );

  test('hour and midnight crossings drop the entire ambiguous interval', () {
    session.setEnabled(true);
    now = DateTime(2026, 12, 31, 22, 59, 58);
    sample(10, 20);
    sample(200, 300);
    expect(sum(), isNull);
    sample(202, 305);
    now = DateTime(2026, 12, 31, 23, 59, 58);
    sample(400, 502);
    sample(800, 705);
    expect(sum(), isNull);
    sample(804, 709);
    expect(sum()!.up, 4);
    expect(sum(UsagePeriod.month, 1)!.up, 2);
    expect(sum(UsagePeriod.week)!.up, 6);
    expect(sum(UsagePeriod.week)!.down, 9);
    expect(sum(UsagePeriod.week)!.covered, const Duration(seconds: 2));
  });

  test(
    'missing, invalid and malformed totals break continuity in both directions',
    () {
      session.setEnabled(true);
      for (final bad in <num?>[
        null,
        -1,
        1.5,
        double.nan,
        double.infinity,
        9007199254740992,
      ]) {
        session.interrupt();
        sample(0, 0);
        sample(bad, 10);
        sample(10, 20);
        sample(11, bad);
        sample(12, 22);
      }
      expect(sum(), isNull);
      sample(14, 25);
      expect(sum()!.down, 3);
    },
  );

  test('late results never restore an interrupted or cleared baseline', () {
    session.setEnabled(true);
    sample(100, 200);
    final late = begin()!;
    session.interrupt();
    session.finishRead(late, up: 120, down: 230);
    sample(150, 240);
    expect(sum(), isNull);
    sample(180, 241);
    final stale = begin()!;
    session.setEnabled(false);
    expect(sum(), isNull);
    session.setEnabled(true);
    session.finishRead(stale, up: 190, down: 271);
    sample(211, 307);
    expect(sum(), isNull);
  });

  test('scope changes pause rather than mix or silently broaden consent', () {
    session.setScope(true);
    session.setEnabled(true);
    final a = begin(onlyProxy: true)!;
    session.finishRead(a, up: 100, down: 200);
    final b = begin(onlyProxy: true)!;
    session.setScope(false);
    now = now.add(const Duration(seconds: 1));
    session.finishRead(b, up: 302, down: 402);
    expect(session.scopeChanged, isTrue);
    expect(begin(), isNull);
    expect(session.onlyProxy, isTrue);
    session.setScope(true);
    expect(session.scopeChanged, isFalse);
    expect(begin(), isNull);
    session.finishRead(begin(onlyProxy: true)!, up: 350, down: 456);
    expect(sum(), isNull);
  });

  test('no handover, hidden or failed-read gap is charged to the next run', () {
    session.setEnabled(true);
    sample(1, 2);
    expect(begin(available: false), isNull);
    sample(88, 99);
    expect(sum(), isNull);
    sample(90, 100);
    sample(null, null);
    sample(999, 9999);
    expect(sum(), (up: 2, down: 1, covered: const Duration(seconds: 1)));
    now = now.add(const Duration(seconds: 4));
    expect(session.receiving, isFalse);
  });

  test(
    'hourly data expires at the 62nd calendar boundary, including empty days',
    () {
      session.setEnabled(true);
      now = DateTime(2026, 7, 1, 12);
      final first = range();
      sample(10, 20);
      sample(30, 40);
      now = DateTime(2026, 8, 31, 12);
      expect(usageSum(session.bars(first))!.up, 20);
      now = DateTime(2026, 9, 1, 12);
      expect(usageSum(session.bars(first)), isNull);
      sample(100, 150);
      expect(session.hasEarlier(range()), isFalse);
    },
  );

  test(
    'an answer crossing an hour or delayed beyond the sample budget never seeds a delta',
    () {
      session.setEnabled(true);
      now = DateTime(2026, 12, 14, 12, 59, 59);
      final hour = begin()!;
      now = now.add(const Duration(seconds: 1));
      session.finishRead(hour, up: 10, down: 20);
      sample(80, 120);
      expect(sum(), isNull);
      final slow = begin()!;
      now = now.add(const Duration(seconds: 5));
      session.finishRead(slow, up: 90, down: 130);
      sample(250, 350);
      expect(sum(), isNull);
      sample(260, 362);
      expect(sum()!.up, 10);
    },
  );
}
