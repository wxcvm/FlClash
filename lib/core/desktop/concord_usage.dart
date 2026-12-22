import 'dart:async';

import 'package:fl_clash/database/usage.dart';

import '../api/core_api.dart';

/// One recorder per live session. No recording until the user opts in.
class ConcordUsage {
  ConcordUsage(this.api, this.database);

  final ConcordFeatures api;
  final UsageDatabase database;
  Timer? _timer;
  Future<void> _queue = Future.value();
  bool _closed = false;
  bool _active = false;
  bool _stopPending = false;
  bool get active => _active;
  bool get closed => _closed;
  bool failed = false;

  Future<void> _schedule(Future<void> Function() operation) {
    final step = _queue.then((_) => operation());
    _queue = step.catchError((Object _) {
      failed = true;
    });
    return step;
  }

  Future<void> _take() async {
    final batch = await api.takeUsage();
    if (batch.id != 0) {
      await database.ingest(batch.id, [
        for (final item in batch.entries)
          UsageSample(
            slot: DateTime.fromMillisecondsSinceEpoch(item.slot, isUtc: true),
            app: item.app,
            domain: item.domain,
            host: item.host,
            node: item.node,
            direct: item.direct,
            up: item.up,
            down: item.down,
          ),
      ]);
      await api.ackUsage(batch.id);
    }
    failed = false;
  }

  Future<void> start() => _schedule(() async {
    if (_closed) throw StateError('Session ended');
    if (_active) return;
    _active = true;
    _stopPending = false;
    try {
      await _take();
    } finally {
      if (_active && !_closed) _arm();
    }
  });

  void _arm() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 30), () async {
      try {
        await collect();
      } catch (_) {
        // An unacknowledged batch is offered again at the next poll.
      } finally {
        if (_active && !_closed) _arm();
      }
    });
  }

  Future<void> collect() => _schedule(() async {
    if (_active && !_closed) await _take();
  });

  Future<void> stop() => _schedule(() async {
    _timer?.cancel();
    _timer = null;
    final flush = _active;
    if (!flush && !_stopPending) return;
    _active = false;
    _stopPending = true;
    try {
      if (flush) {
        await _take();
        await _take();
      }
    } finally {
      await api.stopUsage();
      _stopPending = false;
      failed = false;
    }
  });

  Future<void> close() {
    _closed = true;
    _timer?.cancel();
    return stop();
  }
}
