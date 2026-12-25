part of '../action.dart';

@Riverpod(keepAlive: true)
class CommonAction extends _$CommonAction {
  CoreController get _core => ref.read(coreHandlerProvider);
  bool _isUpdatingTraffic = false;
  CancelToken? _updateCancelToken;

  @override
  void build() {
    ref.onDispose(() => startMessage.dispose());
  }

  Future<String>? _starting;
  final startMessage = ValueNotifier<String>('');

  void toggleRunning() {
    if (_starting != null || nativeCoreHandoff.busy) return;
    if (system.isDesktop && nativeCoreRuntime.isRunning) {
      unawaited(
        globalState.safeRun(
          () => nativeCoreHandoff.deactivate(restoreMihomo: false),
          silence: false,
        ),
      );
    } else if (ref.read(isStartProvider) ||
        service?.nativeOwnsRuntime == true) {
      unawaited(
        globalState.safeRun(
          () => ref.read(setupActionProvider.notifier).setRunning(false),
        ),
      );
    } else {
      unawaited(globalState.safeRun(() => startPreferred(), silence: false));
    }
  }

  Future<String> startPreferred({
    bool initialize = false,
    bool switchNow = false,
  }) => _starting ??= _startPreferred(
    initialize: initialize,
    switchNow: switchNow,
  ).whenComplete(() => _starting = null);

