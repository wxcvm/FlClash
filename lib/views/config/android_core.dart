import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/boot_record.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/logs.dart';
import 'package:fl_clash/core/android_core_insight.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/views/config/android_native_dashboard.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/state.dart';

String androidCoreManagementTitle(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh'
    ? '内核管理'
    : 'Core management';

class AndroidCoreView extends ConsumerStatefulWidget {
  const AndroidCoreView({super.key, this.readOnly = true});

  final bool readOnly;

  @override
  ConsumerState<AndroidCoreView> createState() => _AndroidCoreViewState();
}

class _AndroidCoreViewState extends ConsumerState<AndroidCoreView>
    with WidgetsBindingObserver {
  final Service _service = Service();
  AppExitInfo? _lastExit;
  String _result = '';
  bool _busy = false;
  bool _refreshFailed = false;
  bool _refreshing = false;
  String _progress = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
    unawaited(_readExit());
  }

  Future<void> _readExit() async {
    try {
      final info = await system.lastExitInfo();
      if (mounted && info != null) setState(() => _lastExit = info);
    } catch (_) {
      // Exit history is not available on all Android builds.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (_refreshing || !mounted) return;
    setState(() => _refreshing = true);
    try {
      await _service.getNativeStatus();
      if (mounted) setState(() => _refreshFailed = false);
    } catch (_) {
      if (mounted) setState(() => _refreshFailed = true);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _perform(Future<String> Function() operation) async {
    if (_busy || _refreshing) return;
    setState(() {
      _busy = true;
      _progress = _text('正在处理…', 'Working…');
      _result = '';
    });
    try {
      final result = await operation();
      if (mounted) setState(() => _result = result);
    } catch (_) {
      if (mounted) {
        setState(
          () => _result = _text(
            '操作失败，请刷新运行状态。',
            'Operation failed. Refresh the status and try again.',
          ),
        );
      }
    } finally {
      await _refresh();
      if (mounted) setState(() => _busy = false);
    }
  }

  String _text(String chinese, String english) =>
      Localizations.localeOf(context).languageCode == 'zh' ? chinese : english;

  bool get _statusUnavailable =>
      _refreshFailed || _service.nativeStatusUnavailable.value;

  Future<String> _mihomo(bool start) async {
    final latest = await _service.getNativeStatus();
    if (!mounted) return '';
    if (!AndroidCoreActions(
          latest,
          refreshFailed: _statusUnavailable,
        ).canControlMihomo ||
        (latest.state == 'STARTED') == start) {
      return _text('状态已变化，请刷新', 'Status changed. Refresh and try again.');
    }
    final ok = await ref.read(setupActionProvider.notifier).setRunning(start);
    if (!mounted) return '';
    if (!ok)
      return _text(
        '操作未完成，请检查 VPN 权限和订阅',
        'Check your VPN permission and active subscription.',
      );
    return start
        ? _text('已请求启动 Mihomo', 'Mihomo start requested')
        : _text('已请求停止 Mihomo', 'Mihomo stop requested');
  }

  Future<String> _switchToMihomo() async {
    final latest = await _service.getNativeStatus();
    if (!mounted) return '';
    if (!AndroidCoreActions(
      latest,
      refreshFailed: _statusUnavailable,
    ).nativeRunning) {
      return _text(
        '内核状态已变化，请刷新',
        'Core status changed. Refresh and try again.',
      );
    }
    final ok = await _service.startMihomoCore();
    if (!mounted) return '';
    return ok
        ? _text('已切回 Mihomo', 'Switched to Mihomo')
        : _text(
            '切换未完成，请检查当前 VPN 状态与配置',
            'Check the VPN status and active subscription.',
          );
  }

  Future<String> _stop() async {
    final latest = await _service.getNativeStatus();
    if (!mounted) return '';
    if (!AndroidCoreActions(
      latest,
      refreshFailed: _statusUnavailable,
    ).canStopNative) {
      return _text(
        '内核状态已变化，请刷新',
        'Core status changed. Refresh and try again.',
      );
    }
    final ok = await _service.stopNativeCore();
    if (!mounted) return '';
    return ok
        ? _text('VPN 已停止', 'VPN stopped')
        : _text('停止未完成，请重试', 'Unable to stop the VPN. Try again.');
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(currentProfileProvider);
    final language = Localizations.localeOf(context).languageCode;
    return BaseScaffold(
      title: widget.readOnly
          ? context.appLocalizations.coreStatus
          : androidCoreManagementTitle(context),
      body: ListenableBuilder(
        listenable: Listenable.merge([
          _service.nativeStatus,
          _service.nativeStatusUnavailable,
        ]),
        builder: (context, _) {
          final status = _service.nativeStatus.value;
          final failed = _statusUnavailable;
          final actions = AndroidCoreActions(status, refreshFailed: failed);
          final insight = AndroidCoreInsight.fromStatus(
            status,
            hasProfile: profile != null,
            refreshFailed: failed,
            languageCode: language,
          );
          final enabled = !_busy && !_refreshing && !widget.readOnly;
          final running =
              actions.canControlMihomo && status?.state == 'STARTED';
          final native = actions.nativeRunning;
          final concord = status?.isConcord == true;
          final owned = status?.ownsRuntime == true;
          final exit = _lastExit;
          final sdk = status?.sdk ?? 0;
          final colors = context.colorScheme;
          final active = native || running;
          return ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
              top: context.sectionsTopPadding,
              bottom: 24 + context.bottomInset,
            ),
            children: [
              DecoratedBox(
                decoration: ShapeDecoration(
                  color: active
                      ? colors.primaryContainer
                      : colors.surfaceBright,
                  shape: AppShape.all(AppCorner.xl),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 10,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          GlyphIcon(
                            AppGlyphs.cpu,
                            color: active
                                ? colors.onPrimaryContainer
                                : colors.onSurface,
                          ),
                          Text(
                            insight.engine,
                            style: AppTextStyle.title2
                                .of(context, emphasized: true)
                                .copyWith(
                                  color: active
                                      ? colors.onPrimaryContainer
                                      : colors.onSurface,
                                ),
                          ),
                          Text(
                            insight.status,
                            style: AppTextStyle.subheadline
                                .of(context, emphasized: true)
                                .copyWith(
                                  color: active
                                      ? colors.onPrimaryContainer
                                      : colors.onSurface,
                                ),
                          ),
                        ],
                      ),
                      Text(
                        active && (status?.startedAt ?? 0) > 0
                            ? _text(
                                '启动于 ${_stamp(status!.startedAt)}',
                                'Started ${_stamp(status.startedAt)}',
                              )
                            : insight.explanation,
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(
                              color: active
                                  ? colors.onPrimaryContainer
                                  : colors.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_busy || _result.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: SelectableText(_busy ? _progress : _result),
                ),
              generateSection(
                title: _text('连接配置', 'Connection profile'),
                items: [
                  if (!widget.readOnly && !owned)
                    ListItem.open(
                      leading: const GlyphIcon(AppGlyphs.proxies),
                      title: Text(_text('当前订阅', 'Current subscription')),
                      subtitle: Text(
                        profile?.realLabel ??
                            _text('选择订阅', 'Choose a subscription'),
                      ),
                      widget: const ProfilesView(),
                    )
                  else
                    ListItem(
                      title: Text(_text('当前订阅', 'Current subscription')),
                      subtitle: Text(
                        profile?.realLabel ?? _text('未选择', 'None selected'),
                      ),
                    ),
                ],
              ),
              if (!widget.readOnly)
                generateSection(
                  title: _text('VPN 连接', 'VPN connection'),
                  items: [
                    if (native)
                      ListItem(
                        key: const ValueKey('android-core-switch-mihomo'),
                        leading: const GlyphIcon(AppGlyphs.cpu),
                        title: Text(
                          _text('切回 Mihomo', 'Switch back to Mihomo'),
                        ),
                        subtitle: Text(
                          _text(
                            '使用原订阅与节点设置',
                            'Use your original subscription and node settings',
                          ),
                        ),
                        onTap: enabled ? () => _perform(_switchToMihomo) : null,
                      )
                    else if (actions.canControlMihomo)
                      ListItem(
                        key: const ValueKey('android-core-mihomo-action'),
                        leading: GlyphIcon(
                          AppGlyphs.playPause(running ? 1 : 0),
                        ),
                        title: Text(
                          running
                              ? _text('停止 Mihomo', 'Stop Mihomo')
                              : _text('启动 Mihomo', 'Start Mihomo'),
                        ),
                        subtitle: Text(
                          running
                              ? _text('正在运行', 'Running')
                              : profile == null
                              ? _text('请先选择订阅', 'Choose a subscription first')
                              : _text(
                                  '使用当前订阅连接',
                                  'Connect with your current subscription',
                                ),
                        ),
                        onTap: enabled && (running || profile != null)
                            ? () => _perform(() => _mihomo(!running))
                            : null,
                      )
                    else
                      ListItem(
                        leading: const GlyphIcon(AppGlyphs.cpu),
                        title: const Text('Mihomo'),
                        subtitle: Text(
                          _text('等待服务状态确认', 'Waiting for service status'),
                        ),
                      ),
                    if (actions.canStopNative)
                      ListItem(
                        key: const ValueKey('android-core-native-stop'),
                        leading: GlyphIcon(AppGlyphs.playPause(1)),
                        title: Text(
                          !native
                              ? _text(
                                  '停止原生会话，释放 VPN',
                                  'Stop the native session and release VPN',
                                )
                              : concord
                              ? _text('停止 Concord', 'Stop Concord')
                              : _text('停止 sing-box', 'Stop sing-box'),
                        ),
                        onTap: enabled ? () => _perform(_stop) : null,
                      ),
                    if (native && !concord)
                      ListItem.open(
                        leading: const GlyphIcon(AppGlyphs.bolt),
                        title: Text(
                          _text('节点、流量与日志', 'Nodes, traffic and logs'),
                        ),
                        widget: const AndroidNativeDashboard(),
                      ),
                  ],
                ),
              if (!widget.readOnly)
                generateSection(
                  title: _text('实验内核', 'Experimental cores'),
                  items: [
                    ListItem(
                      key: const ValueKey('android-core-concord-info'),
                      leading: const GlyphIcon(AppGlyphs.info),
                      title: Text(
                        _text('Concord · 实验版', 'Concord · Experimental'),
                      ),
                      subtitle: Text(
                        _experimentalStatus(
                          actions.experimentalStatus(concord: true),
                        ),
                      ),
                    ),
                    ListItem(
                      key: const ValueKey('android-core-singbox-info'),
                      leading: const GlyphIcon(AppGlyphs.info),
                      title: Text(
                        _text('sing-box · 实验版', 'sing-box · Experimental'),
                      ),
                      subtitle: Text(
                        _experimentalStatus(
                          actions.experimentalStatus(concord: false),
                        ),
                      ),
                    ),
                  ],
                ),
              generateSection(
                title: context.appLocalizations.logsAndDiagnostics,
                items: [
                  ListItem(
                    leading: const GlyphIcon(AppGlyphs.refresh),
                    title: Text(
                      _refreshing
                          ? _text('正在刷新…', 'Refreshing…')
                          : failed
                          ? _text('重试读取状态', 'Retry reading status')
                          : _text('刷新运行状态', 'Refresh status'),
                    ),
                    onTap: _busy || _refreshing
                        ? null
                        : () => unawaited(_refresh()),
                  ),
                  ListItem(
                    leading: const GlyphIcon(AppGlyphs.info),
                    title: Text(_text('内核环境', 'Core environment')),
                    subtitle: Text(
                      [
                        if (sdk > 0) 'Android API $sdk',
                        _text('Mihomo 内置', 'Mihomo built in'),
                      ].join(' · '),
                    ),
                  ),
                  if (exit != null)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.clock),
                      title: Text(
                        _text(
                          '上次应用退出 · ${androidExitLabel(exit.reason)}',
                          'Last app exit · ${exit.reason.name}',
                        ),
                      ),
                      subtitle: Text(_stamp(exit.timestamp)),
                    ),
                  if (!owned && !widget.readOnly)
                    ListItem.open(
                      leading: const GlyphIcon(AppGlyphs.code),
                      title: Text(context.appLocalizations.logs),
                      widget: const LogsView(),
                    ),
                ],
                last: true,
                footer: native
                    ? _text(
                        '切回 Mihomo 可能短暂中断连接。不会更改原订阅。',
                        'Switching back to Mihomo may briefly interrupt your connection. It does not change the subscription.',
                      )
                    : null,
              ),
            ],
          );
        },
      ),
    );
  }

  String _experimentalStatus(AndroidExperimentalStatus status) =>
      switch (status) {
        AndroidExperimentalStatus.running => _text(
          '正在运行 · 已有实验会话',
          'Running · Existing experimental session',
        ),
        AndroidExperimentalStatus.unconfirmed => _text(
          '状态待确认 · 请刷新',
          'Status unknown · Refresh to check',
        ),
        AndroidExperimentalStatus.checking => _text(
          '正在确认可用性',
          'Checking availability',
        ),
        AndroidExperimentalStatus.unsupportedAndroid => _text(
          '需要 Android 10 或更高版本',
          'Requires Android 10 or later',
        ),
        AndroidExperimentalStatus.notDetected => _text(
          '暂不可用 · 未检测到实验组件',
          'Unavailable · Experimental component not detected',
        ),
        AndroidExperimentalStatus.pendingSubscription => _text(
          '已安装 · 尚不支持当前订阅',
          'Installed · Not yet available for the current subscription',
        ),
      };

  String _stamp(int ms) => DateTime.fromMillisecondsSinceEpoch(
    ms,
  ).toLocal().toString().split('.').first;
}
