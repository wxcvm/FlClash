import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/concord_features.dart';
import 'core_picker.dart';
import 'app_appearance.dart';
import 'package:fl_clash/common/boot_record.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/logs.dart';
import 'package:fl_clash/core/android_core_insight.dart';
import 'package:fl_clash/core/clash_native_file.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/download_speed.dart';
import 'package:fl_clash/views/config/android_native_dashboard.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/state.dart';

class AndroidCoreView extends ConsumerStatefulWidget {
  const AndroidCoreView({
    super.key,
    this.readOnly = true,
    this.canonicalProfilesAvailable = false,
    this.showAppAppearanceSettings = false,
  });

  final bool readOnly;
  final bool canonicalProfilesAvailable;
  final bool showAppAppearanceSettings;

  @override
  ConsumerState<AndroidCoreView> createState() => _AndroidCoreViewState();
}

class _AndroidCoreViewState extends ConsumerState<AndroidCoreView>
    with WidgetsBindingObserver {
  final Service _service = Service();
  AppExitInfo? _lastExit;
  String _result = '';
  bool _more = false;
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
      _progress = context.appLocalizations.engineReading;
      _result = '';
    });
    try {
      final result = await operation();
      if (mounted) setState(() => _result = result);
    } catch (error) {
      if (mounted) {
        setState(
          () => _result = error is FormatException
              ? '配置不兼容：${error.message}。可改用原生 JSON 配置。'
              : '操作失败，请刷新状态并查看运行日志。',
        );
      }
    } finally {
      await _refresh();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _prepare({
    bool checkOnly = false,
    bool concord = false,
    bool fromFile = false,
    bool nodesOnly = false,
  }) async {
    final original = ref.read(currentProfileProvider);
    if (!fromFile && original == null) return '请先选择订阅';
    final ipv6 = ref.read(patchClashConfigProvider).ipv6;
    final recovery = ref.read(downloadSpeedAutoGroupProvider);
    final source = fromFile ? await picker.pickerFile() : null;
    if (!mounted || (fromFile && source == null)) return '已取消';
    final yaml = fromFile
        ? ''
        : await ref
              .read(setupActionProvider.notifier)
              .getProfileWithId(original!.id);
    if (!mounted || (!fromFile && yaml.isEmpty)) return '未读取到当前订阅，原连接保持不变';
    if (mounted) setState(() => _progress = '正在准备配置…');
    final directory = await Directory(
      await appPath.homeDirPath,
    ).createTemp(concord ? 'concord-clash-' : 'singbox-clash-');
    var submitted = false;
    try {
      final File candidate;
      if (concord) {
        final prepared = await createConcordCandidate(
          yaml,
          directory,
          17890,
          androidSelection: original!.selectedMap,
          profileId: original.id,
          tailscale: preferences.tailnetProfiles.value.contains(original.id),
          includeMitm: ref.read(patchClashConfigProvider).mitm.enable,
        );
        candidate = await prepared.rename('${directory.path}/concord.json');
      } else if (source != null) {
        final bytes = await source.readBytes();
        if (bytes.isEmpty || bytes.length > 16 * 1024 * 1024) {
          return '请选择非空且不超过 16 MiB 的 JSON 配置';
        }
        candidate = await File(
          '${directory.path}/config.json',
        ).writeAsBytes(bytes, flush: true);
      } else if (nodesOnly) {
        final plan = await prepareNativeNodes(yaml, ipv6: ipv6);
        if (!mounted) return '已取消';
        final confirmed = await dialogs.showMessage(
          context: context,
          title: '仅使用订阅节点',
          confirmText: '确认切换',
          message: TextSpan(
            text:
                '导入 ${plan.imported} 个节点，跳过 ${plan.skipped} 个不兼容或重复的节点。\n\n全部 VPN 流量使用「${plan.first}」，DNS 使用系统解析。不会沿用原分流规则、策略组或 DNS 设置。可在运行面板切换节点。',
          ),
        );
        if (confirmed != true || !mounted) return '已取消，原连接未改变';
        candidate = await File(
          '${directory.path}/config.json',
        ).writeAsString(plan.json, flush: true);
      } else {
        candidate = await createClashNativeCandidateFromYaml(
          yaml,
          directory,
          recoveryGroup: recovery,
          selected: original!.selectedMap,
          inbounds: nativeSubscriptionInbounds(tun: true, ipv6: ipv6),
        );
      }
      if (!mounted) return '已取消';
      if (checkOnly) {
        setState(() => _progress = '正在检查协议、路由和 DNS…');
        final version = await _service.validateNativeCore(candidate.path);
        if (!mounted || ref.read(currentProfileProvider) != original) {
          return '订阅已变化，请重新检查';
        }
        if (concord && version == 'Concord') return 'Concord 校验通过，当前连接未切换';
        return version.isEmpty ? '未收到校验结果' : 'sing-box $version 校验通过，当前连接未切换';
      }
      setState(() => _progress = '正在确认内核状态…');
      final latest = await _service.getNativeStatus();
      if (!mounted ||
          !AndroidCoreActions(latest, refreshFailed: false).canPrepareNative) {
        return '运行状态已变化，请重新选择';
      }
      if (ref.read(currentProfileProvider) != original) return '订阅已变化，请重新切换';
      setState(() => _progress = '正在预检配置，通过后切换 VPN…');
      submitted = true;
      final outcome = await _service.startNativeCore(candidate.path);
      if (outcome.started) return concord ? 'Concord 已启动' : 'sing-box 已启动';
      submitted = false;
      return outcome.restoredMihomo
          ? '启动失败，已恢复 Mihomo：${outcome.error}'
          : '切换未完成：${outcome.error}';
    } finally {
      if (!submitted) {
        try {
          await directory.delete(recursive: true);
        } on FileSystemException {
          commonPrint.log('Native candidate cleanup failed');
        }
      }
    }
  }

  Future<String> _mihomo(bool start) async {
    final latest = await _service.getNativeStatus();
    if (!mounted ||
        !AndroidCoreActions(latest, refreshFailed: false).canControlMihomo ||
        (latest.state == 'STARTED') == start) {
      return '状态已变化，请刷新';
    }
    final ok = await ref.read(setupActionProvider.notifier).setRunning(start);
    if (!ok) return '操作未完成，请检查 VPN 权限和订阅';
    return start ? '已请求启动 Mihomo' : '已请求停止 Mihomo';
  }

  Future<void> _flushUsage() async {
    try {
      await ref
          .read(concordUsageProvider)
          ?.collect()
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      commonPrint.log('Could not flush Concord usage on disconnect');
    }
  }

  Future<String> _switchToMihomo() async {
    await _flushUsage();
    final latest = await _service.getNativeStatus();
    if (!mounted) return '已取消切换';
    if (!AndroidCoreActions(latest, refreshFailed: false).nativeRunning) {
      return '内核状态已变化，请重新选择操作';
    }
    return await _service.startMihomoCore()
        ? '已切回 Mihomo'
        : '切换未完成，请检查当前 VPN 状态与配置';
  }

  Future<String> _stop() async {
    await _flushUsage();
    final latest = await _service.getNativeStatus();
    if (!mounted) return '已取消停止';
    if (!AndroidCoreActions(latest, refreshFailed: false).canStopNative) {
      return '内核状态已变化，请重新选择操作';
    }
    return await _service.stopNativeCore() ? 'VPN 已停止' : '停止未完成，请重试';
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final profile = ref.watch(currentProfileProvider);
    return BaseScaffold(
      title: widget.readOnly ? l.coreStatus : l.core,
      body: ListenableBuilder(
        listenable: Listenable.merge([
          _service.nativeStatus,
          _service.nativeStatusUnavailable,
        ]),
        builder: (context, _) {
          final status = _service.nativeStatus.value;
          final failed =
              _refreshFailed || _service.nativeStatusUnavailable.value;
          final actions = AndroidCoreActions(status, refreshFailed: failed);
          final insight = AndroidCoreInsight.fromStatus(
            status,
            hasProfile: profile != null,
            refreshFailed: failed,
          );
          final enabled = !_busy && !_refreshing && !widget.readOnly;
          final ready = enabled && actions.canPrepareNative;
          final running =
              actions.canControlMihomo && status?.state == 'STARTED';
          final native = actions.nativeRunning;
          final exit = _lastExit;
          final available = status?.available == true;
          final sdk = status?.sdk ?? 0;
          final colors = context.colorScheme;
          final active = native || running;
          final current = !active
              ? null
              : switch (status?.engine) {
                  'concord' => StartupCore.concord,
                  'sing-box' => StartupCore.singBox,
                  _ => StartupCore.mihomo,
                };
          return ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
              top: context.sectionsTopPadding,
              bottom: 24 + context.bottomInset,
            ),
            children: [
              generateSection(
                items: [
                  ListItem(
                    leading: const GlyphIcon(AppGlyphs.cpu),
                    title: Text(
                      insight.engine,
                      style: AppTextStyle.title2.of(context, emphasized: true),
                    ),
                    trailing: Text(
                      insight.status,
                      style: AppTextStyle.subheadline
                          .of(context)
                          .copyWith(
                            color: active
                                ? colors.success
                                : colors.onSurfaceVariant,
                          ),
                    ),
                    subtitle: Text(
                      active && (status?.startedAt ?? 0) > 0
                          ? _stamp(status!.startedAt)
                          : insight.explanation,
                    ),
                  ),
                  if (!widget.readOnly && !native)
                    if (widget.canonicalProfilesAvailable &&
                        actions.canControlMihomo)
                      ListItem(
                        leading: const GlyphIcon(AppGlyphs.proxies),
                        title: Text(l.profile),
                        subtitle: Text(profile?.realLabel ?? l.profiles),
                      )
                    else
                      ListItem.open(
                        leading: const GlyphIcon(AppGlyphs.proxies),
                        title: Text(l.profile),
                        subtitle: Text(profile?.realLabel ?? l.profiles),
                        builder: (_) => const ProfilesView(),
                      ),
                  if (failed || !actions.settled)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.refresh),
                      title: Text(_refreshing ? l.engineReading : l.retry),
                      onTap: _busy || _refreshing
                          ? null
                          : () => unawaited(_refresh()),
                    ),
                ],
              ),
              if (_busy || _result.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SelectableText(_busy ? _progress : _result),
                ),
              if (!widget.readOnly) ...[
                CorePicker(
                  android: status,
                  active: current,
                  enabled: enabled && actions.settled,
                  perform: _perform,
                  onMihomo: native ? _switchToMihomo : () => _mihomo(true),
                  onStop: status?.ownsRuntime == true
                      ? _stop
                      : () => _mihomo(false),
                  onCheck: (concord) =>
                      _prepare(checkOnly: true, concord: concord),
                ),
                if (native && status?.engine == 'sing-box')
                  generateSection(
                    items: [
                      ListItem.open(
                        title: const Text('节点、流量与日志'),
                        widget: const AndroidNativeDashboard(),
                      ),
                    ],
                  ),
                if (available && !native)
                  generateSection(
                    items: [
                      ListItem(
                        title: Text(l.engineOptions),
                        trailing: Text(_more ? '−' : '+'),
                        onTap: () => setState(() => _more = !_more),
                      ),
                      if (_more) ...[
                        ListItem(
                          leading: const GlyphIcon(AppGlyphs.listAdd),
                          title: const Text('仅导入兼容节点'),
                          subtitle: const Text('sing-box · 全局代理 · 系统 DNS'),
                          onTap: ready && profile != null
                              ? () => _perform(() => _prepare(nodesOnly: true))
                              : null,
                        ),
                        ListItem(
                          leading: const GlyphIcon(AppGlyphs.code),
                          title: const Text('从 JSON 文件启动'),
                          subtitle: const Text('sing-box · TUN'),
                          onTap: ready
                              ? () => _perform(() => _prepare(fromFile: true))
                              : null,
                        ),
                      ],
                    ],
                  ),
              ],
              generateSection(
                title: '运行诊断',
                items: [
                  ListItem(
                    leading: const GlyphIcon(AppGlyphs.info),
                    title: const Text('内核环境'),
                    subtitle: Text(
                      [
                        if (sdk > 0) 'Android API $sdk',
                        'Mihomo 内置',
                        if (status?.concordAvailable == true && !failed)
                          'Concord',
                        if (sdk > 0 && sdk < 29) '需要 Android 10 或更高版本',
                        if (status != null && !failed)
                          available ? 'sing-box 已安装' : 'sing-box 不可用',
                      ].join(' · '),
                    ),
                  ),
                  if (exit != null)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.clock),
                      title: Text('上次应用退出 · ${androidExitLabel(exit.reason)}'),
                      subtitle: Text(_stamp(exit.timestamp)),
                    ),
                  if (!native && !widget.readOnly)
                    ListItem.open(
                      leading: const GlyphIcon(AppGlyphs.code),
                      title: const Text('查看日志'),
                      widget: const LogsView(),
                    ),
                ],
                last: !widget.showAppAppearanceSettings,
                footer: '切换 VPN 会短暂中断连接。原订阅文件不会被覆盖。',
              ),
              if (widget.showAppAppearanceSettings)
                const AppAppearanceSettingsSection(),
            ],
          );
        },
      ),
    );
  }

  String _stamp(int ms) => DateTime.fromMillisecondsSinceEpoch(
    ms,
  ).toLocal().toString().split('.').first;
}
