import 'dart:async';

/// Shares only overlapping probes. It never caches a result or turns a
/// failure into a measurement.
final class InFlightProbe<K, V> {
  final _pending = <K, Future<V>>{};

  bool get isNotEmpty => _pending.isNotEmpty;

  Future<V> run(K key, Future<V> Function() probe) {
    final existing = _pending[key];
    if (existing != null) return existing;

    final result = Completer<V>();
    final future = result.future;
    _pending[key] = future;
    void retire() {
      if (identical(_pending[key], future)) {
        _pending.remove(key);
      }
    }

    unawaited(
      Future<V>.sync(probe).then<void>(
        (value) {
          retire();
          result.complete(value);
        },
        onError: (Object error, StackTrace stack) {
          retire();
          result.completeError(error, stack);
        },
      ),
    );
    return future;
  }

  /// New core/profile generations cannot join old work. Existing callers still
  /// settle, so each caller can perform its own pending-state cleanup.
  void clear() => _pending.clear();
}
