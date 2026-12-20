import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/boot_guard.dart';
import 'package:fl_clash/common/boot_record.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/launch.dart';
import 'package:fl_clash/common/migration.dart';
import 'package:fl_clash/common/tray.dart';
import 'package:fl_clash/common/window.dart';
import 'package:fl_clash/common/windows_update.dart';
import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/core/desktop/native_proxy.dart';
import 'package:fl_clash/providers/native_core.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

typedef StartupConfig = ({
  Config config,
  BootDecision boot,
  Object? resetMixedPort,
});

@visibleForTesting
Future<StartupConfig> resolveStartupConfig({
  required Map<String, Object?>? storedConfig,
  required Future<Config> Function() migrate,
  required Future<BootDecision> Function({required int? profileId}) evaluate,
  required Future<bool> Function(Config) save,
}) async {
  final resetMixedPort = unusableMixedPort(storedConfig?['patchClashConfig']);
  var config = await migrate();
  if (resetMixedPort != null) {
    await save(config);
  }
  final boot = await evaluate(profileId: config.currentProfileId);
  if (boot.recovery == BootRecovery.clearProfile) {
    config = config.copyWith(currentProfileId: null);
    await save(config);
  }
  final patch = config.patchClashConfig.ensureControllerSecret();
  if (patch != config.patchClashConfig) {
    config = config.copyWith(patchClashConfig: patch);
    await save(config);
  }
  return (config: config, boot: boot, resetMixedPort: resetMixedPort);
}

class Bootstrap {
  static Bootstrap? _instance;

  Bootstrap._internal();

  factory Bootstrap() {
    _instance ??= Bootstrap._internal();
    return _instance!;
  }

  BootDecision _bootDecision = const BootDecision();
  WindowsUpdateResume? _updateResume;
  Object? _resetMixedPort;

  Future<ProviderContainer> init(
    int version, {
    WindowsUpdateResume? updateResume,
  }) async {
    _updateResume = updateResume;
    globalState.appEnv = const String.fromEnvironment(
      'APP_ENV',
      defaultValue: 'pre',
    );
    windowPort = window;
    trayPort = appTray;
    navigationPort = navigation;
    final dynamicColor = await _initDynamicColor();
    return _initData(version, dynamicColor);
  }

  Future<DynamicColorSeeds> _initDynamicColor() async {
    ({Color light, Color dark})? systemSeeds;
    Color? accentColor;
    try {
      systemSeeds = await DynamicColorPlugin.getSystemSeeds();
    } catch (error) {
      commonPrint.log(
        'Failed to get core palette: $error',
        logLevel: LogLevel.warning,
      );
    }
    try {
      accentColor = await DynamicColorPlugin.getAccentColor();
    } catch (error) {
      commonPrint.log(
        'Failed to get accent color: $error',
        logLevel: LogLevel.warning,
      );
    }
    return (
      lightSeed: systemSeeds?.light,
      darkSeed: systemSeeds?.dark,
      accentColor: accentColor ?? const Color(defaultPrimaryColor),
    );
  }

  /// Runs before migration and the database: a copy started from another
  /// install path gets past the platform's single-instance hand-off.
  Future<void> _claimDataDirectory() async {
    if (!system.isDesktop || await singleInstanceLock.acquire()) {
      return;
    }
    commonPrint.log('another instance owns the data directory, exiting');
    exit(0);
  }

  Future<ProviderContainer> _initData(
    int version,
    DynamicColorSeeds dynamicColor,
  ) async {
    await _claimDataDirectory();
    await preferences.initCorePreference(
      hasDatabase: await File(await appPath.databasePath).exists(),
    );
    globalState.packageInfo = await PackageInfo.fromPlatform();
    final (
      config: config,
      boot: boot,
      resetMixedPort: resetMixedPort,
    ) = await resolveStartupConfig(
      storedConfig: await preferences.getConfigMap(),
      migrate: migration.run,
      evaluate: bootGuard.evaluate,
      save: preferences.saveConfig,
    );
    _bootDecision = boot;
    _resetMixedPort = resetMixedPort;
    final appState = AppState(
      brightness: WidgetsBinding.instance.platformDispatcher.platformBrightness,
      version: version,
      viewSize: Size.zero,
      requests: ConnectionLog(maxRequestsLength),
      logs: FixedList(maxLogsLength),
      traffics: FixedList(trafficSampleLength),
      totalTraffic: const Traffic(),
      systemUiOverlayStyle: const SystemUiOverlayStyle(),
    );
    final appStateOverrides = buildAppStateOverrides(appState);
    final configOverrides = buildConfigOverrides(config);
    final container = ProviderContainer(
      overrides: [...appStateOverrides, ...configOverrides],
    );
    globalState.container = container;
    container
        .read(dynamicColorProvider.notifier)
        .seed(
          lightSeed: dynamicColor.lightSeed,
          darkSeed: dynamicColor.darkSeed,
          accentColor: dynamicColor.accentColor,
        );
    final profiles = await database.profilesDao.query().get();
    container.read(profilesProvider.notifier).reorder(profiles);
    loadAppLocalizations(
      getLocaleForString(config.appSettingProps.locale) ??
          WidgetsBinding.instance.platformDispatcher.locale,
    );
    await window?.init(version, config.windowProps);
    if (system.isAndroid) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    return container;
  }

