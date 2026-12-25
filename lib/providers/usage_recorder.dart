import 'dart:async';

import 'package:fl_clash/core/desktop/concord_usage.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/core/usage_counter_source.dart';
import 'package:fl_clash/core/usage_recording_port.dart';
import 'package:fl_clash/core/usage_total_recorder.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/concord_features.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

UsageSourceIdentity? _androidIdentity(Service? android) {
  final status = android?.nativeStatus.value;
  if (android == null || status == null) return null;
  return androidUsageIdentity(
    unavailable: android.nativeStatusUnavailable.value,
    state: status.state,
    engine: status.engine,
    startedAt: status.startedAt,
    nativeOwner: status.nativeOwner,
    mihomoSuspended: status.mihomoSuspended,
  );
}

final _usageAggregateIdentityProvider = Provider<UsageSourceIdentity?>((ref) {
  final android = service;
  if (android == null) return null;
  final status = android.nativeStatus;
  final unavailable = android.nativeStatusUnavailable;
  status.addListener(ref.invalidateSelf);
  unavailable.addListener(ref.invalidateSelf);
  ref.onDispose(() {
    status.removeListener(ref.invalidateSelf);
    unavailable.removeListener(ref.invalidateSelf);
  });
  return _androidIdentity(android);
});

final class _DatabaseWriter implements UsageTotalWriter {
  const _DatabaseWriter(this.database);
  final UsageDatabase database;

  @override
  Future<bool> beginUnclassifiedEpoch({
    required String engine,
    required String epoch,
  }) => database.beginUnclassifiedEpoch(engine: engine, epoch: epoch);

  @override
  Future<bool> ingestUnclassified(
    DateTime observedAt,
    UsageRecorderEntry entry,
  ) => database.ingestUnclassified(observedAt, entry);

  @override
  Future<bool> finalizeUnclassifiedEpoch({
    required String engine,
    required String epoch,
  }) => database.finalizeUnclassifiedEpoch(engine: engine, epoch: epoch);

  @override
  Future<void> clearHistory() => database.clearHistory();
}

final _usageCoordinatorProvider = Provider<_UsageCoordinator>((ref) {
  final android = service;
  UsageSourceIdentity? actual() => _androidIdentity(android);
  const mapper = UsageCounterSourceMapper();
  final recorder = UsageTotalRecorder(
    authority: actual,
    read: (identity, sequence) async {
      if (android == null || actual() != identity) {
        throw StateError('Usage source changed');
      }
      const timeout = Duration(seconds: 5);
      if (identity.engine == 'mihomo') {
        // Traffic.fromJson supplies zero for missing fields.
        final response = await ref
            .read(coreHandlerProvider)
            .invokeMethod(
              method: CoreMethod.trafficTotal,
              arguments: const {'only-proxy': false},
              timeout: timeout,
            );
        final current = actual();
        return mapper.fromMihomoResponse(
          actual: current,
          started: current != null,
          consent: identity,
          observed: identity,
          sequence: sequence,
          onlyProxy: false,
          response: response,
        );
      }
      final snapshot = await android.getNativeStatusSnapshot().timeout(timeout);
      final current = actual();
      return mapper.fromAndroidSingBox(
        actual: current,
        started: current != null,
        consent: identity,
        observed: identity,
        sequence: sequence,
        snapshot: snapshot,
      );
    },
    writer: _DatabaseWriter(usageDatabase),
    newRecordingEpoch: createCoreSessionId,
    now: DateTime.now,
  );
  final owner = UsageAggregateOwner(recorder);
  final coordinator = _UsageCoordinator(owner);
  void reconcile() {
    unawaited(owner.reconcile().catchError((Object _) {}));
  }

  android?.nativeStatus.addListener(reconcile);
  android?.nativeStatusUnavailable.addListener(reconcile);
  ref.listen(
    concordUsageProvider,
    (_, next) => coordinator.setConcord(next),
    fireImmediately: true,
  );
  ref.onDispose(() {
    android?.nativeStatus.removeListener(reconcile);
    android?.nativeStatusUnavailable.removeListener(reconcile);
    coordinator.dispose();
  });
  return coordinator;
});