  Future<String> _startPreferred({
    required bool initialize,
    required bool switchNow,
  }) async {
    final setup = ref.read(setupActionProvider.notifier);
    final intent = setup.runIntentRevision;
    final handoffIntent = setup.externalRunIntentRevision;
    final profile = ref.read(currentProfileProvider);
    final config = ref.read(patchClashConfigProvider);
    final network = ref.read(networkSettingProvider);
    final vpn = ref.read(vpnSettingProvider);
    final choice = preferences.startupCore.value;
    final android = service;
    final tailnet = preferences.tailnetProfiles.value.contains(profile?.id);
    final running = ref.read(isStartProvider);
    final l = currentAppLocalizations;
    startMessage.value = '';
    if (!switchNow && (running || android?.nativeOwnsRuntime == true)) {
      return '';
    }
    bool current() =>
        ref.mounted &&
        choice == preferences.startupCore.value &&
        tailnet == preferences.tailnetProfiles.value.contains(profile?.id) &&
        ref.read(currentProfileProvider) == profile &&
        ref.read(patchClashConfigProvider) == config &&
        ref.read(networkSettingProvider) == network &&
        ref.read(vpnSettingProvider) == vpn &&
        setup.runIntentRevision == intent &&
        ref.read(isStartProvider) == running &&
        !nativeCoreHandoff.blocksMihomoStart &&
        android?.nativeOwnsRuntime != true;
    String report(String message) {
      if (ref.mounted) {
        if (!switchNow && message.isNotEmpty) {
          startMessage.value = message;
          dialogs.showBanner(message);
        }
      }
      return message;
    }

    Future<String> mihomo([CoreConstraint? reason]) async {
      if (running) {
        return reason == null
            ? ''
            : report(l.engineBlocked(reason.describe(l)));
      }
      if (!initialize &&
          ref.read(coreStatusProvider) == CoreStatus.disconnected) {
        setup.resumeOnRestart();
        await ref.read(coreActionProvider.notifier).restartCore();
      } else if (!await setup.setRunning(
        true,
        initialize: initialize || !ref.read(initProvider),
      )) {
        return report(l.engineRejected);
      }
      return reason == null ? '' : report(l.engineFallback(reason.describe(l)));
    }

    if (choice == StartupCore.mihomo ||
        ref.read(safeModeProvider) ||
        (!system.isDesktop && android == null) ||
        profile == null) {
      return mihomo();
    }
    if (nativeCoreHandoff.blocksMihomoStart ||
        android?.nativeOwnsRuntime == true) {
      return report(l.engineStopFirst);
    }
    final kind = choice == StartupCore.singBox
        ? NativeCoreKind.singBox
        : NativeCoreKind.concord;
    final concord = kind == NativeCoreKind.concord;
    StartPlan plan(bool available) => planStart(
      choice,
      config,
      network,
      desktop: system.isDesktop,
      available: available,
      vpnEnabled: vpn.enable,
      tailnet: tailnet,
    );
    Future<String> blocked(StartPlan plan) {
      if (plan.target == StartupCore.mihomo) return mihomo(plan.reason);
      return Future.value(report(l.engineBlocked(plan.reason!.describe(l))));
    }

    final initial = plan(true);
    if (initial.reason != null) return blocked(initial);
    String? executable;
    AndroidNativeStatus? prior;
    if (android != null) {
      prior = await android.getNativeStatus();
      if (!current() ||
          !AndroidCoreActions(prior, refreshFailed: false).canControlMihomo ||
          (prior.state == 'STARTED') != running) {
        return report(l.engineUpdated);
      }
      final actions = AndroidCoreActions(prior, refreshFailed: false);
      final available = concord
          ? actions.canPrepareConcord
          : actions.canPrepareNative;
      if (!available) return blocked(plan(false));
      await ref.read(vpnOptionsProvider.future);
      if (!current()) return report(l.engineUpdated);
      final error = await android.syncState(ref.read(sharedStateProvider));
      if (error.isNotEmpty) return report(l.engineRejected);
    } else {
      executable = await nativeCoreInstaller.installedExecutable(kind);
      if (!current()) return report(l.engineUpdated);
      if (executable == null && switchNow) {
        executable = (await nativeCoreInstaller.installLatest(kind)).executable;
        if (!current()) return report(l.engineUpdated);
      }
      if (executable == null) return blocked(plan(false));
    }
    if (!current()) return report(l.engineUpdated);
    final canFallback =
        choice == StartupCore.automatic &&
        !tailnet &&
        !config.mitm.enable &&
        !running;
    var readyToRestore = false;
    if (android != null && canFallback) {
      readyToRestore =
          await setup.inputsApplied() ||
          await setup.applyProfile(force: true, silence: true);
      if (!current()) return report(l.engineUpdated);
    }
    final yaml = await setup.getProfileWithId(profile.id);
    if (!current()) return report(l.engineUpdated);
    final home = await appPath.homeDirPath;
    final directory = await Directory(
      home,
    ).createTemp(concord ? 'concord-clash-' : 'singbox-clash-');
    var retained = false;
    var submitted = false;
    try {
      final file = concord
          ? await createConcordCandidate(
              yaml,
              directory,
              android == null ? config.mixedPort : 17890,
              androidSelection: android == null ? null : profile.selectedMap,
              profileId: profile.id,
              tailscale: tailnet,
              includeMitm: config.mitm.enable,
            )
          : await createClashNativeCandidateFromYaml(
              yaml,
              directory,
              selected: profile.selectedMap,
              inbounds: nativeSubscriptionInbounds(
                tun: android != null || config.tun.enable,
                ipv6: android == null ? config.ipv6 : vpn.ipv6,
                mixedPort: android == null && config.mixedPort > 0
                    ? config.mixedPort
                    : null,
              ),
            );
      if (!current()) return report(l.engineUpdated);
      if (android != null) {
        final candidate = concord
            ? await file.rename(join(directory.path, 'concord.json'))
            : file;
        final latest = await android.getNativeStatus();
        if (!current() ||
            latest.engine != prior!.engine ||
            latest.startedAt != prior.startedAt ||
            latest.state != prior.state ||
            !(concord ? latest.concordAvailable : latest.available)) {
          return report(l.engineUpdated);
        }
        submitted = true;
        retained = true;
        final outcome = await android.startNativeCore(
          candidate.path,
          allowFallback: readyToRestore,
        );
        retained = outcome.started;
        if (!outcome.started) {
          final status = android.nativeStatus.value;
          if (outcome.restoredMihomo && status?.engine == 'mihomo') {
            setup.adoptAndroidNativeStatus(status!);
          }
          return report(
            AndroidNativeStartDisposition.fromResult(
              outcome,
              before: prior,
              after: status,
              refreshFailed: android.nativeStatusUnavailable.value,
              expectedEngine: concord ? 'concord' : 'sing-box',
            ).failureMessage(l),
          );
        }
      } else {
        final persistentHome = concord
            ? join(home, 'concord-tailnet', profile.id.toString())
            : null;
        if (persistentHome != null) {
          await Directory(persistentHome).create(recursive: true);
        }
        if (!current()) return report(l.engineUpdated);
        try {
          await nativeCoreHandoff.activate(
            NativeCoreSpec(
              kind: kind,
              executable: executable!,
              configPath: file.path,
              profileId: profile.id,
              selection: concord ? profile.selectedMap : const {},
              tailnetHome: tailnet ? persistentHome : null,
              concordHome: persistentHome,
            ),
            stillWanted: () =>
                ref.mounted &&
                setup.externalRunIntentRevision == handoffIntent &&
                ref.read(currentProfileProvider) == profile &&
                ref.read(patchClashConfigProvider) == config &&
                ref.read(networkSettingProvider) == network &&
                tailnet ==
                    preferences.tailnetProfiles.value.contains(profile.id) &&
                choice == preferences.startupCore.value,
            shouldRestorePrevious: () =>
                ref.mounted && setup.externalRunIntentRevision == handoffIntent,
          );
        } finally {
          retained = nativeCoreRuntime.activeSpec?.configPath == file.path;
        }
      }
      return '';
    } catch (_) {
      if (!submitted && canFallback && current()) {
        return mihomo(CoreConstraint.rejected);
      }
      return report(l.engineRejected);
    } finally {
      if (!retained && await directory.exists())
        await directory.delete(recursive: true);
    }
  }

