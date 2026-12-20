part of '../action.dart';

// The embedded desktop listener is loopback-only. Do not silently discard
// custom listeners or PAC settings when choosing the homepage engine.
bool supportsConcordQuickStart(
  PatchClashConfig config,
  NetworkProps network, {
  required bool desktop,
}) =>
    !config.mitm.enable &&
    !config.allowLan &&
    !network.authentication.enable &&
    config.mode == Mode.rule &&
    config.socksPort == 0 &&
    config.port == 0 &&
    config.redirPort == 0 &&
    config.tproxyPort == 0 &&
    (!desktop ||
        (!config.tun.enable && !network.pacMode && config.mixedPort > 0));

@Riverpod(keepAlive: true)
class CommonAction extends _$CommonAction {
  CoreController get _core => ref.read(coreHandlerProvider);
  bool _isUpdatingTraffic = false;
  CancelToken? _updateCancelToken;

  @override
  void build() {}

  bool _startingPreferred = false;

  void toggleRunning() {
    if (_startingPreferred || nativeCoreHandoff.busy) return;
    if (system.isDesktop &&
        nativeCoreRuntime.activeKind == NativeCoreKind.concord) {
      unawaited(
        globalState.safeRun(nativeCoreHandoff.deactivate, silence: false),
      );
      return;
    }
    if (preferences.preferConcord &&
        ref.read(initProvider) &&
        !ref.read(isStartProvider) &&
        service?.nativeOwnsRuntime != true &&
        (system.isDesktop || system.isAndroid)) {
      _startingPreferred = true;
      unawaited(
        globalState
            .safeRun(_startPreferred, silence: false)
            .whenComplete(() => _startingPreferred = false),
      );
      return;
    }
    _toggleMihomo();
  }

  Future<void> _startPreferred() async {
    final profile = ref.read(currentProfileProvider);
    final config = ref.read(patchClashConfigProvider);
    final network = ref.read(networkSettingProvider);
    final android = system.isAndroid ? service : null;
    if (profile == null ||
        !supportsConcordQuickStart(
          config,
          network,
          desktop: system.isDesktop,
        )) {
      _toggleMihomo();
      return;
    }
    bool current() =>
        ref.mounted &&
        preferences.preferConcord &&
        ref.read(currentProfileProvider) == profile &&
        ref.read(patchClashConfigProvider) == config &&
        ref.read(networkSettingProvider) == network &&
        !ref.read(isStartProvider) &&
        !nativeCoreHandoff.blocksMihomoStart &&
        android?.nativeOwnsRuntime != true;
    String? executable;
    if (android != null) {
      final status = await android.getNativeStatus();
      if (!current() || status.state != 'STOPPED' || status.engine != 'idle') {
        return;
      }
      if (!status.concordAvailable ||
          !AndroidCoreActions(status, refreshFailed: false).canPrepareNative) {
        _toggleMihomo();
        return;
      }
    } else {
      executable = await nativeCoreInstaller.installedExecutable(
        NativeCoreKind.concord,
      );
      if (!current()) return;
      if (executable == null) {
        _toggleMihomo();
        return;
      }
    }
    final yaml = await ref
        .read(setupActionProvider.notifier)
        .getProfileWithId(profile.id);
    if (!current()) return;
    final directory = await Directory(
      await appPath.homeDirPath,
    ).createTemp('concord-clash-');
    var retained = false;
    try {
      final file = await createConcordCandidate(
        yaml,
        directory,
        android != null || config.mixedPort <= 0 ? 17890 : config.mixedPort,
        androidSelection: android == null ? null : profile.selectedMap,
      );
      if (!current()) return;
      if (android != null) {
        final candidate = await file.rename(
          join(directory.path, 'concord.json'),
        );
        final latest = await android.getNativeStatus();
        if (!current() ||
            !latest.concordAvailable ||
            latest.state != 'STOPPED' ||
            !AndroidCoreActions(
              latest,
              refreshFailed: false,
            ).canPrepareNative) {
          return;
        }
        retained = true;
        final outcome = await android.startNativeCore(candidate.path);
        retained = outcome.started;
        if (!outcome.started) {
          throw StateError('Concord 启动失败，请在内核管理中检查订阅或切回 Mihomo');
        }
      } else {
        try {
          await nativeCoreHandoff.activate(
            NativeCoreSpec(
              kind: NativeCoreKind.concord,
              executable: executable!,
              configPath: file.path,
              profileId: profile.id,
              selection: profile.selectedMap,
            ),
          );
        } finally {
          retained = nativeCoreRuntime.activeSpec?.configPath == file.path;
        }
      }
    } finally {
      if (!retained && await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  }

  void _toggleMihomo() {
    final running = !ref.read(isStartProvider);
    if (running && ref.read(coreStatusProvider) == CoreStatus.disconnected) {
      ref.read(setupActionProvider.notifier).resumeOnRestart();
      unawaited(
        globalState.safeRun(ref.read(coreActionProvider.notifier).restartCore),
      );
      return;
    }
    unawaited(
      globalState.safeRun(
        () => ref
            .read(setupActionProvider.notifier)
            .setRunning(
              running,
              initialize: running && !ref.read(initProvider),
            ),
      ),
    );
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

  Future<void> updateTraffic() async {
    if (_isUpdatingTraffic || service?.nativeOwnsRuntime == true) {
      return;
    }
    _isUpdatingTraffic = true;
    try {
      final onlyStatisticsProxy = ref.read(
        appSettingProvider.select((state) => state.onlyStatisticsProxy),
      );
      final [traffic, totalTraffic] = await Future.wait([
        _readTraffic(() => _core.getTraffic(onlyStatisticsProxy)),
        _readTraffic(() => _core.getTotalTraffic(onlyStatisticsProxy)),
      ]);
      if (service?.nativeOwnsRuntime == true) return;
      if (traffic != null) {
        ref.read(trafficsProvider.notifier).addTraffic(traffic);
      }
      if (totalTraffic != null) {
        ref.read(totalTrafficProvider.notifier).value = totalTraffic;
      }
    } finally {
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
        ref.read(updateDownloadStateProvider.notifier).value = null;
        final status = await installer.installPackage(download.path);
        await clearUpdateDownloads();
        if (status != null && packageInstallFailed(status)) {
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
      await preferences.saveConfig(before);
      final transaction = await WindowsUpdateTransaction.prepare(
        installer: download.path,
        installerSha256: checksum,
        installDir: appPath.executableDirPath,
        dataDir: await appPath.homeDirPath,
        running: running,
        tun: before.patchClashConfig.tun.enable,
        systemProxy: before.networkProps.systemProxy,
        nativeCore: native == null
            ? null
            : {
                'kind': native.kind.name,
                'executable': native.executable,
                'configPath': native.absoluteConfigPath,
              },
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
