import 'dart:async';

Future<void> _waitForHealth() =>
    Future<void>.delayed(const Duration(seconds: 1));

/// Use only a fresh final failure from the core's existing two-attempt probe.
/// Failed new requests do not justify closing a flow still receiving data.
Future<bool> verifyDesktopNetwork({
  required Future<void> Function() check,
  required Future<Map<String, dynamic>> Function() read,
  required bool Function() isCurrent,
  required int startedAt,
  Future<void> Function()? refreshPath,
  bool Function()? mayRecover,
  Future<void> Function() wait = _waitForHealth,
  Duration budget = const Duration(seconds: 30),
}) async {
  final elapsed = Stopwatch()..start();
  Future<T> bounded<T>(Future<T> Function() action) {
    final remaining = budget - elapsed.elapsed;
    if (remaining <= Duration.zero) {
      throw TimeoutException('Desktop network verification expired', budget);
    }
    return action().timeout(remaining);
  }

  try {
    if (!isCurrent()) return false;
    if (refreshPath != null) {
      final health = await bounded(read);
      if (!isCurrent()) return false;
      // A physical handover has already refreshed the resolver and outbounds.
      // Do not cancel its active verification on a concurrent wake event.
      if (health['source'] == 'handover' && health['state'] == 'checking') {
        return false;
      }
      await bounded(refreshPath);
      if (!isCurrent()) return false;
    }
    await bounded(check);
    // The native probe has a 25-second deadline; allow its final snapshot
    // to arrive without running an unbounded host poll.
    for (var i = 0; i < 30 && isCurrent(); i++) {
      final health = await bounded(read);
      if (!isCurrent()) return false;
      final state = health['state'];
      final checkedAt = health['checked-at'];
      if (state == 'stopped') return false;
      if (state != 'checking' && checkedAt is num && checkedAt >= startedAt) {
        // A handover already rebuilt the network. Its verification must not
        // trigger a second teardown when a wake notification overlaps it.
        return health['source'] == 'manual' &&
            health['existing-proxy-traffic'] != true &&
            (state == 'dns-failure' || state == 'route-unreachable') &&
            health['attempt'] == 2 &&
            health['confirmed-failures'] == 2 &&
            hasConfirmedNetworkFailure(health) &&
            (mayRecover?.call() ?? true);
      }
      await bounded(wait);
    }
    return false;
  } on TimeoutException {
    return false;
  }
}

bool hasConfirmedNetworkFailure(Map<String, dynamic> health) {
  final checks = health['checks'];
  if (checks is! List || checks.length != 2) return false;
  final hosts = <String>{};
  for (final check in checks) {
    if (check is! Map ||
        (check['state'] != 'dns-failure' &&
            check['state'] != 'route-unreachable')) {
      return false;
    }
    final host = check['host'];
    if (host is! String || host.isEmpty) return false;
    hosts.add(host.toLowerCase().replaceFirst(RegExp(r'\.$'), ''));
  }
  return hosts.length == 2;
}

/// A local IPC timeout is distinct from an unreachable remote endpoint.
/// Require two consecutive timeouts; explicit RPC errors are not proof of a hang.
Future<bool> confirmDesktopCoreTimeout({
  required Future<void> Function() ping,
  required bool Function() isCurrent,
}) async {
  for (var attempt = 0; attempt < 2; attempt++) {
    if (!isCurrent()) return false;
    try {
      await ping();
      return false;
    } on TimeoutException {
      if (!isCurrent()) return false;
    }
  }
  return isCurrent();
}
