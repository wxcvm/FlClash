import 'package:fl_clash/common/boot_record.dart';
import 'package:fl_clash/core/android_native_status.dart';

/// Explains the actual Android VPN runtime without changing its configuration.
class AndroidCoreInsight {
  const AndroidCoreInsight({
    required this.engine,
    required this.status,
    required this.explanation,
    required this.suggestion,
  });

  final String engine;
  final String status;
  final String explanation;
  final String suggestion;

  static AndroidCoreInsight fromStatus(
    AndroidNativeStatus? native, {
    required bool hasProfile,
    bool refreshFailed = false,
    String languageCode = 'zh',
  }) {
    String t(String chinese, String english) =>
        languageCode == 'zh' ? chinese : english;
    if (refreshFailed) {
      return AndroidCoreInsight(
        engine: t('状态待确认', 'Status unknown'),
        status: t('读取失败', 'Read failed'),
        explanation: t(
          '无法获取最新内核状态，之前的显示可能已过期。',
          'Unable to read the latest core status. The previous status may be outdated.',
        ),
        suggestion: t(
          '请刷新状态；不会自行重启 VPN。',
          'Refresh to check. This will not restart your VPN.',
        ),
      );
    }
    if (native == null) {
      return AndroidCoreInsight(
        engine: t('正在读取', 'Reading status'),
        status: t('检查中', 'Checking'),
        explanation: t(
          '正在从 Android VPN 服务读取实际内核状态。',
          'Reading the current core from the Android VPN service.',
        ),
        suggestion: t(
          '等服务确认后再判断当前内核。',
          'Wait for the service to confirm the current core.',
        ),
      );
    }
    if (native.state == 'STARTING' || native.state == 'STOPPING') {
      final starting = native.state == 'STARTING';
      return AndroidCoreInsight(
        engine: starting ? t('正在启动', 'Starting') : t('正在停止', 'Stopping'),
        status: t('切换中', 'In progress'),
        explanation: starting
            ? t(
                'VPN 服务正在启动，当前内核尚不能确认。',
                'The VPN is starting. The active core is not confirmed yet.',
              )
            : t(
                'VPN 服务正在停止，之前的连接可能已结束。',
                'The VPN is stopping. The previous connection may have ended.',
              ),
        suggestion: t('请等连接状态稳定。', 'Wait for the connection to settle.'),
      );
    }
    if (native.state == 'STARTED' &&
        native.isConcord &&
        native.nativeOwner &&
        native.mihomoSuspended) {
      return AndroidCoreInsight(
        engine: 'Concord',
        status: t('已启动', 'Started'),
        explanation: t(
          '当前 VPN 使用已有 Concord 实验会话，未修改订阅。',
          'The VPN is using an existing Concord experimental session. The subscription is unchanged.',
        ),
        suggestion: t(
          '启动不代表节点可用。可停止会话或切回 Mihomo。',
          'Startup does not verify connectivity. Stop the session or switch back to Mihomo.',
        ),
      );
    }
    if (native.ownsRuntime && native.engine != 'sing-box') {
      return AndroidCoreInsight(
        engine: t('内核待确认', 'Core unconfirmed'),
        status: t('状态未稳定', 'Unsettled'),
        explanation: t(
          '实验会话仍占用 VPN，实际运行内核尚未确认。',
          'An experimental session still owns the VPN. The active core is unconfirmed.',
        ),
        suggestion: t('请刷新状态确认。', 'Refresh to confirm the status.'),
      );
    }
    if (native.state == 'STARTED' && native.engine == 'sing-box') {
      return AndroidCoreInsight(
        engine: 'sing-box',
        status: t('已启动', 'Started'),
        explanation: t(
          '当前 VPN 使用已有 sing-box 实验会话。',
          'The VPN is using an existing sing-box experimental session.',
        ),
        suggestion: t(
          '启动不代表节点可用。可停止会话或切回 Mihomo。',
          'Startup does not verify connectivity. Stop the session or switch back to Mihomo.',
        ),
      );
    }
    if (native.state == 'STARTED' && native.engine == 'mihomo') {
      return AndroidCoreInsight(
        engine: 'Mihomo',
        status: t('已启动', 'Started'),
        explanation: t(
          '当前 Android VPN 由 Mihomo 运行。',
          'The Android VPN is currently running Mihomo.',
        ),
        suggestion: hasProfile
            ? t('Mihomo 正在使用当前订阅。', 'Mihomo is using the current subscription.')
            : t('尚未选择订阅。', 'No subscription selected.'),
      );
    }
    if (native.state == 'STOPPED') {
      return AndroidCoreInsight(
        engine: t('未运行', 'Not running'),
        status: t('已停止', 'Stopped'),
        explanation: t(
          'FlClash 的 Android VPN 服务当前没有活动内核。',
          'FlClash does not have an active Android VPN core.',
        ),
        suggestion: hasProfile
            ? t(
                '可用 Mihomo 连接当前订阅。',
                'Connect using Mihomo and the current subscription.',
              )
            : t(
                '尚未选择订阅。选择后可用 Mihomo 连接。',
                'Select a subscription to connect with Mihomo.',
              ),
      );
    }
    return AndroidCoreInsight(
      engine: t('状态待确认', 'Status unknown'),
      status: t('尚未稳定', 'Unsettled'),
      explanation: t(
        '服务状态与内核所有权不一致。',
        'The service status does not match the reported core ownership.',
      ),
      suggestion: t('请先刷新状态。', 'Refresh the status first.'),
    );
  }
}

