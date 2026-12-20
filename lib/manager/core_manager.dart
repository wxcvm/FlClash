import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/core/desktop/concord_session.dart';
import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/route_state.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/banner.dart';

class CoreManager extends ConsumerStatefulWidget {
  final Widget child;

  const CoreManager({super.key, required this.child});

  @override
  ConsumerState<CoreManager> createState() => _CoreContainerState();
}

class _CoreContainerState extends ConsumerState<CoreManager>
    with CoreEventListener {
  CoreController get _core => ref.read(coreHandlerProvider);
  late final RouteTracker _routeTracker;
  bool _watchingProxyRoutes = false;
  StreamSubscription<ConcordSession?>? _sessions;

  void _followSession(ConcordSession? session) {
    if (!mounted || !identical(session, nativeCoreRuntime.concord)) return;
    final requests = ref.read(requestsProvider.notifier);
    if (session == null) {
      requests.closeAll();
      return;
    }
    bool current() => mounted && identical(session, nativeCoreRuntime.concord);
    requests.value = ConnectionLog(maxRequestsLength);
    ref.read(dnsQueriesProvider.notifier).value = FixedList(
      maxDnsQueriesLength,
    );
    ref.read(dnsQueryCountProvider.notifier).value = 0;
    ref.read(requestCountProvider.notifier).value = 0;
    session.requests.listen(
      connections: (opened, counters, closed) {
        if (!current()) return;
        if (opened.isNotEmpty) {
          requests.value = requests.value.open(opened);
          ref
              .read(requestCountProvider.notifier)
              .update((n) => n + opened.length);
        }
        if (counters.isNotEmpty) requests.updateTraffic(counters);
        if (closed.isNotEmpty) requests.close(closed);
      },
      dns: (queries, dropped) {
        if (!current()) return;
        final log = ref.read(dnsQueriesProvider.notifier);
        if (queries.isNotEmpty) log.value = log.value.appendAll(queries);
        ref
            .read(dnsQueryCountProvider.notifier)
            .update((n) => n + queries.length + dropped);
      },
      failed: (feed) {
        if (current()) {
          commonPrint.log(
            'Concord $feed stream interrupted',
            logLevel: LogLevel.warning,
          );
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }

  @override
  void initState() {
    super.initState();
    coreEventManager.addListener(this);
    if (system.isDesktop) {
      _sessions = nativeCoreRuntime.sessions.listen(_followSession);
      if (nativeCoreRuntime.concord case final session?) {
        scheduleMicrotask(() => _followSession(session));
      }
    }
    ref.read(updatingActionProvider.notifier);
    _routeTracker = ref.read(routeTrackerProvider.notifier);
    // The proxy page needs live selections even when the dashboard's
    // route probes are not mounted. Release the watch when leaving it.
    ref.listenManual(currentPageLabelProvider, (_, page) {
      final watching = page == PageLabel.proxies;
      if (watching == _watchingProxyRoutes) return;
      _watchingProxyRoutes = watching;
      if (watching) {
        _routeTracker.attach();
      } else {
        _routeTracker.detach();
      }
    }, fireImmediately: true);
    ref.listenManual(
      routeTrackerProvider.select(
        (state) => (state.coreEpoch, state.routeVersion, state.live),
      ),
      (_, next) {
        if (_watchingProxyRoutes &&
            next.$3 &&
            ref.read(appVisibleProvider) &&
            ref.read(coreStatusProvider) == CoreStatus.connected) {
          ref.read(proxiesActionProvider.notifier).updateGroupsDebounce();
        }
      },
    );
    // A rejected profile stays selected on purpose: silently reverting to
    // the previous one hides the error and looks like the switch was lost.
    ref.listenManual(currentProfileIdProvider, (prev, next) {
      if (prev == next) return;
      runAfterFrame(() {
        unawaited(ref.read(setupActionProvider.notifier).fullSetup());
      });
    });
    ref.listenManual(updateParamsProvider, (prev, next) {
      if (prev != next) {
        ref.read(setupActionProvider.notifier).updateConfigDebounce();
      }
    });
    ref.listenManual(setupPatchProvider, (prev, next) {
      if (prev != next) {
        ref
            .read(setupActionProvider.notifier)
            .applyProfileDebounce(silence: true);
      }
    });
    ref.listenManual(globalRulesProvider, (prev, next) {
      if (prev?.value != null && next.hasValue) {
        ref.read(setupActionProvider.notifier).applyIfGlobalRulesUsed();
      }
    });
    ref.listenManual(
      patchClashConfigProvider.select((state) => state.mitm.enable),
      (prev, next) {
        if (prev == false && next) {
          unawaited(ref.read(mitmModulesActionProvider.notifier).autoUpdate());
        }
      },
    );
    ref.listenManual(mitmModulesProvider, (prev, next) {
      if (rsFeature &&
          prev?.value != null &&
          next.hasValue &&
          ref.read(patchClashConfigProvider).mitm.enable) {
        ref
            .read(setupActionProvider.notifier)
            .applyProfileDebounce(silence: true);
      }
    });
    ref.listenManual(appSettingProvider.select((state) => state.openLogs), (
      prev,
      next,
    ) {
      if (prev != next) {
        _syncLogStream();
      }
    });
    // Every Core process starts without a log stream.
    ref.listenManual(coreStatusProvider, (prev, next) {
      if (next == CoreStatus.connected && prev != CoreStatus.connected) {
        _syncLogStream();
      }
      if (nativeCoreRuntime.concord == null &&
          prev == CoreStatus.connected &&
          next != CoreStatus.connected) {
        ref.read(requestsProvider.notifier).closeAll();
      }
    }, fireImmediately: true);
  }

  void _syncLogStream() {
    if (service?.nativeOwnsRuntime == true) return;
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    if (ref.read(appSettingProvider).openLogs) {
      _core.startLog();
    } else {
      _core.stopLog();
    }
  }

  @override
  void dispose() {
    unawaited(_sessions?.cancel());
    coreEventManager.removeListener(this);
    if (_watchingProxyRoutes) {
      _routeTracker.detach();
    }
    super.dispose();
  }

  @override
  Future<void> onDelay(Delay delay) async {
    super.onDelay(delay);
    final proxiesAction = ref.read(proxiesActionProvider.notifier);
    proxiesAction.setDelay(delay);
    debouncer.call(FunctionTag.updateDelay, () async {
      proxiesAction.updateGroupsDebounce();
    }, duration: const Duration(milliseconds: 5000));
  }

  @override
  void onLog(Log log) {
    final safeLog = log.copyWith(payload: redactSensitiveLogText(log.payload));
    ref.read(logsProvider.notifier).add(safeLog);
    if (safeLog.logLevel == LogLevel.error) {
      throttler.call(
        FunctionTag.coreErrorNotifier,
        () => dialogs.showBanner(safeLog.payload, level: BannerLevel.error),
        duration: const Duration(seconds: 3),
        fire: true,
      );
    }
    super.onLog(safeLog);
  }

  @override
  void onDialerLoop(String proxyName) {
    throttler.call(
      FunctionTag.dialerLoopNotifier,
      () => dialogs.showBanner(
        currentAppLocalizations.dialerProxyLoopStopped(proxyName),
        level: BannerLevel.error,
      ),
      duration: const Duration(seconds: 3),
      fire: true,
    );
    super.onDialerLoop(proxyName);
  }

  @override
  void onRequest(TrackerInfo trackerInfo) async {
    if (nativeCoreRuntime.concord != null) return;
    ref.read(requestsProvider.notifier).addRequest(trackerInfo);
    ref.read(requestCountProvider.notifier).update((count) => count + 1);
    super.onRequest(trackerInfo);
  }

  @override
  void onRequestTraffic(Map<String, RequestTraffic> traffic) {
    if (nativeCoreRuntime.concord != null) return;
    ref.read(requestsProvider.notifier).updateTraffic(traffic);
    super.onRequestTraffic(traffic);
  }

  @override
  void onRequestsClosed(Set<String> ids) {
    if (nativeCoreRuntime.concord != null) return;
    ref.read(requestsProvider.notifier).close(ids);
    super.onRequestsClosed(ids);
  }

  @override
  void onDns(DnsQuery dnsQuery) {
    if (nativeCoreRuntime.concord != null) return;
    ref.read(dnsQueriesProvider.notifier).addQuery(dnsQuery);
    ref.read(dnsQueryCountProvider.notifier).update((count) => count + 1);
    super.onDns(dnsQuery);
  }

  @override
  Future<void> onLoaded(String providerName) async {
    final provider = await _core.getExternalProvider(providerName);
    if (!mounted) {
      return;
    }
    ref.read(providersProvider.notifier).setProvider(provider);
    debouncer.call(FunctionTag.loadedProvider, () async {
      if (!mounted) {
        return;
      }
      ref.read(proxiesActionProvider.notifier).updateGroupsDebounce();
    }, duration: const Duration(milliseconds: 5000));
    super.onLoaded(providerName);
  }

  @override
  Future<void> onCrash(String message) async {
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    ref.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    ref.read(coreStopReasonProvider.notifier).value = message;
    ref.read(setupActionProvider.notifier).onCoreLost();
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      dialogs.showBanner(message, level: BannerLevel.error);
    }
    super.onCrash(message);
  }

  @override
  void onGeoUpdate(String geoType, bool updating, bool skipped, String? error) {
    ref
        .read(geoResourceActionProvider.notifier)
        .handleCoreUpdate(geoType, updating, skipped, error);
    super.onGeoUpdate(geoType, updating, skipped, error);
  }

  @override
  void onRouteChanged(RouteSnapshot snapshot) {
    ref.read(routeTrackerProvider.notifier).applySnapshot(snapshot);
    super.onRouteChanged(snapshot);
  }
}
