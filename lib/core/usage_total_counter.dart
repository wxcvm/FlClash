enum TotalUsageClassification { unknown }

final class TotalCounterSample {
  const TotalCounterSample({
    required this.engine,
    required this.epoch,
    required this.sequence,
    required this.up,
    required this.down,
  });

  final String engine;
  final String epoch;
  final int sequence;
  final int up;
  final int down;
}

final class TotalUsageDelta {
  const TotalUsageDelta({
    required this.engine,
    required this.epoch,
    required this.sequence,
    required this.up,
    required this.down,
  });

  final String engine;
  final String epoch;
  final int sequence;
  final int up;
  final int down;
  TotalUsageClassification get classification =>
      TotalUsageClassification.unknown;
}

final class TotalUsageCounter {
  String? _engine;
  String? _epoch;
  TotalCounterSample? _previous;

  bool get enabled => _engine != null;

  void enable({required String engine, required String epoch}) {
    if (engine.isEmpty || epoch.isEmpty) {
      throw ArgumentError('A live engine and epoch are required');
    }
    if (_engine == engine && _epoch == epoch) return;
    _engine = engine;
    _epoch = epoch;
    _previous = null;
  }

  void disable() {
    _engine = null;
    _epoch = null;
    _previous = null;
  }

  TotalUsageDelta? observe(TotalCounterSample sample) {
    if (!enabled) return null;
    if (_engine != sample.engine || _epoch != sample.epoch) {
      disable();
      return null;
    }
    final previous = _previous;
    if (sample.sequence < 0 ||
        previous != null && sample.sequence <= previous.sequence) {
      return null;
    }
    if (sample.up < 0 ||
        sample.down < 0 ||
        previous != null &&
            (sample.up < previous.up || sample.down < previous.down)) {
      disable();
      return null;
    }
    _previous = sample;
    if (previous == null) return null;
    final up = sample.up - previous.up;
    final down = sample.down - previous.down;
    if (up == 0 && down == 0) return null;
    return TotalUsageDelta(
      engine: sample.engine,
      epoch: sample.epoch,
      sequence: sample.sequence,
      up: up,
      down: down,
    );
  }
}