  void updateSpeedStatistics() {
    ref
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(showTrayTitle: !state.showTrayTitle));
  }

  void updateMonochromeTrayIcon() {
    ref
        .read(appSettingProvider.notifier)
        .update(
          (state) =>
              state.copyWith(monochromeTrayIcon: !state.monochromeTrayIcon),
        );
  }

  void updateMode() {
    ref.read(patchClashConfigProvider.notifier).update((state) {
      final index = Mode.values.indexWhere((item) => item == state.mode);
      if (index == -1) return state;
      final nextIndex = index + 1 > Mode.values.length - 1 ? 0 : index + 1;
      return state.copyWith(mode: Mode.values[nextIndex]);
    });
  }

  @protected
  bool get trafficHandoffBusy => nativeCoreHandoff.busy;

  @protected
  Stream<bool> get trafficHandoffChanges => nativeCoreHandoff.busyChanges;

  Future<void> updateTraffic() async {
    if (_isUpdatingTraffic || service?.nativeOwnsRuntime == true) {
      return;
    }
    final displayRef = ref;
    _isUpdatingTraffic = true;
    final listeners = <ProviderSubscription<Object?>>[];
    StreamSubscription<bool>? handoff;
    void Function()? removeDispose;
    var stale = false;
    void watch<T>(ProviderListenable<T> source) {
      listeners.add(displayRef.listen(source, (_, _) => stale = true));
    }

    final proxyOnly = appSettingProvider.select(
      (state) => state.onlyStatisticsProxy,
    );
    final running = runTimeProvider.select((value) => value != null);
    Object desktopContext() => (
      displayRef.read(running),
      displayRef.read(suspendProvider),
      displayRef.read(coreStatusProvider),
      displayRef.read(proxyOnly),
      trafficHandoffBusy,
      nativeCoreRuntime.activeKind,
      nativeCoreHandoff.recoveryPending,
    );
    try {
      final onlyStatisticsProxy = displayRef.read(proxyOnly);
      final before = system.isDesktop ? desktopContext() : null;
      if (before != null) {
        watch(running);
        watch(suspendProvider);
        watch(coreStatusProvider);
        watch(proxyOnly);
        handoff = trafficHandoffChanges.listen((_) => stale = true);
        removeDispose = displayRef.onDispose(
          () => unawaited(handoff?.cancel()),
        );
      }
      final [traffic, totalTraffic] = await Future.wait([
        _readTraffic(() => _core.getTraffic(onlyStatisticsProxy)),
        _readTraffic(() => _core.getTotalTraffic(onlyStatisticsProxy)),
      ]);
      if (!displayRef.mounted || service?.nativeOwnsRuntime == true) return;
      if (before != null &&
          (desktopContext() != before || stale || trafficHandoffBusy)) {
        return;
      }
      if (traffic != null) {
        displayRef.read(trafficsProvider.notifier).addTraffic(traffic);
      }
      if (totalTraffic != null) {
        displayRef.read(totalTrafficProvider.notifier).value = totalTraffic;
      }
    } finally {
      for (final listener in listeners) {
        listener.close();
      }
      if (displayRef.mounted) removeDispose?.call();
      unawaited(handoff?.cancel());
      _isUpdatingTraffic = false;
    }
  }

  Future<Traffic?> _readTraffic(Future<Traffic> Function() request) async {
    try {
      return await request();
    } catch (error) {
      commonPrint.log(
        'updateTraffic error: $error',
        logLevel: coreFailureLogLevel(error),
      );
      return null;
    }
  }

  Future<bool> autoCheckUpdate() async {
    final setting = ref.read(appSettingProvider);
    if (!setting.autoCheckUpdate) return false;
    final Map<String, dynamic>? res;
    try {
      res = await request.checkForUpdate(setting.updateChannel);
    } catch (error) {
      commonPrint.log(
        'checkForUpdate failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      return false;
    }
    await checkUpdateResultHandle(data: res);
    return res != null;
  }

  TextSpan _releaseSpan(BuildContext context, String tagName, String? body) {
    final version = parseReleaseChangelog(body);
    return TextSpan(
      text: '$tagName \n',
      style: AppTextStyle.title2.of(context),
      children: version == null
          ? [
              TextSpan(text: '\n', style: AppTextStyle.subheadline.of(context)),
              for (final submit in parseReleaseBody(body))
                TextSpan(
                  text: '- $submit \n',
                  style: AppTextStyle.subheadline.of(context),
                ),
            ]
          : _changelogSpans(context, version),
    );
  }

  List<TextSpan> _changelogSpans(
    BuildContext context,
    ChangelogVersion version,
  ) {
    return [
      for (final group in version.visibleGroups) ...[
        TextSpan(
          text:
              '\n${changelogGroupTitle(currentAppLocalizations, group.type)}\n',
          style: AppTextStyle.subheadline
              .of(context, emphasized: true)
              .copyWith(
                color: group.type == ChangelogType.breaking
                    ? context.colorScheme.error
                    : context.colorScheme.primary,
              ),
        ),
        for (final entry in group.entries)
          TextSpan(
            text: '• ${entry.text}\n',
            style: AppTextStyle.subheadline.of(context),
          ),
      ],
    ];
  }

  Future<void> checkUpdateResultHandle({
    Map<String, dynamic>? data,
    bool isUser = false,
  }) async {
    if (data != null) {
      final context = globalState.navigatorKey.currentContext!;
      final tag = data['tag_name'] as String;
      final asset = selfUpdateAsset;
      final canInstall = asset != null && data['asset_available'] != false;
      final res = await dialogs.showMessage(
        title: currentAppLocalizations.discoverNewVersion,
        message: _releaseSpan(context, tag, data['body'] as String?),
        confirmText: canInstall
            ? currentAppLocalizations.update
            : currentAppLocalizations.goDownload,
        cancelText: isUser ? null : currentAppLocalizations.noLongerRemind,
      );
      if (res == true) {
        if (!canInstall) {
          _openReleasePage(tag);
        } else {
          unawaited(_downloadUpdate(tag, _updateAssetName(tag, asset, data)));
        }
      } else if (!isUser && res == false) {
        ref
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(autoCheckUpdate: false));
      }
    } else if (isUser) {
      unawaited(
        dialogs.showAlert(
          title: currentAppLocalizations.checkUpdate,
          message: TextSpan(text: currentAppLocalizations.checkUpdateError),
        ),
      );
    }
  }

  void _openReleasePage(String tag) {
    unawaited(openReleasePage(tag));
  }

  /// Downloads the latest release for this build even when it is not newer.
  Future<void> testUpdateDownload() async {
    final asset = selfUpdateAsset;
    if (asset == null || ref.read(updateDownloadStateProvider) != null) {
      return;
    }
    final channel = ref.read(appSettingProvider).updateChannel;
    final release = await globalState.loadingRun(
      () => request.newestRelease(channel),
      title: currentAppLocalizations.updateDownloadTest,
      tag: LoadingTag.checkUpdate,
    );
    if (release == null) return;
    final tag = release['tag_name'] as String;
    if (release['asset_available'] == false) {
      _openReleasePage(tag);
      return;
    }
    await _downloadUpdate(tag, _updateAssetName(tag, asset, release));
  }

  String _updateAssetName(
    String tag,
    SelfUpdateAsset asset,
    Map<String, dynamic> release,
  ) {
    final name = release['asset_name'];
    return name is String && updateAssetNames(tag, asset).contains(name)
        ? name
        : updateAssetName(tag, asset);
  }

  Future<void> _downloadUpdate(String tag, String name) async {
    final download = ref.read(updateDownloadStateProvider.notifier);
    if (download.value != null) return;
    final cancelToken = CancelToken();
    _updateCancelToken = cancelToken;
    download.value = UpdateDownloading(tag);
    dialogs.showBanner(currentAppLocalizations.updateDownloadStarted);
    try {
      final directory = await appPath.updateDirPath;
      await clearUpdateDownloads();
      await Directory(directory).create(recursive: true);
      var shown = 0;
      final verified = await request.downloadVerifiedRelease(
        tag: tag,
        name: name,
        directory: directory,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          // Every chunk would otherwise rebuild the status on its own frame.
          final step = total > 0 ? total / 100 : 1 << 20;
          if (received - shown < step && received != total) return;
          shown = received;
          download.value = UpdateDownloading(
            tag,
            received: received,
            total: total,
          );
        },
      );
      final ready = switch (macosAppUpdate) {
        final macos? => await macos.stage(verified.path, directory),
        null => verified.path,
      };
      if (cancelToken.cancelError case final cancelled?) throw cancelled;
      download.value = UpdateReady(tag, ready, sha256: verified.sha256);
      dialogs.showBanner(
        currentAppLocalizations.updateReadyTip,
        level: BannerLevel.success,
        onTap: () => unawaited(installUpdate()),
      );
    } catch (error) {
      // Keep the download slot occupied until cleanup finishes. Otherwise a
      // retry can create a new file while the previous attempt deletes it.
      try {
        await clearUpdateDownloads();
      } finally {
        download.value = null;
      }
      if (error is DioException && CancelToken.isCancel(error)) {
        return;
      }
      if (error is ReleaseFileMissingException) {
        _openReleasePage(tag);
        dialogs.showBanner(currentAppLocalizations.updateFileMissing);
        return;
      }
      commonPrint.log(
        'Update download failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      await _showUpdateFailure(
        tag,
        userFacingErrorMessage(error, currentAppLocalizations),
      );
    } finally {
      if (identical(_updateCancelToken, cancelToken)) {
        _updateCancelToken = null;
      }
    }
  }

  void cancelUpdateDownload() {
    _updateCancelToken?.cancel();
  }

  Future<void> discardUpdate() async {
    if (ref.read(updateDownloadStateProvider) is! UpdateReady) return;
    ref.read(updateDownloadStateProvider.notifier).value = null;
    await clearUpdateDownloads();
  }

  bool _installingUpdate = false;

  Future<void> installUpdate() async {
    if (_installingUpdate) return;
    final download = ref.read(updateDownloadStateProvider);
    if (download is! UpdateReady) return;
    if (system.isAndroid) {
      final installer = app;
      if (installer == null) return;
      _installingUpdate = true;
      try {
        if (!await installer.canRequestPackageInstalls()) {
          if (!ref.mounted ||
              ref.read(updateDownloadStateProvider) != download) {
            return;
          }
          final open = await dialogs.showMessage(
            title: currentAppLocalizations.updateInstallPermissionRequired,
            message: TextSpan(
              text: currentAppLocalizations.updateInstallPermissionDesc,
            ),
            confirmText: currentAppLocalizations.openSettings,
          );
          if (open == true &&
              !await installer.openInstallPermissionSettings()) {
            if (!ref.mounted) return;
            await _showUpdateFailure(
              download.tag,
              currentAppLocalizations.updateInstallFailed,
            );
          }
          return;
        }
        if (!ref.mounted || ref.read(updateDownloadStateProvider) != download) {
          return;
        }
        if (await installer.openPackageInstaller(download.path)) {
          // The external activity owns the install flow and may read the
          // content URI later. Keep the verified APK and the retry entry.
          return;
        }
        final status = await installer.installVerifiedPackage(
          download.path,
          onSuccess: () async {
            if (!ref.mounted ||
                ref.read(updateDownloadStateProvider) != download) {
              return;
            }
            ref.read(updateDownloadStateProvider.notifier).value = null;
            await clearUpdateDownloads();
          },
        );
        if (!ref.mounted || ref.read(updateDownloadStateProvider) != download) {
          return;
        }
        if (status == null || packageInstallFailed(status)) {
          await _showUpdateFailure(
            download.tag,
            currentAppLocalizations.updateInstallFailed,
          );
        }
      } on PlatformException catch (error) {
        commonPrint.log(
          'Update installer failed: ${compactError(error)}',
          logLevel: LogLevel.warning,
        );
        if (ref.mounted) {
          ref.read(updateDownloadStateProvider.notifier).value = download;
          await _showUpdateFailure(
            download.tag,
            currentAppLocalizations.updateInstallFailed,
          );
        }
      } finally {
        _installingUpdate = false;
      }
      return;
    }
    if (ref.read(safeModeProvider)) return;
    if (macosAppUpdate case final macos?) {
      _installingUpdate = true;
      try {
        await _installMacosUpdate(macos, download);
      } finally {
        _installingUpdate = false;
      }
      return;
    }
    if (!system.isWindows) return;
    _installingUpdate = true;
    try {
      final checksum = download.sha256;
      final before = ref.read(configProvider);
      final running = ref.read(isStartProvider) || nativeCoreRuntime.isRunning;
      final native = nativeCoreRuntime.activeSpec;
      final setup = ref.read(setupActionProvider.notifier);
      final runRevision = setup.runIntentRevision;
      bool runtimeUnchanged() =>
          ref.read(configProvider) == before &&
          setup.runIntentRevision == runRevision &&
          (ref.read(isStartProvider) || nativeCoreRuntime.isRunning) ==
              running &&
          nativeCoreRuntime.activeSpec == native &&
          !nativeCoreHandoff.busy;
      if (nativeCoreHandoff.busy) throw StateError('Core handoff is active');
      if (running &&
          native != null &&
          await detectNativeHttpEndpoint(native) == null &&
          await detectNativeTunConfiguration(native) == null) {
        throw StateError(
          'Active native connection has no verifiable HTTP or TUN path',
        );
      }
      final transaction = await WindowsUpdateTransaction.prepare(
        saveConfig: () => preferences.saveConfig(before),
        installer: download.path,
        installerSha256: checksum,
        installDir: appPath.executableDirPath,
        dataDir: await appPath.homeDirPath,
        running: running,
        tun: before.patchClashConfig.tun.enable,
        systemProxy: before.networkProps.systemProxy,
        nativeCore: native,
      );
      await database.customStatement('VACUUM INTO ?', [
        transaction.databaseSnapshot,
      ]);
      if (!runtimeUnchanged()) {
        throw StateError('Runtime changed while staging update');
      }
      final started = windows?.runas(
        appPath.helperPath,
        '--watch-update ${transaction.id} $checksum $pid',
      );
      if (started != true || !await transaction.waitUntilArmed()) {
        throw StateError('Offline update watchdog was not armed');
      }
      if (!runtimeUnchanged()) {
        throw StateError('Runtime changed before update handoff');
      }
      await ref.read(systemActionProvider.notifier).handoffUpdate(transaction);
    } catch (error) {
      commonPrint.log(
        'Update staging failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      await _showUpdateFailure(
        download.tag,
        currentAppLocalizations.updateInstallFailed,
      );
    } finally {
      _installingUpdate = false;
    }
  }

  Future<void> _installMacosUpdate(
    MacosAppUpdate macos,
    UpdateReady download,
  ) async {
    try {
      final started = await macos.install(
        staged: download.path,
        tag: download.tag,
        marker: await macosInstallFailurePath,
      );
      if (!started) return;
    } catch (error) {
      commonPrint.log(
        'Update install failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      await _showUpdateFailure(
        download.tag,
        currentAppLocalizations.updateInstallFailed,
      );
      return;
    }
    await ref.read(systemActionProvider.notifier).handleExit();
  }

  /// Clears what an earlier update left behind and reports a macOS install
  /// that could not finish after the app quit.
  Future<void> settleUpdateDownloads() async {
    final failure = system.isMacOS
        ? await takeMacosInstallFailure(await macosInstallFailurePath)
        : null;
    await clearUpdateDownloads();
    if (failure == null) return;
    commonPrint.log(
      'Update install failed: ${failure.reason}',
      logLevel: LogLevel.warning,
    );
    await _showUpdateFailure(
      failure.tag,
      currentAppLocalizations.updateInstallFailed,
    );
  }

  Future<void> _showUpdateFailure(String tag, String message) async {
    final res = await dialogs.showMessage(
      title: currentAppLocalizations.updateFailed,
      message: TextSpan(text: message),
      confirmText: currentAppLocalizations.goDownload,
    );
    if (res == true) {
      _openReleasePage(tag);
    }
  }
}