final usageRecorderProvider = Provider<UsageRecorderPort?>((ref) {
  final concord = ref.watch(concordUsageProvider);
  final identity = ref.watch(_usageAggregateIdentityProvider);
  if (concord == null && identity == null) return null;
  final coordinator = ref.read(_usageCoordinatorProvider);
  if (identity != null) return coordinator.bindAggregate(identity);
  return coordinator.bindConcord(concord!);
});

final usageClearHistoryProvider = Provider<Future<void> Function()>(
  (ref) => ref.read(_usageCoordinatorProvider).clear,
);

final class _UsageCoordinator {
  _UsageCoordinator(this.aggregate);
  final UsageAggregateOwner aggregate;
  ConcordUsage? _concord;
  Future<void> _closingConcord = Future.value();
  bool _closed = false;
  bool _clearing = false;
  int _clearRevision = 0;
  int _startingConcord = 0;

  void setConcord(ConcordUsage? next) {
    final previous = _concord;
    _concord = next;
    if (previous != null && !identical(previous, next)) {
      final closing = previous.close().catchError((Object _) {});
      _closingConcord = Future.wait([_closingConcord, closing]).then((_) {});
    }
  }

  Future<void> _waitClosingConcord() async {
    Future<void>? joined;
    while (!identical(joined, _closingConcord)) {
      joined = _closingConcord;
      await joined;
    }
  }

  void _check(int revision) {
    if (_closed || _clearing || revision != _clearRevision) {
      throw StateError('Usage history is not ready');
    }
  }

  UsageRecorderPort bindAggregate(UsageSourceIdentity identity) {
    final base = aggregate.bind(identity);
    return _UsagePort(base, () async {
      final revision = _clearRevision;
      _check(revision);
      await _waitClosingConcord();
      _check(revision);
      if (_concord?.api.readySession != null) {
        throw StateError('Usage source changed');
      }
      await base.start();
    });
  }

  UsageRecorderPort bindConcord(ConcordUsage concord) {
    final base = _ConcordPort(concord);
    return _UsagePort(base, () async {
      final revision = _clearRevision;
      _check(revision);
      _startingConcord++;
      try {
        await aggregate.stopAny();
        await _waitClosingConcord();
        _check(revision);
        if (!identical(_concord, concord) || concord.api.readySession == null) {
          throw StateError('Usage source changed');
        }
        await base.start();
      } finally {
        _startingConcord--;
      }
    });
  }

  Future<void> clear() async {
    if (_closed ||
        _clearing ||
        _startingConcord != 0 ||
        _concord?.active == true) {
      throw StateError('Stop usage recording before clearing history');
    }
    _clearing = true;
    _clearRevision++;
    try {
      await aggregate.stopAny();
      await _waitClosingConcord();
      await _concord?.stop();
      await _waitClosingConcord();
      if (_closed || _startingConcord != 0 || _concord?.active == true) {
        throw StateError('Stop usage recording before clearing history');
      }
      await aggregate.clear();
    } finally {
      _clearing = false;
    }
  }

  void dispose() {
    _closed = true;
    _clearRevision++;
    unawaited(aggregate.stopAny().catchError((Object _) {}));
  }
}

final class _UsagePort implements UsageRecorderPort {
  const _UsagePort(this.base, this.startOperation);
  final UsageRecorderPort base;
  final Future<void> Function() startOperation;

  @override
  bool get active => base.active;

  @override
  bool get failed => base.failed;

  @override
  Future<void> start() => startOperation();

  @override
  Future<void> stop() => base.stop();

  @override
  Future<void> collect() => base.collect();
}

final class _ConcordPort implements UsageRecorderPort {
  const _ConcordPort(this.base);
  final ConcordUsage base;

  @override
  bool get active => base.active;

  @override
  bool get failed => base.failed;

  @override
  Future<void> start() => base.start();

  @override
  Future<void> stop() => base.stop();

  @override
  Future<void> collect() => base.collect();
}
