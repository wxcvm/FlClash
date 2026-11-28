part of '../action.dart';

@Riverpod(keepAlive: true)
class CommonAction extends _$CommonAction {
  CoreController get _core => ref.read(coreHandlerProvider);
  bool _isUpdatingTraffic = false;
  CancelToken? _updateCancelToken;

  @override
  void build() {}

  void toggleRunning() {
    final running = !ref.read(isStartProvider);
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
      final suffix = selfUpdateSuffix;
      final canInstall = suffix != null && data['asset_available'] != false;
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
          unawaited(_downloadUpdate(tag, releaseAssetName(tag, suffix)));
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

  void _openReleasePage([String? tag]) {
    final path = tag == null
        ? 'https://github.com/$repository/releases'
        : 'https://github.com/$repository/releases/tag/$tag';
    unawaited(launchUrl(Uri.parse(path)));
  }

  /// Downloads the latest release for this build even when it is not newer.
  Future<void> testUpdateDownload() async {
    final suffix = selfUpdateSuffix;
    if (suffix == null || ref.read(updateDownloadStateProvider) != null) {
      return;
    }
    final channel = ref.read(appSettingProvider).updateChannel;
    final release = await globalState.loadingRun(
      () => request.latestRelease(channel),
      title: currentAppLocalizations.updateDownloadTest,
      tag: LoadingTag.checkUpdate,
    );
    if (release == null) return;
    final tag = release['tag_name'] as String;
    if (release['asset_available'] == false) {
      _openReleasePage(tag);
      return;
    }
    await _downloadUpdate(tag, releaseAssetName(tag, suffix));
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
      final path = await request.downloadVerifiedRelease(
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
      download.value = UpdateReady(tag, path, sha256: await fileSha256(path));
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
      commonPrint.log(
        'Update download failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      await _showUpdateFailure(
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
      try {
        if (await installer.openPackageInstaller(download.path)) {
          // The external activity owns the install flow and may read the
          // content URI later. Keep the verified APK and the retry entry.
          return;
        }
        ref.read(updateDownloadStateProvider.notifier).value = null;
        final status = await installer.installPackage(download.path);
        await clearUpdateDownloads();
        if (status != null && packageInstallFailed(status)) {
          await _showUpdateFailure(currentAppLocalizations.updateInstallFailed);
        }
      } on PlatformException catch (error) {
        commonPrint.log(
          'Update installer failed: ${compactError(error)}',
          logLevel: LogLevel.warning,
        );
        if (ref.mounted) {
          ref.read(updateDownloadStateProvider.notifier).value = download;
          await _showUpdateFailure(currentAppLocalizations.updateInstallFailed);
        }
      }
      return;
    }
    if (!system.isWindows || ref.read(safeModeProvider)) return;
    _installingUpdate = true;
    try {
      final checksum = download.sha256;
      if (checksum == null)
        throw StateError('Verified installer digest missing');
      final before = ref.read(configProvider);
      final running = ref.read(isStartProvider) || nativeCoreRuntime.isRunning;
      final native = nativeCoreRuntime.activeSpec;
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
        helper: appPath.helperPath,
        installDir: appPath.executableDirPath,
        dataDir: await appPath.homeDirPath,
        running: running,
        tun: before.patchClashConfig.tun.enable,
        systemProxy: before.networkProps.systemProxy,
        mixedPort: before.patchClashConfig.mixedPort,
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
      if (ref.read(configProvider) != before ||
          (ref.read(isStartProvider) || nativeCoreRuntime.isRunning) !=
              running ||
          nativeCoreRuntime.activeSpec != native)
        throw StateError('Runtime changed while staging update');
      final started = windows?.runas(
        transaction.watcher,
        '--watch-update ${transaction.id}',
      );
      if (started != true || !await transaction.waitUntilArmed()) {
        throw StateError('Offline update watchdog was not armed');
      }
      if (ref.read(configProvider) != before ||
          (ref.read(isStartProvider) || nativeCoreRuntime.isRunning) !=
              running ||
          nativeCoreRuntime.activeSpec != native)
        throw StateError('Runtime changed before update handoff');
      await ref.read(systemActionProvider.notifier).handleExit();
    } catch (error) {
      commonPrint.log(
        'Update staging failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      await _showUpdateFailure(currentAppLocalizations.updateInstallFailed);
    } finally {
      _installingUpdate = false;
    }
  }

  Future<void> _showUpdateFailure(String message) async {
    final res = await dialogs.showMessage(
      title: currentAppLocalizations.updateFailed,
      message: TextSpan(text: message),
      confirmText: currentAppLocalizations.goDownload,
    );
    if (res == true) {
      _openReleasePage();
    }
  }
}
