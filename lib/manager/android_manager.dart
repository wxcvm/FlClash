import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/banner.dart';

class AndroidManager extends ConsumerStatefulWidget {
  final Widget child;

  const AndroidManager({super.key, required this.child});

  @override
  ConsumerState<AndroidManager> createState() => _AndroidContainerState();
}

class _AndroidContainerState extends ConsumerState<AndroidManager>
    with ServiceListener, WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual(appSettingProvider.select((state) => state.hidden), (
      prev,
      next,
    ) {
      app?.updateExcludeFromRecents(next);
    }, fireImmediately: true);
    ref.listenManual(loadedLocaleProvider, (prev, next) {
      if (prev != null && prev != next && !safeModeBuild) {
        app?.initShortcuts();
      }
    });
    ref.listenManual(sharedStateProvider, (prev, next) {
      if (prev != next) {
        debouncer.call(FunctionTag.saveSharedFile, () async {
          await preferences.saveShareState(next);
        }, duration: const Duration(seconds: 1));
        unawaited(_syncSharedState(next));
      }
    });
    service?.addListener(this);
    service?.nativeStatus.addListener(_nativeStatusChanged);
    // Initial status is delivered asynchronously; do not modify providers during mount.
    unawaited(_refreshNativeStatus());
    app?.onPackagesChanged = _reloadPackages;
  }

  Future<void> _syncSharedState(SharedState state) async {
    try {
      final error = await service?.syncState(state);
      if (error != null && error.isNotEmpty) throw StateError(error);
    } catch (error) {
      commonPrint.log(
        'Android state sync failed: $error',
        logLevel: LogLevel.warning,
      );
    }
  }

  bool _wasNative = false;
  (String, String, int, bool)? _lastNativeState;
  int _nativeRevision = 0;

  Future<void> _refreshNativeStatus() async {
    try {
      await service?.getNativeStatus();
    } catch (error) {
      commonPrint.log(
        'Android native status: $error',
        logLevel: LogLevel.debug,
      );
    }
  }

  void _nativeStatusChanged() {
    if (!mounted) return;
    final status = service?.nativeStatus.value;
    if (status == null) return;
    final signature = (
      status.engine,
      status.state,
      status.startedAt,
      status.ownsRuntime,
    );
    if (_lastNativeState == signature) return;
    _lastNativeState = signature;
    final wasNative = _wasNative;
    _wasNative = status.ownsRuntime;
    if (!wasNative && !_wasNative) return;
    final revision = ++_nativeRevision;
    if (_wasNative) {
      if (status.state == 'STARTED') {
        ref.read(requestsProvider.notifier).value = ConnectionLog(
          maxRequestsLength,
        );
        ref.read(dnsQueriesProvider.notifier).value = FixedList(
          maxDnsQueriesLength,
        );
        ref.read(requestCountProvider.notifier).value = 0;
        ref.read(dnsQueryCountProvider.notifier).value = 0;
      }
      ref.read(setupActionProvider.notifier).adoptAndroidNativeStatus(status);
      return;
    }
    if (status.state == 'STARTING' || status.state == 'STOPPING') {
      _wasNative = true;
      return;
    }
    ref.read(requestsProvider.notifier).closeAll();
    ref.read(setupActionProvider.notifier).adoptAndroidNativeStatus(status);
    unawaited(_restoreMihomoView(revision));
  }

  Future<void> _restoreMihomoView(int revision) async {
    try {
      await ref.read(coreActionProvider.notifier).initCore();
      if (!mounted ||
          revision != _nativeRevision ||
          service?.nativeOwnsRuntime == true)
        return;
      // A retired Core reopened while idle needs the original stopped-state profile.
      // On switch-back, the native controller already restored the running profile.
      if (service?.nativeStatus.value?.engine == 'idle') {
        await ref
            .read(setupActionProvider.notifier)
            .applyProfile(force: true, silence: true);
      }
      if (!mounted ||
          revision != _nativeRevision ||
          service?.nativeOwnsRuntime == true)
        return;
      if (ref.read(appSettingProvider).openLogs) {
        await ref.read(coreHandlerProvider).startLog();
      }
    } catch (error) {
      commonPrint.log(
        'Restore Mihomo view: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
  }

  /// A reload reads every installed app's label, and a round of store updates
  /// reports each app on its own.
  void _reloadPackages() {
    if (ref.read(packagesProvider).isEmpty) {
      return;
    }
    debouncer.call(FunctionTag.reloadPackages, () async {
      if (mounted) {
        await ref.read(systemActionProvider.notifier).getPackages();
      }
    }, duration: const Duration(seconds: 2));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refreshNativeStatus());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    debouncer.cancel(FunctionTag.reloadPackages);
    if (app?.onPackagesChanged == _reloadPackages) {
      app?.onPackagesChanged = null;
    }
    service?.nativeStatus.removeListener(_nativeStatusChanged);
    service?.removeListener(this);
    super.dispose();
  }

  @override
  void onServiceEvent(CoreEvent event) {
    if (service?.nativeOwnsRuntime == true) return;
    coreEventManager.sendEvent(event);
    super.onServiceEvent(event);
  }

  @override
  void onServiceStopped([ServiceStartFailure? failure]) {
    if (service?.nativeOwnsRuntime == true || _wasNative) {
      unawaited(_refreshNativeStatus());
      return;
    }
    unawaited(ref.read(setupActionProvider.notifier).setRunning(false));
    if (failure != null) {
      dialogs.showBanner(failure.label, level: BannerLevel.error);
    }
    super.onServiceStopped(failure);
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
