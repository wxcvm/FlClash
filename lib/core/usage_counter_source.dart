import 'usage_total_counter.dart';

typedef UsageSourceIdentity = ({String engine, String epoch, bool android});

enum UsageSourceState { unavailable, unsupported, disabled, ready }

final class UsageSourceReading {
  const UsageSourceReading._(this.state, [this.sample]);

  final UsageSourceState state;
  final TotalCounterSample? sample;
}

final class UsageCounterSourceMapper {
  const UsageCounterSourceMapper();

  UsageSourceReading fromMihomo({
    required UsageSourceIdentity? actual,
    required bool started,
    required UsageSourceIdentity? consent,
    required UsageSourceIdentity observed,
    required int sequence,
    required bool onlyProxy,
    required int up,
    required int down,
  }) {
    final failure = _guard(
      actual: actual,
      started: started,
      consent: consent,
      observed: observed,
      sequence: sequence,
      accepts: (identity) => identity.engine == 'mihomo',
    );
    if (failure != null) return failure;
    if (onlyProxy) {
      return const UsageSourceReading._(UsageSourceState.unavailable);
    }
    return _sample(observed, sequence, up, down);
  }

  UsageSourceReading fromMihomoResponse({
    required UsageSourceIdentity? actual,
    required bool started,
    required UsageSourceIdentity? consent,
    required UsageSourceIdentity observed,
    required int sequence,
    required bool onlyProxy,
    required Object? response,
  }) {
    final failure = _guard(
      actual: actual,
      started: started,
      consent: consent,
      observed: observed,
      sequence: sequence,
      accepts: (identity) => identity.engine == 'mihomo',
    );
    if (failure != null) return failure;
    if (onlyProxy ||
        response is! Map<Object?, Object?> ||
        response['up'] is! int ||
        response['down'] is! int) {
      return const UsageSourceReading._(UsageSourceState.unavailable);
    }
    return _sample(
      observed,
      sequence,
      response['up'] as int,
      response['down'] as int,
    );
  }

  UsageSourceReading fromAndroidSingBox({
    required UsageSourceIdentity? actual,
    required bool started,
    required UsageSourceIdentity? consent,
    required UsageSourceIdentity observed,
    required int sequence,
    required Map<Object?, Object?> snapshot,
  }) {
    final failure = _guard(
      actual: actual,
      started: started,
      consent: consent,
      observed: observed,
      sequence: sequence,
      accepts: (identity) => identity.android && identity.engine == 'sing-box',
    );
    if (failure != null) return failure;
    final status = snapshot['status'];
    if (status is! Map<Object?, Object?> ||
        status['trafficAvailable'] != true ||
        status['uploadTotal'] is! int ||
        status['downloadTotal'] is! int) {
      return const UsageSourceReading._(UsageSourceState.unavailable);
    }
    return _sample(
      observed,
      sequence,
      status['uploadTotal'] as int,
      status['downloadTotal'] as int,
    );
  }

  UsageSourceReading? _guard({
    required UsageSourceIdentity? actual,
    required bool started,
    required UsageSourceIdentity? consent,
    required UsageSourceIdentity observed,
    required int sequence,
    required bool Function(UsageSourceIdentity) accepts,
  }) {
    if (actual == null || !started || actual.epoch.isEmpty) {
      return const UsageSourceReading._(UsageSourceState.unavailable);
    }
    if (!accepts(actual)) {
      return const UsageSourceReading._(UsageSourceState.unsupported);
    }
    if (consent != actual) {
      return const UsageSourceReading._(UsageSourceState.disabled);
    }
    if (actual != observed || sequence < 0) {
      return const UsageSourceReading._(UsageSourceState.unavailable);
    }
    return null;
  }

  UsageSourceReading _sample(
    UsageSourceIdentity identity,
    int sequence,
    int up,
    int down,
  ) {
    if (up < 0 || down < 0) {
      return const UsageSourceReading._(UsageSourceState.unavailable);
    }
    return UsageSourceReading._(
      UsageSourceState.ready,
      TotalCounterSample(
        engine: identity.engine,
        epoch: identity.epoch,
        sequence: sequence,
        up: up,
        down: down,
      ),
    );
  }
}