  Future<void> attach() async {
    if (globalState.isAttach == true) {
      return;
    }
    await _initApp();
    globalState.isAttach = true;
  }

  ProviderContainer get _container => globalState.container;

  Future<void> _initApp() async {
    unawaited(_container.read(systemActionProvider.notifier).updateTray());
    if (_updateResume == null) {
      unawaited(
        _container.read(profilesActionProvider.notifier).autoUpdateProfiles(),
      );
      unawaited(
        _container.read(commonActionProvider.notifier).settleUpdateDownloads(),
      );
      unawaited(
        _container.read(commonActionProvider.notifier).autoCheckUpdate(),
      );
    }
    unawaited(
      autoLaunch?.updateStatus(_container.read(appSettingProvider).autoLaunch),
    );
    if (!_container.read(appSettingProvider).silentLaunch) {
      unawaited(window?.show());
    } else {
      unawaited(window?.hide());
    }
    await _handleFailedPreference();
    await _showCrashRecoveryTip();
    await _updateResume?.waitForService();
    if (_resetMixedPort case final value?) {
      dialogs.showMixedPortReset(
        value,
        _container.read(patchClashConfigProvider).mixedPort,
      );
    }
    await _container.read(coreActionProvider.notifier).startCore();
    if (_updateResume case final resume?) {
      unawaited(_restoreUpdateRun(resume));
    } else if (!_bootDecision.isDegraded) {
      await _container.read(setupActionProvider.notifier).initStatus();
    }
    _container.read(initProvider.notifier).value = true;
    if (_updateResume == null) {
      unawaited(_container.read(resourcesActionProvider.notifier).autoUpdate());
      unawaited(
        _container.read(mitmModulesActionProvider.notifier).autoUpdate(),
      );
    }
    await bootGuard.markRunning();
    unawaited(_container.read(locationPermissionsProvider.notifier).refresh());
  }

