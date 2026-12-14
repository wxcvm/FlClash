import 'package:fl_clash/features/usage/request_usage.dart';
import 'package:fl_clash/features/usage/tracker_usage.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final today = DateTime(2026, 12, 14, 11);

  TrackerInfo tracker(
    String id, {
    String process = '',
    String host = '',
    String ip = '',
    List<String> exits = const [],
    int up = 25,
  }) => TrackerInfo(
    id: id,
    start: today,
    upload: up,
    download: 0,
    metadata: Metadata(process: process, host: host, destinationIP: ip),
    chains: exits,
    rule: 'fixture',
    rulePayload: '',
  );

  test('rankings keep process names and host/IP, not file paths or URLs', () {
    final report = recentTrackerUsage([
      tracker(
        'a',
        process: r'C:\Users\sample\music.exe',
        host: 'https://someone:pass@example.test/private?token=x',
        ip: '192.0.2.1',
        exits: ['Node A', 'Group'],
      ),
      tracker(
        'b',
        process: '/home/sample/browser',
        host: 'EXAMPLE.TEST.',
        exits: const ['DIRECT'],
      ),
      tracker('c', process: '', ip: '2001:db8::1'),
    ]).report(UsageRange(UsagePeriod.day, today));
    expect(report.ranking(UsageDimension.app).map((r) => r.name), [
      '',
      'browser',
      'music.exe',
    ]);
    expect(report.ranking(UsageDimension.host).map((r) => r.name), [
      '192.0.2.1',
      '2001:db8::1',
      'example.test',
    ]);
    expect(report.ranking(UsageDimension.exit).map((r) => r.name), [
      '',
      'DIRECT',
      'Node A',
    ]);
    expect(report.sum.direct, 25);
    expect(report.sum.unknown, 25);
  });

  test('only newest retained rows within the display cap are analyzed', () {
    final source = [
      tracker('old', host: 'not-in-snapshot.example', up: 90000),
      for (var i = 0; i < recentUsageLimit; i++)
        tracker('r$i', host: 'kept.example', up: 1),
    ];
    final snap = recentTrackerUsage(source);
    final result = snap.report(UsageRange(UsagePeriod.day, today));
    expect(snap.count, recentUsageLimit);
    expect(result.sum.total, recentUsageLimit);
    expect(result.ranking(UsageDimension.host).single.name, 'kept.example');
  });
}
