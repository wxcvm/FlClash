import 'usage_counter_source.dart';
import 'usage_total_counter.dart';

typedef UsageRecorderReceipt = ({String engine, String epoch, int sequence});
typedef UsageRecorderEntry = ({UsageRecorderReceipt receipt, int up, int down});

abstract interface class UsageTotalWriter {
  Future<bool> beginUnclassifiedEpoch({
    required String engine,
    required String epoch,
  });

  Future<bool> ingestUnclassified(
    DateTime observedAt,
    UsageRecorderEntry entry,
  );

  Future<bool> finalizeUnclassifiedEpoch({
    required String engine,
    required String epoch,
  });

  Future<void> clearHistory();
}

// Null unless the current runtime is authoritatively started.
typedef UsageAuthority = UsageSourceIdentity? Function();
typedef UsageTotalRead =
    Future<UsageSourceReading> Function(
      UsageSourceIdentity identity,
      int sequence,
    );

typedef _Recording = ({UsageSourceIdentity identity, String epoch});
typedef _PendingWrite = ({DateTime observedAt, UsageRecorderEntry entry});

final class UsageTotalRecorder {
  UsageTotalRecorder({
    required this.authority,
    required this.read,
    required this.writer,
    required this.newRecordingEpoch,
    required this.now,
  });

  final UsageAuthority authority;
  final UsageTotalRead read;
  final UsageTotalWriter writer;
  final String Function() newRecordingEpoch;
  final DateTime Function() now;
  final _counter = TotalUsageCounter();
  final Set<String> _usedEpochs = {};
  Future<void> _queue = Future.value();
  _Recording? _recording;
  _Recording? _retiring;
  _PendingWrite? _pending;
  bool _wanted = false;
  UsageSourceIdentity? _requestedIdentity;
  int _revision = 0;
  int? _activeRevision;
  int _sequence = 0;

  bool get active =>
      _wanted && _recording != null && _activeRevision == _revision;

  Future<void> _schedule(Future<void> Function() operation) {
    final step = _queue.then((_) => operation());
    _queue = step.catchError((Object _) {});
    return step;
  }

  UsageSourceIdentity? _actual() {
    try {
      return authority();
    } catch (_) {
      return null;
    }
  }

  bool _current(int revision, UsageSourceIdentity identity) =>
      _wanted && revision == _revision && _actual() == identity;

  TotalCounterSample? _sample(
    UsageSourceReading reading,
    UsageSourceIdentity identity,
    int sequence,
  ) {
    final sample = reading.sample;
    if (reading.state != UsageSourceState.ready ||
        sample == null ||
        sample.engine != identity.engine ||
        sample.epoch != identity.epoch ||
        sample.sequence != sequence ||
        sample.up < 0 ||
        sample.down < 0) {
      return null;
    }
    return sample;
  }

  Future<void> start(UsageSourceIdentity expected) {
    if (active && _recording?.identity == expected && _actual() == expected) {
      return Future.value();
    }
    final revision = ++_revision;
    _wanted = true;
    _requestedIdentity = expected;
    return _schedule(() async {
      try {
        await _retire();
        if (!_current(revision, expected)) {
          _cancel(revision);
          return;
        }
        final reading = await read(expected, 0);
        if (!_current(revision, expected)) {
          _cancel(revision);
          return;
        }
        final baseline = _sample(reading, expected, 0);
        if (baseline == null) throw StateError('Total counter unavailable');
        // A recording epoch is independent of the core process lifetime.
        final epoch = newRecordingEpoch();
        if (epoch.isEmpty || !_usedEpochs.add(epoch)) {
          throw StateError('Recording epoch must be new');
        }
        final recording = (identity: expected, epoch: epoch);
        _retiring = recording;
        final accepted = await writer.beginUnclassifiedEpoch(
          engine: expected.engine,
          epoch: epoch,
        );
        _retiring = null;
        if (!accepted) throw StateError('Recording epoch rejected');
        _recording = recording;
        if (!_current(revision, expected)) {
          await _end(revision);
          return;
        }
        _counter.enable(engine: expected.engine, epoch: expected.epoch);
        _counter.observe(baseline);
        _sequence = 0;
        _activeRevision = revision;
      } catch (_) {
        await _end(revision);
        rethrow;
      }
    });
  }

  Future<void> collect() {
    final revision = _revision;
    return _schedule(() async {
      final recording = _recording;
      if (!active || recording == null || revision != _revision) return;
      final identity = recording.identity;
      if (!_current(revision, identity)) {
        await _end(revision);
        return;
      }
      if (_pending != null) {
        await _write(revision, recording);
        return;
      }
      final sequence = ++_sequence;
      UsageSourceReading reading;
      try {
        reading = await read(identity, sequence);
      } catch (_) {
        if (!_current(revision, identity)) await _end(revision);
        rethrow;
      }
      if (!_current(revision, identity)) {
        await _end(revision);
        return;
      }
      final sample = _sample(reading, identity, sequence);
      if (sample == null) {
        await _end(revision);
        throw StateError('Total counter unavailable');
      }
      final observedAt = now();
      final delta = _counter.observe(sample);
      if (!_counter.enabled) {
        await _end(revision);
        throw StateError('Total counter reset');
      }
      if (delta == null) return;
      _pending = (
        observedAt: observedAt,
        entry: (
          receipt: (
            engine: identity.engine,
            epoch: recording.epoch,
            sequence: delta.sequence,
          ),
          up: delta.up,
          down: delta.down,
        ),
      );
      await _write(revision, recording);
    });
  }

  Future<void> _write(int revision, _Recording recording) async {
    if (!_current(revision, recording.identity)) {
      await _end(revision);
      return;
    }
    final pending = _pending!;
    final accepted = await writer.ingestUnclassified(
      pending.observedAt,
      pending.entry,
    );
    _pending = null;
    if (!accepted || !_current(revision, recording.identity)) {
      await _end(revision);
      if (!accepted) throw StateError('Usage receipt not accepted');
    }
  }

  void _cancel(int revision) {
    if (revision == _revision) {
      _wanted = false;
      _requestedIdentity = null;
    }
  }

  Future<void> _end(int revision) {
    _cancel(revision);
    return _retire();
  }

  Future<void> _retire() async {
    _counter.disable();
    _pending = null;
    _activeRevision = null;
    _retiring ??= _recording;
    _recording = null;
    final retiring = _retiring;
    if (retiring == null) return;
    await writer.finalizeUnclassifiedEpoch(
      engine: retiring.identity.engine,
      epoch: retiring.epoch,
    );
    _retiring = null;
  }

  Future<void> stop() {
    ++_revision;
    _wanted = false;
    _requestedIdentity = null;
    return _schedule(_retire);
  }

  Future<void> reconcile() {
    if (_wanted && _actual() != _requestedIdentity) return stop();
    return Future.value();
  }

  Future<void> clear() {
    ++_revision;
    _wanted = false;
    _requestedIdentity = null;
    return _schedule(() async {
      await _retire();
      await writer.clearHistory();
    });
  }
}
