import 'dart:async';

import 'package:fl_clash/core/desktop/network_recovery.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> health(
  String state, {
  int at = 100,
  int attempt = 2,
  int? failures,
}) => {
  'state': state,
  'checked-at': at,
  'attempt': attempt,
  'confirmed-failures': failures ?? attempt,
  'source': 'manual',
  'checks': [
    {'host': 'primary.test', 'state': state},
    {'host': 'secondary.test', 'state': state},
  ],
};

Future<bool> verify(List<Map<String, dynamic>> results) {
  var index = 0;
  return verifyDesktopNetwork(
    check: () async {},
    read: () async =>
        results[index < results.length ? index++ : results.length - 1],
    isCurrent: () => true,
    startedAt: 100,
    wait: () async {},
  );
}

void main() {
  test('two local IPC timeouts confirm a stalled core', () async {
    var calls = 0;
    expect(
      await confirmDesktopCoreTimeout(
        ping: () async {
          calls++;
          throw TimeoutException('IPC');
        },
        isCurrent: () => true,
      ),
      isTrue,
    );
    expect(calls, 2);
  });

  test('a successful retry or superseded session prevents restart', () async {
    var calls = 0;
    expect(
      await confirmDesktopCoreTimeout(
        ping: () async {
          if (++calls == 1) throw TimeoutException('IPC');
        },
        isCurrent: () => true,
      ),
      isFalse,
    );
    var current = true;
    expect(
      await confirmDesktopCoreTimeout(
        ping: () async {
          current = false;
          throw TimeoutException('IPC');
        },
        isCurrent: () => current,
      ),
      isFalse,
    );
  });
  test('the host budget includes a wedged health read', () async {
    final pending = Completer<Map<String, dynamic>>();
    final started = Completer<void>();
    final result = verifyDesktopNetwork(
      check: () async {},
      read: () {
        started.complete();
        return pending.future;
      },
      isCurrent: () => true,
      startedAt: 100,
      budget: const Duration(milliseconds: 100),
    );

    await started.future;
    expect(await result, isFalse);
    pending.complete(health('route-unreachable'));
  });

  test('healthy or endpoint HTTP responses preserve connections', () async {
    for (final state in [
      'reachable',
      'http-response',
      'partial-connectivity',
      'invalid-test-url',
      'inconclusive',
    ]) {
      expect(await verify([health(state)]), isFalse);
    }
  });

  test('refresh cooldown still runs the health check', () async {
    var checks = 0;
    var reads = 0;
    expect(
      await verifyDesktopNetwork(
        check: () async {
          checks++;
        },
        read: () async {
          reads++;
          return health('dns-failure');
        },
        isCurrent: () => true,
        startedAt: 100,
        mayRecover: () => false,
      ),
      isFalse,
    );
    expect(checks, 1);
    expect(reads, 1);
    expect(
      await verifyDesktopNetwork(
        check: () async {},
        read: () async => health('dns-failure'),
        isCurrent: () => true,
        startedAt: 100,
        mayRecover: () => true,
      ),
      isTrue,
    );
  });

  test('two failed attempts request one recovery', () async {
    for (final state in ['dns-failure', 'route-unreachable']) {
      expect(
        await verify([health('checking', attempt: 1), health(state)]),
        isTrue,
      );
    }
    expect(await verify([health('dns-failure', attempt: 1)]), isFalse);
  });

  test('failed new connections do not tear down a progressing flow', () async {
    final failure = health('route-unreachable');
    expect(await verify([failure]), isTrue);
    expect(
      await verify([
        {...failure, 'existing-proxy-traffic': true},
      ]),
      isFalse,
    );
  });

  test('inconclusive attempts do not authorize recovery', () async {
    expect(
      await verify([
        {...health('dns-failure')}..remove('checks'),
      ]),
      isFalse,
    );
    expect(
      await verify([
        {
          ...health('dns-failure'),
          'checks': [
            {'host': 'primary.test', 'state': 'dns-failure'},
            {'host': 'secondary.test', 'state': 'reachable'},
          ],
        },
      ]),
      isFalse,
    );
    expect(
      await verify([
        health('checking', attempt: 1, failures: 0),
        health('dns-failure', failures: 1),
      ]),
      isFalse,
    );
    expect(await verify([health('route-unreachable', failures: 1)]), isFalse);
    expect(
      await verify([
        {...health('dns-failure')}..remove('confirmed-failures'),
      ]),
      isFalse,
    );
  });

  test('handover verification cannot trigger a duplicate reset', () async {
    expect(
      await verify([
        {...health('route-unreachable'), 'source': 'handover'},
      ]),
      isFalse,
    );
  });

  test('old failure cannot authorize recovery', () async {
    expect(
      await verify([health('dns-failure', at: 99), health('reachable')]),
      isFalse,
    );
    expect(await verify([health('route-unreachable', at: 99)]), isFalse);
  });

  test('wake refreshes DNS before probing the route', () async {
    final calls = <String>[];
    expect(
      await verifyDesktopNetwork(
        check: () async => calls.add('check'),
        read: () async => health('reachable'),
        isCurrent: () => true,
        startedAt: 100,
        refreshPath: () async => calls.add('refresh'),
      ),
      isFalse,
    );
    expect(calls, ['refresh', 'check']);
  });

  test('wake does not interrupt an active handover verification', () async {
    final calls = <String>[];
    expect(
      await verifyDesktopNetwork(
        check: () async => calls.add('check'),
        read: () async => {...health('checking'), 'source': 'handover'},
        isCurrent: () => true,
        startedAt: 100,
        refreshPath: () async => calls.add('refresh'),
      ),
      isFalse,
    );
    expect(calls, isEmpty);
  });

  test('new network event or stop cancels pending decision', () async {
    var active = true;
    expect(
      await verifyDesktopNetwork(
        check: () async {},
        read: () async {
          active = false;
          return health('dns-failure');
        },
        isCurrent: () => active,
        startedAt: 100,
        wait: () async {},
      ),
      isFalse,
    );
  });
}
