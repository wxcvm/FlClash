import 'dart:async';

import 'usage_counter_source.dart';
import 'usage_total_recorder.dart';

abstract interface class UsageRecorderPort {
  bool get active;
  bool get failed;

  Future<void> start();
  Future<void> stop();
  Future<void> collect();
}

UsageSourceIdentity? androidUsageIdentity({
  required bool unavailable,
  required String state,
  required String engine,
  required int startedAt,
  required bool nativeOwner,
  required bool mihomoSuspended,
}) {
  if (unavailable || state != 'STARTED' || startedAt <= 0) return null;
  if (engine != 'mihomo' && engine != 'sing-box') return null;
  if (engine == 'mihomo' && (nativeOwner || mihomoSuspended)) return null;
  return (engine: engine, epoch: 'android:$startedAt', android: true);
}

typedef UsageTimerFactory = Timer Function(Duration, void Function());

final class UsageAggregateOwner {
  UsageAggregateOwner(this.recorder, {UsageTimerFactory? timerFactory})
    : _newTimer = timerFactory ?? Timer.new;

  final UsageTotalRecorder recorder;
  final UsageTimerFactory _newTimer;
  UsageSourceIdentity? _requested;
  Timer? _timer;
  Future<void>? _collecting;
  int? _collectingIntent;
  int _intent = 0;
  bool _failed = false;

  UsageRecorderPort bind(UsageSourceIdentity identity) =>
      _AggregatePort(this, identity);

  bool _active(UsageSourceIdentity identity) =>
      _requested == identity && recorder.active;

  Future<void> start(UsageSourceIdentity identity) async {
    if (recorder.authority() != identity) {
      throw StateError('Usage source changed');
    }
    if (_active(identity)) return;
    final intent = ++_intent;
    _requested = identity;
    _failed = false;
    _timer?.cancel();
    _timer = null;
    try {
      await recorder.start(identity);
    } catch (_) {
      if (intent == _intent) _failed = true;
      rethrow;
    }
    if (intent == _intent && _active(identity)) _arm(identity, intent);
  }

  void _arm(UsageSourceIdentity identity, int intent) {
    _timer?.cancel();
    _timer = _newTimer(const Duration(seconds: 30), () async {
      _timer = null;
      if (intent != _intent || !_active(identity)) return;
      try {
        await collect(identity);
      } catch (_) {
      } finally {
        if (intent == _intent && _active(identity)) _arm(identity, intent);
      }
    });
  }

  Future<void> collect(UsageSourceIdentity identity) {
    if (!_active(identity)) return Future.value();
    final intent = _intent;
    if (_collectingIntent == intent && _collecting != null) {
      return _collecting!;
    }
    late final Future<void> operation;
    operation = recorder
        .collect()
        .then<void>(
          (_) {
            if (intent == _intent) _failed = false;
          },
          onError: (Object error, StackTrace stack) {
            if (intent == _intent) _failed = true;
            Error.throwWithStackTrace(error, stack);
          },
        )
        .whenComplete(() {
          if (identical(_collecting, operation)) {
            _collecting = null;
            _collectingIntent = null;
          }
          if (intent == _intent && !_active(identity)) {
            _timer?.cancel();
            _timer = null;
          }
        });
    _collecting = operation;
    _collectingIntent = intent;
    return operation;
  }

  void _invalidate() {
    _intent++;
    _requested = null;
    _timer?.cancel();
    _timer = null;
  }

  Future<void> stop(UsageSourceIdentity identity) =>
      _requested == identity ? stopAny() : Future.value();

  Future<void> stopAny() {
    _invalidate();
    return recorder.stop();
  }

  Future<void> reconcile() {
    if (_requested == null) return Future.value();
    if (recorder.authority() == _requested) return Future.value();
    return stopAny();
  }

  Future<void> clear() {
    _invalidate();
    return recorder.clear();
  }
}

final class _AggregatePort implements UsageRecorderPort {
  const _AggregatePort(this.owner, this.identity);

  final UsageAggregateOwner owner;
  final UsageSourceIdentity identity;

  @override
  bool get active => owner._active(identity);

  @override
  bool get failed => owner._requested == identity && owner._failed;

  @override
  Future<void> start() => owner.start(identity);

  @override
  Future<void> stop() => owner.stop(identity);

  @override
  Future<void> collect() => owner.collect(identity);
}
