part of '../action.dart';

@Riverpod(keepAlive: true)
class CoreAction extends _$CoreAction {
  CoreController get _core => ref.read(coreHandlerProvider);

  int _requestedRestartRevision = 0;
  Future<bool>? _restartOperation;
  int _networkEventRevision = 0;
  int _networkVerifications = 0;
  DateTime? _lastNetworkRecovery;
  DateTime? _lastWatchdogRestart;

  @override
  void build() {
    ref.listen(isStartProvider, (_, _) => _networkEventRevision++);
    ref.listen(suspendProvider, (_, _) => _networkEventRevision++);
    ref.listen(coreStatusProvider, (_, _) => _networkEventRevision++);
    ref.listen(currentProfileIdProvider, (_, _) => _networkEventRevision++);
    if (system.isWindows) {
      final timer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (_networkVerifications != 0 ||
            !ref.read(isStartProvider) ||
            ref.read(suspendProvider) ||
            nativeCoreRuntime.blocksMihomoStart) {
          return;
        }
        unawaited(verifyNetworkAfterResume(watchdog: true));
      });
      ref.onDispose(timer.cancel);
    }
  }

  Future<void> initCore() async {
    if (service?.nativeOwnsRuntime == true) return;
    final isInit = await _core.isInit;

    final version = ref.read(versionProvider);
    if (!isInit) {
      await _core.init(version);
    } else {
      await ref.read(proxiesActionProvider.notifier).updateGroups();
      await ref.read(providersProvider.notifier).syncProviders();
    }
  }

  Future<void> startCore() async {
    ref.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
    try {
      final result = await startLifecycle();
      await _applyLifecycleResult(result);
    } catch (error) {
      _markStopped(error);
      dialogs.showBanner(
        ref.read(coreStopReasonProvider) ?? '',
        level: BannerLevel.error,
      );
    }
  }

  void _markStopped(Object error) {
    ref.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    final reason = userFacingErrorMessage(error, currentAppLocalizations);
    ref.read(coreStopReasonProvider.notifier).value = reason.isEmpty
        ? null
        : reason;
  }

  @protected
  Future<CoreLifecycleResult> startLifecycle() {
    return _core.start();
  }

  @protected
  Future<CoreLifecycleResult> restartLifecycle() {
    return _core.restart();
  }

  // Nothing in lib/ calls CoreController.stop(); only close() (app exit)
  // supersedes a start/restart. statusFirst lets onCrash catch a crash
  // during initCore itself (it early-returns unless status is connected).
  Future<bool> _applyLifecycleResult(
    CoreLifecycleResult result, {
    bool statusFirst = false,
  }) async {
    if (result.outcome == CoreLifecycleOutcome.superseded) {
      return false;
    }
    if (statusFirst) {
      ref.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      await initCore();
    } else {
      await initCore();
      ref.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    }
    if (rsFeature && ref.read(patchClashConfigProvider).mitm.enable) {
      unawaited(ref.read(mitmTrustStateProvider.notifier).refresh());
    }
    return true;
  }

  Future<void> closeConnection(String id) =>
      ref.read(androidConcordProvider)?.closeOne(id) ??
      nativeCoreRuntime.closeTrackedConnection(id, _core.closeConnection);

  Future<void> closeConnections() async {
    await (ref.read(androidConcordProvider)?.closeAll() ??
        nativeCoreRuntime.concord?.api.closeConnections() ??
        _core.closeConnections());
  }

  Future<void> reportNetworkChange() async {
    _networkEventRevision++;
    if (service?.nativeOwnsRuntime == true) return;
    if (ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    try {
      await _core.reportNetworkChange();
    } catch (error) {
      commonPrint.log(
        'reportNetworkChange error: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
  }

  /// Wake and same-transport reconnects do not prove that connections are
  /// broken. Reuse the core's bounded route health probe before resetting.
  Future<void> verifyNetworkAfterResume({
    bool refreshPath = false,
    bool watchdog = false,
  }) async {
    final revision = ++_networkEventRevision;
    final route = ref.read(routeTrackerProvider);
    bool current() =>
        ref.mounted &&
        revision == _networkEventRevision &&
        ref.read(isStartProvider) &&
        !ref.read(suspendProvider) &&
        ref.read(coreStatusProvider) == CoreStatus.connected &&
        ref.read(routeTrackerProvider).hostEpoch == route.hostEpoch &&
        service?.nativeOwnsRuntime != true &&
        !(system.isDesktop && nativeCoreRuntime.blocksMihomoStart);
    if (!current()) return;
    _networkVerifications++;
    try {
      if (watchdog &&
          await confirmDesktopCoreTimeout(
            ping: () async {
              await _core.invokeMethod(
                method: CoreMethod.coreInitialized,
                timeout: const Duration(seconds: 5),
              );
            },
            isCurrent: current,
          )) {
        final last = _lastWatchdogRestart;
        if (current() &&
            (last == null ||
                DateTime.now().difference(last) >=
                    const Duration(minutes: 5))) {
          _lastWatchdogRestart = DateTime.now();
          await restartCore();
        }
        return;
      }
      if (!current()) return;
      // Health checks also repair local listeners. Only throttle DNS
      // refresh itself, not the verification or local listener recovery.
      final recover = await verifyDesktopNetwork(
        check: _core.checkNetworkHealth,
        read: _core.getNetworkHealth,
        isCurrent: current,
        startedAt: DateTime.now().millisecondsSinceEpoch,
        refreshPath: refreshPath ? _core.reportNetworkChange : null,
        mayRecover: () {
          final last = _lastNetworkRecovery;
          return last == null ||
              DateTime.now().difference(last) >= const Duration(minutes: 2);
        },
      );
      if (!recover || !current()) return;
      if (!refreshPath) {
        await _core.reportNetworkChange();
        if (!current()) return;
        final stillBroken = await verifyDesktopNetwork(
          check: _core.checkNetworkHealth,
          read: _core.getNetworkHealth,
          isCurrent: current,
          startedAt: DateTime.now().millisecondsSinceEpoch,
        );
        if (!stillBroken || !current()) return;
      }
      _lastNetworkRecovery = DateTime.now();
      await _core.recoverNetwork();
    } catch (error) {
      commonPrint.log(
        'Wake network verification failed: $error',
        logLevel: coreFailureLogLevel(error),
      );
    } finally {
      _networkVerifications--;
    }
  }

  Future<void> forceGc() async {
    await _core.forceGc();
  }

  Future<void> crash() async {
    await _core.crash();
  }

  Future<bool> restartCore() {
    if (service?.nativeOwnsRuntime == true) return Future.value(false);
    _requestedRestartRevision++;
    final activeOperation = _restartOperation;
    if (activeOperation != null) {
      return activeOperation;
    }

    final operation = _runRestartWorker();
    _restartOperation = operation;
    return operation;
  }

  Future<bool> _runRestartWorker() async {
    final setup = ref.read(setupActionProvider.notifier);
    var authorizedNow = false;
    try {
      ref.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
      if (ref.read(patchClashConfigProvider).tun.enable) {
        authorizedNow = await setup._authorizeTunBeforeRestart();
      }
      final result = await restartLifecycle();
      if (!await _applyLifecycleResult(result, statusFirst: true)) {
        return false;
      }

      var appliedRevision = 0;
      var applied = true;
      while (appliedRevision < _requestedRestartRevision) {
        final revision = _requestedRestartRevision;
        if (ref.read(setupActionProvider.notifier).wantsRunning) {
          applied = await ref
              .read(setupActionProvider.notifier)
              .setRunning(true, initialize: true);
        } else {
          applied = await ref
              .read(setupActionProvider.notifier)
              .applyProfile(force: true);
        }
        appliedRevision = revision;
      }
      return applied;
    } catch (error) {
      if (authorizedNow) {
        setup._forgetTunAuthorization();
      }
      _markStopped(error);
      rethrow;
    } finally {
      _restartOperation = null;
    }
  }
}