  Future<void> _restoreUpdateRun(WindowsUpdateResume resume) async {
    final setup = _container.read(setupActionProvider.notifier);
    var expectedIntent = setup.runIntentRevision;
    var nativeStoppedByUser = false;
    var nativeActivated = false;
    final nativeExit = nativeCoreRuntime.exits.listen((event) {
      if (nativeActivated && event.expected) nativeStoppedByUser = true;
    });
    bool superseded() =>
        nativeStoppedByUser || setup.runIntentRevision != expectedIntent;
    try {
      setup.skipInitialStatus();
      final native = resume.manifest['nativeCore'];
      if (resume.running && native is Map<String, dynamic>) {
        await setup.applyProfile(force: true);
        if (superseded()) {
          await resume.report('cancelled');
          return;
        }
        final spec = NativeCoreSpec(
          kind: NativeCoreKind.values.byName(native['kind'] as String),
          executable: native['executable'] as String,
          configPath: native['configPath'] as String,
        );
        await nativeCoreHandoff.activate(spec);
        nativeActivated = true;
        final endpoint = await detectNativeHttpEndpoint(spec);
        final tun = await detectNativeTunConfiguration(spec);
        if (endpoint == null && tun == null)
          throw StateError('Native connection cannot be verified');
        final routeReady =
            tun == null ||
            await waitForWindowsNativeTun(
                  tun,
                  snapshot: () =>
                      _container.read(coreHandlerProvider).getNetworkSnapshot(),
                ) ==
                true;
        final verified =
            routeReady &&
            await verifyUpdateEndpoints(
              proxyPort: tun == null ? endpoint?.port : null,
            );
        if (superseded()) {
          await resume.report('cancelled');
          return;
        }
        if (!verified || !nativeCoreRuntime.isRunning)
          throw StateError('Native reconnect verification failed');
        await resume.report('connected');
        return;
      }
      final restoring = setup.setRunning(resume.running, initialize: true);
      expectedIntent = setup.runIntentRevision;
      final restored = await restoring;
      if (superseded()) {
        await resume.report('cancelled');
        return;
      }
      if (!restored) {
        throw StateError('Update run intent could not be restored');
      }
      if (!resume.running) {
        await resume.report('stopped');
        return;
      }
      final core = _container.read(coreHandlerProvider);
      final startedAt = DateTime.now().millisecondsSinceEpoch;
      await core.checkNetworkHealth();
      final deadline = DateTime.now().add(const Duration(seconds: 28));
      while (DateTime.now().isBefore(deadline)) {
        if (superseded() || !_container.read(isStartProvider)) {
          await resume.report('cancelled');
          return;
        }
        final health = await core.getNetworkHealth();
        if (hasFreshUpdateConnectivity(health, startedAt)) {
          final tun = resume.manifest['tun'] == true;
          var tunReady = !tun;
          if (tun) {
            final snapshot = await core.getNetworkSnapshot();
            final routeState = snapshot['tun-route-state'];
            tunReady =
                snapshot['state'] == 'observed' &&
                snapshot['core-epoch'] == health['core-epoch'] &&
                snapshot['route-version'] == health['route-version'] &&
                snapshot['tun-configured'] == true &&
                (routeState == 'samples-covered' ||
                    routeState == 'policy-managed') &&
                await verifyUpdateEndpoints();
          }
          final proxyState = _container.read(proxyStateProvider);
          final proxyReady =
              resume.manifest['systemProxy'] != true ||
              (proxyState.systemProxy &&
                  proxyState.isStart &&
                  await systemProxyQueue?.apply(proxyState) == true &&
                  await verifyUpdateEndpoints(proxyPort: proxyState.port));
          final latest = await core.getNetworkHealth();
          if (tunReady &&
              proxyReady &&
              latest['core-epoch'] == health['core-epoch'] &&
              latest['route-version'] == health['route-version'] &&
              hasFreshUpdateConnectivity(latest, startedAt)) {
            await resume.report(superseded() ? 'cancelled' : 'connected');
            return;
          }
        }
        if (health['state'] != 'checking' && health['state'] != 'idle') break;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      throw StateError('Update connectivity verification failed');
    } catch (error) {
      if (superseded()) {
        await resume.report('cancelled');
        return;
      }
      commonPrint.log(
        'Update reconnect validation failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      try {
        await resume.report('failed');
      } finally {
        await _container.read(systemActionProvider.notifier).handleExit();
      }
    } finally {
      await nativeExit.cancel();
    }
  }

  Future<void> _showCrashRecoveryTip() async {
    switch (_bootDecision.recovery) {
      case BootRecovery.none:
        return;
      case BootRecovery.skipAutoSetup:
        await dialogs.showAlert(
          title: currentAppLocalizations.launchInterrupted,
          dismissible: false,
          message: TextSpan(text: currentAppLocalizations.launchInterruptedTip),
        );
      case BootRecovery.clearProfile:
        await dialogs.showAlert(
          title: currentAppLocalizations.crashDetected,
          dismissible: false,
          message: TextSpan(
            text: currentAppLocalizations.crashDetectedTip(_failedProfileLabel),
          ),
        );
    }
  }

  String get _failedProfileLabel {
    final profileId = _bootDecision.failedProfileId;
    if (profileId == null) {
      return '';
    }
    final profile = _container.read(profilesProvider).getProfile(profileId);
    return profile?.label.takeFirstValid(['$profileId']) ?? '$profileId';
  }

  Future<void> _handleFailedPreference() async {
    if (await preferences.isInit) return;
    final res = await dialogs.showMessage(
      title: currentAppLocalizations.tip,
      message: TextSpan(text: currentAppLocalizations.cacheCorrupt),
    );
    if (res == true) {
      final file = File(await appPath.sharedPreferencesPath);
      await file.safeDelete();
    }
    // Saving here would rewrite the preferences file the user just chose to delete.
    await _container.read(systemActionProvider.notifier).handleExit(false);
  }
}

final bootstrap = Bootstrap();