/// Display-only status of an experimental core in ordinary Android settings.
enum AndroidExperimentalStatus {
  running,
  unconfirmed,
  checking,
  unsupportedAndroid,
  notDetected,
  pendingSubscription,
}

/// The UI offers only actions supported by confirmed runtime ownership.
class AndroidCoreActions {
  const AndroidCoreActions(this.native, {required this.refreshFailed});

  final AndroidNativeStatus? native;
  final bool refreshFailed;

  bool get settled =>
      !refreshFailed &&
      native != null &&
      (native!.state == 'STARTED' || native!.state == 'STOPPED');

  bool get canPrepareNative => canControlMihomo && native!.available;

  bool get canPrepareConcord =>
      canControlMihomo &&
      native!.concordInstalled &&
      native!.concordAdmission == 'ready';

  bool get canControlMihomo =>
      settled &&
      !native!.ownsRuntime &&
      ((native!.state == 'STARTED' && native!.engine == 'mihomo') ||
          (native!.state == 'STOPPED' && native!.engine == 'idle'));

  bool get concordRunning =>
      settled &&
      native!.state == 'STARTED' &&
      native!.isConcord &&
      native!.nativeOwner &&
      native!.mihomoSuspended;

  bool get nativeRunning =>
      concordRunning ||
      (settled && native!.state == 'STARTED' && native!.engine == 'sing-box');

  AndroidExperimentalStatus experimentalStatus({required bool concord}) {
    if (concord
        ? concordRunning
        : nativeRunning && native?.isConcord == false) {
      return AndroidExperimentalStatus.running;
    }
    if (refreshFailed) return AndroidExperimentalStatus.unconfirmed;
    if (!settled) return AndroidExperimentalStatus.checking;
    if (native!.sdk > 0 && native!.sdk < 29) {
      return AndroidExperimentalStatus.unsupportedAndroid;
    }
    final installed = concord ? native!.concordInstalled : native!.available;
    return installed
        ? AndroidExperimentalStatus.pendingSubscription
        : AndroidExperimentalStatus.notDetected;
  }

  bool get canStopNative =>
      !refreshFailed &&
      native?.ownsRuntime == true &&
      (settled || native!.state == 'STOPPING');
}

String androidExitLabel(AppExitReason reason) => switch (reason) {
  AppExitReason.crash => '应用崩溃',
  AppExitReason.crashNative => '原生进程崩溃',
  AppExitReason.anr => '应用无响应',
  AppExitReason.lowMemory => '系统内存不足',
  AppExitReason.initializationFailure => '初始化失败',
  AppExitReason.packageUpdated => '应用更新',
  AppExitReason.userRequested || AppExitReason.userStopped => '用户停止',
  AppExitReason.exitSelf => '应用自行退出',
  _ => '系统记录：${reason.name}',
};
