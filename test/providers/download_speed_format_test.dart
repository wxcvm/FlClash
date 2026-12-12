import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/download_speed.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a probe reason is not a ranked zero or a successful throughput', () {
    expect(downloadProbeIssue({'bytes-per-second': 100000}), isNull);
    expect(downloadProbeIssue({'error': 'timeout', 'stage': 'dns'}), 'DNS');
    expect(downloadProbeIssue({'error': 'failed', 'stage': 'tls'}), 'TLS');
    expect(
      downloadProbeIssue({'error': 'http', 'http-status': 403}),
      'HTTP 403',
    );
    expect(
      downloadProbeIssue({
        'error': 'insufficient-sample',
        'bytes-per-second': 0,
        'observed-bytes-per-second': 32768,
      }),
      'insufficient-sample',
    );
    expect(isValidDownloadProbeUrl(''), isTrue);
    expect(isValidDownloadProbeUrl('https://example.test/sample'), isTrue);
    expect(isValidDownloadProbeUrl('http://example.test/sample'), isFalse);
    expect(
      isValidDownloadProbeUrl('https://user@example.test/sample'),
      isFalse,
    );
  });

  test('an absent uplink pauses sampling and failover but expires', () {
    final now = DateTime(2026);
    final health = {
      'state': 'inconclusive',
      'reason': 'no-uplink',
      'dns': 'untested',
      'checked-at': now.millisecondsSinceEpoch,
    };
    for (final recent in [false, true]) {
      expect(
        networkHealthGate(health, now, requireRecent: recent),
        NetworkHealthGate.wait,
      );
      expect(
        networkHealthGate(
          health,
          now.add(const Duration(seconds: 30)),
          requireRecent: recent,
        ),
        NetworkHealthGate.refresh,
      );
    }
    expect(
      networkHealthGate({'state': 'reachable'}, now),
      NetworkHealthGate.allow,
    );
  });

  test('DNS failure pauses automatic selection until rechecked', () {
    final now = DateTime(2026);
    final health = {
      'state': 'dns-failure',
      'dns': 'failed',
      'checked-at': now.millisecondsSinceEpoch,
    };
    expect(networkHealthGate(health, now), NetworkHealthGate.wait);
    expect(
      networkHealthGate(health, now.add(const Duration(seconds: 29))),
      NetworkHealthGate.wait,
    );
    expect(
      networkHealthGate(health, now.add(const Duration(seconds: 30))),
      NetworkHealthGate.refresh,
    );
    final checking = {...health, 'state': 'checking'};
    expect(
      networkHealthGate(checking, now.add(const Duration(seconds: 30))),
      NetworkHealthGate.wait,
    );
    expect(
      networkHealthGate(health, now.add(const Duration(minutes: 2))),
      NetworkHealthGate.refresh,
    );
    expect(
      networkHealthGate({
        'state': 'reachable',
        'dns': 'untested',
        'checked-at': now.millisecondsSinceEpoch,
      }, now),
      NetworkHealthGate.allow,
    );
  });

  test('failover requires a current diagnostic but keeps node checks', () {
    final now = DateTime(2026);
    expect(
      networkHealthGate({'state': 'idle'}, now, requireRecent: true),
      NetworkHealthGate.refresh,
    );
    expect(
      networkHealthGate({'state': 'checking'}, now),
      NetworkHealthGate.wait,
    );
    expect(
      networkHealthGate(
        {
          'state': 'inconclusive',
          'dns': 'untested',
          'checked-at': now.millisecondsSinceEpoch,
        },
        now,
        requireRecent: true,
      ),
      NetworkHealthGate.wait,
    );
    expect(
      networkHealthGate(
        {
          'state': 'route-unreachable',
          'dns': 'resolved',
          'checked-at': now.millisecondsSinceEpoch,
        },
        now,
        requireRecent: true,
      ),
      NetworkHealthGate.allow,
    );
  });

  test('IP endpoints do not need DNS to authorize node checks', () {
    final now = DateTime(2026);
    final health = {
      'state': 'route-unreachable',
      'dns': 'not-required',
      'checked-at': now.millisecondsSinceEpoch,
    };
    expect(
      networkHealthGate(health, now, requireRecent: true),
      NetworkHealthGate.allow,
    );
    expect(
      networkHealthGate(
        {...health, 'dns': 'untested'},
        now,
        requireRecent: true,
      ),
      NetworkHealthGate.wait,
    );
  });

  test('health checks require two failures and ignore unknown results', () {
    final health = NodeHealthHistory();
    final now = DateTime(2026);
    expect(health.record('A', 30, now), NodeHealthDecision.optimize);
    health.markOptimization(now);
    expect(health.record('A', -1, now), NodeHealthDecision.wait);
    expect(health.record('A', null, now), NodeHealthDecision.wait);
    expect(health.record('A', -2, now), NodeHealthDecision.failover);
    expect(health.samples['A'], (successes: 1, failures: 2));
    expect(health.record('B', -1, now), NodeHealthDecision.wait);
    health.reset();
    expect(health.samples, isEmpty);
    expect(health.record('A', -1, now), NodeHealthDecision.wait);
  });

  test('candidate observations leave incumbent failure streak unchanged', () {
    final history = NodeHealthHistory();
    final now = DateTime(2026);
    expect(history.record('A', -1, now), NodeHealthDecision.wait);
    history.observe('B', 40);
    history.observe('B', null);
    history.observe('B', 50);
    expect(history.samples['B'], (successes: 2, failures: 0));
    expect(history.record('A', -2, now), NodeHealthDecision.failover);
    history.reset();
    expect(history.samples, isEmpty);
  });

  test('recovery prefers reliable nodes and still explores unknown nodes', () {
    final candidates = automaticSpeedCandidates(
      ['fast', 'stable', 'unknown', 'next'],
      '',
      {'fast': 100000000},
      2,
      limit: 3,
      knownLimit: 1,
      health: {
        'fast': (successes: 0, failures: 2),
        'stable': (successes: 2, failures: 0),
      },
    );
    expect(candidates, ['stable', 'unknown', 'next']);
  });

  test('candidate limit also applies to preferred known nodes', () {
    expect(
      automaticSpeedCandidates(
        ['A', 'B', 'C'],
        'A',
        {'B': 10, 'C': 20},
        0,
        limit: 1,
      ),
      ['A'],
    );
    expect(automaticSpeedCandidates(['A'], '', {}, 0, limit: 0), isEmpty);
  });

  test('quality distinguishes completed probes and missing samples', () {
    final history = NodeHealthHistory();
    for (final delay in <int?>[10, 30, -1, 70, 80, null, 0]) {
      history.observe('A', delay);
    }
    final quality = history.quality['A']!;
    expect(quality.values, [10, 30, -1, 70, 80]);
    expect(quality.successRate, 0.8);
    expect(quality.meanDelay, 47.5);
    expect(quality.delayVariation, 15);
    expect(NodeProbeQuality([]).successRate, isNull);
    expect(NodeProbeQuality([-1, 30]).delayVariation, isNull);
    expect(NodeProbeQuality([-1]).meanDelay, isNull);
  });

  test('quality retains only the latest completed samples', () {
    final history = NodeHealthHistory();
    for (var i = 0; i < 4; i++) {
      history.observe('A', -1);
    }
    for (var i = 0; i < NodeHealthHistory.sampleLimit; i++) {
      history.observe('A', 20);
    }
    expect(history.quality['A']!.successRate, 1);
    expect(history.samples['A'], (successes: 12, failures: 0));
    history.reset();
    expect(history.quality, isEmpty);
  });

  test('equally reliable candidates prefer steadier measured latency', () {
    expect(
      automaticSpeedCandidates(
        ['fast', 'steady', 'unknown'],
        '',
        {'fast': 100000, 'steady': 10000},
        2,
        limit: 1,
        health: {
          'fast': (successes: 2, failures: 0),
          'steady': (successes: 2, failures: 0),
        },
        quality: {
          'fast': NodeProbeQuality([10, 100]),
          'steady': NodeProbeQuality([30, 32]),
        },
      ),
      ['steady'],
    );
  });

  test('network changes reset health but keep download budget', () {
    final health = NodeHealthHistory();
    final now = DateTime(2026);
    health.markOptimization(now);
    health.record('A', -1, now);
    health.reset(keepOptimizationBudget: true);
    expect(health.samples, isEmpty);
    expect(health.record('A', 30, now), NodeHealthDecision.wait);
    expect(
      health.record('A', 30, now.add(const Duration(minutes: 30))),
      NodeHealthDecision.optimize,
    );
  });

  test('failed optimization retries sooner than a successful comparison', () {
    final health = NodeHealthHistory();
    final now = DateTime(2026);
    expect(health.record('A', 30, now), NodeHealthDecision.optimize);
    health.markOptimizationAttempt(now);
    expect(
      health.record('A', 30, now.add(const Duration(minutes: 1))),
      NodeHealthDecision.wait,
    );
    final retry = now.add(const Duration(minutes: 2));
    expect(health.record('A', 30, retry), NodeHealthDecision.optimize);
    health.markOptimization(retry);
    expect(
      health.record('A', 30, retry.add(const Duration(minutes: 2))),
      NodeHealthDecision.wait,
    );
    expect(
      health.record('A', 30, retry.add(const Duration(minutes: 30))),
      NodeHealthDecision.optimize,
    );
  });

  test('failed optimization does not block health failover', () {
    final health = NodeHealthHistory();
    final now = DateTime(2026);
    health.markOptimizationAttempt(now);
    expect(health.record('A', -1, now), NodeHealthDecision.wait);
    expect(health.record('A', -1, now), NodeHealthDecision.failover);
  });

  test('lightweight failover does not spend the download budget', () {
    final health = NodeHealthHistory();
    final now = DateTime(2026);
    expect(health.record('A', -1, now), NodeHealthDecision.wait);
    expect(health.record('A', -1, now), NodeHealthDecision.failover);
    health.markFailoverAttempt();
    expect(health.record('B', 30, now), NodeHealthDecision.optimize);
    health.markOptimization(now);
    health.markFailoverAttempt();
    expect(health.record('B', 30, now), NodeHealthDecision.wait);
  });

  test('health success clears failures and optimization is rate limited', () {
    final health = NodeHealthHistory();
    final now = DateTime(2026);
    health.markOptimization(now);
    expect(health.record('A', -1, now), NodeHealthDecision.wait);
    expect(health.record('A', 50, now), NodeHealthDecision.wait);
    expect(health.record('A', -1, now), NodeHealthDecision.wait);
    expect(
      health.record('A', 50, now.add(const Duration(minutes: 30))),
      NodeHealthDecision.optimize,
    );
  });

  test('speed group activity is independent and clears on completion', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final groups = container.read(downloadSpeedTestingGroupsProvider.notifier);
    groups.start('A');
    groups.start('B');
    expect(container.read(downloadSpeedTestingGroupsProvider), {'A', 'B'});
    groups.stop('A');
    expect(container.read(downloadSpeedTestingGroupsProvider), {'B'});
    groups.stop('B');
    expect(container.read(downloadSpeedTestingGroupsProvider), isEmpty);
  });

  test('handover clears obsolete throughput results and sort rankings', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final results = container.read(downloadSpeedResultsProvider.notifier);
    final snapshot = container.read(downloadSpeedSortSnapshotProvider.notifier);

    results.finish('old-wifi-winner', 80000000);
    snapshot.publish(container.read(downloadSpeedResultsProvider));
    expect(container.read(downloadSpeedSortSnapshotProvider), {
      'old-wifi-winner': 80000000,
    });

    results.clear();
    snapshot.clear();
    expect(container.read(downloadSpeedResultsProvider), isEmpty);
    expect(container.read(downloadSpeedSortSnapshotProvider), isEmpty);

    results.finish('new-cell-winner', 12000000);
    snapshot.publish(container.read(downloadSpeedResultsProvider));
    expect(container.read(downloadSpeedSortSnapshotProvider), {
      'new-cell-winner': 12000000,
    });
  });

  test('download speeds use decimal byte units', () {
    expect(formatDownloadSpeed(512), '512 B/s');
    expect(formatDownloadSpeed(125000), '125.0 KB/s');
    expect(formatDownloadSpeed(12500000), '12.5 MB/s');
  });
}
