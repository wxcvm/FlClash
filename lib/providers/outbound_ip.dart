import 'dart:async';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/models/models.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'app.dart';
import 'core.dart';
import 'route_state.dart';
import 'routed_probe.dart';

part 'generated/outbound_ip.g.dart';

/// Keyed by the outbound a lookup pins: a node name, `DIRECT`, or
/// [routedOutbound] for whatever the rules pick right now.
@Riverpod(keepAlive: true)
class OutboundIpProbe extends _$OutboundIpProbe
    with RoutedProbe<String, IpInfo> {
  @override
  RoutedProbeState<String, IpInfo> build() => buildProbe();

  @override
  bool probeConfirmsFailure(String target) => target == routedOutbound;

  @override
  Future<Map<String, ProbeAnswer<IpInfo>>> probe(
    String target,
    RouteState route,
  ) async {
    final proxyName = target == routedOutbound && !route.proxied
        ? directOutbound
        : target;
    final core = ref.read(coreHandlerProvider);
    final (result, value) = target == routedOutbound
        ? await _probeDashboard(core, proxyName, route)
        : await _lookup(core, proxyName, outboundIpTimeoutDuration);
    if (result == null) return const {};
    final exit = result.chains.firstOrNull;
    return {
      target: ProbeAnswer(
        value: value,
        coreEpoch: result.coreEpoch,
        routeVersion: result.routeVersion,
        hits: result.hits,
        timedOut: result.error == probeErrorTimeout,
      ),
      // A node leaves through the same address whatever it is asked for.
      if (value != null && exit != null && exit != target)
        exit: ProbeAnswer(
          value: value,
          coreEpoch: result.coreEpoch,
          routeVersion: result.routeVersion,
          hits: result.nodeHits,
        ),
    };
  }

  Future<(OutboundIpResult, IpInfo?)> _lookup(
    CoreController core,
    String proxyName,
    Duration timeout,
  ) async {
    final result = await lookupOutboundIp(core, proxyName, timeout: timeout);
    return (result, parseOutboundIp(result));
  }

  Future<(OutboundIpResult?, IpInfo?)> _probeDashboard(
    CoreController core,
    String proxyName,
    RouteState route,
  ) {
    final elapsed = Stopwatch()..start();
    var expired = false;
    bool canRetry() =>
        !expired &&
        ref.mounted &&
        ref.read(appVisibleProvider) &&
        ref.read(routeTrackerProvider) == route;

    Future<(OutboundIpResult?, IpInfo?)> run() async {
      (OutboundIpResult?, IpInfo?) first = (null, null);
      try {
        first = await _lookup(core, proxyName, outboundIpTimeoutDuration);
      } on TimeoutException {
        if (!canRetry()) rethrow;
      }
      final remaining = outboundIpTimeoutDuration - elapsed.elapsed;
      if (first.$2 != null ||
          remaining < const Duration(seconds: 1) ||
          !canRetry()) {
        return first;
      }
      return _lookup(core, proxyName, remaining);
    }

    // The IPC guard can outlast the Core's network deadline.
    return run().timeout(
      outboundIpTimeoutDuration + const Duration(seconds: 1),
      onTimeout: () {
        expired = true;
        return (null, null);
      },
    );
  }
}
