import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/boot_record.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/logs.dart';
import 'package:fl_clash/core/android_concord_profile.dart';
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
      _progress = '正在处理…';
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
    ).createTemp('singbox-clash-');
    var submitted = false;
    try {
      final File candidate;
      if (source != null) {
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
      if (outcome.started) return 'sing-box 已启动';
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

  Future<String> _concord() async {
    final original = ref.read(currentProfileProvider);
    final initial = await _service.getNativeStatus();
    if (!mounted ||
        !AndroidCoreActions(initial, refreshFailed: false).canPrepareConcord) {
      return '当前配置或运行状态不支持 Concord，请刷新后重试';
    }
    final source = await picker.pickerFile();
    if (source == null || !mounted) return '已取消';
    if (!const {'yaml', 'yml'}.contains(source.extension?.toLowerCase()) ||
        (source.lengthSync() ?? 0) > maxConcordProfileBytes) {
      return '请选择不超过 16 MiB 的 Concord YAML 文件';
    }
    final confirmed = await dialogs.showMessage(
      context: context,
      title: '本次使用 Concord 实验版？',
      confirmText: '确认切换',
      message: const TextSpan(
        text:
            '仅使用可信的独立 YAML。它将接管整机 VPN，使用文件内的路由、DNS 和节点，不沿用当前订阅或策略组。切换可能中断连接，不会更改默认内核。',
      ),
    );
    if (confirmed != true || !mounted) return '已取消';
    setState(() => _progress = '正在校验独立配置并切换 VPN…');
    try {
      return await withConcordProfile(
        cache: await appPath.cacheDir.future,
        bytes: source.readAsByteStream(),
        onCleanupFailure: () =>
            commonPrint.log('Concord staging cleanup failed'),
        submit: (path) async {
          if (!mounted) return '已取消';
          final latest = await _service.getNativeStatus();
          if (!mounted ||
              latest.startedAt != initial.startedAt ||
              latest.engine != initial.engine ||
              ref.read(currentProfileProvider) != original ||
              !AndroidCoreActions(
                latest,
                refreshFailed: _service.nativeStatusUnavailable.value,
              ).canPrepareConcord) {
            return '配置或连接已变化，请重新选择';
          }
          final outcome = await _service.startConcordCore(path);
          final active = AndroidCoreActions(
            _service.nativeStatus.value,
            refreshFailed: _service.nativeStatusUnavailable.value,
          );
          if (outcome.started) {
            return active.concordRunning
                ? 'Concord 已启动，网络连通性待验证'
                : '已发出启动请求，请刷新确认当前内核';
          }
          return outcome.restoredMihomo
              ? 'Concord 启动失败，已恢复 Mihomo'
              : '未切换到 Concord，请检查配置、VPN 权限和当前连接状态';
        },
      );
    } on FormatException {
      return '请选择非空且不超过 16 MiB 的 Concord YAML 文件';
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

  Future<String> _switchToMihomo() async {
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
    final latest = await _service.getNativeStatus();
    if (!mounted) return '已取消停止';
    if (!AndroidCoreActions(latest, refreshFailed: false).canStopNative) {
      return '内核状态已变化，请重新选择操作';
    }
    return await _service.stopNativeCore() ? 'VPN 已停止' : '停止未完成，请重试';
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(currentProfileProvider);
    return BaseScaffold(
      title: widget.readOnly ? '内核状态' : '内核管理',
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
          final concord = status?.isConcord == true;
          final owned = status?.ownsRuntime == true;
          final exit = _lastExit;
          final available = status?.available == true;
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
                      Row(
                        children: [
                          GlyphIcon(
                            AppGlyphs.cpu,
                            color: active
                                ? colors.onPrimaryContainer
                                : colors.onSurface,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              insight.engine,
                              style: AppTextStyle.title2
                                  .of(context, emphasized: true)
                                  .copyWith(
                                    color: active
                                        ? colors.onPrimaryContainer
                                        : colors.onSurface,
                                  ),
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
                            ? '启动于 ${_stamp(status!.startedAt)}'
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
                title: '连接配置',
                items: [
                  if (!widget.readOnly && !owned)
                    ListItem.open(
                      leading: const GlyphIcon(AppGlyphs.proxies),
                      title: const Text('当前订阅'),
                      subtitle: Text(profile?.realLabel ?? '导入或选择订阅'),
                      widget: const ProfilesView(),
                    )
                  else
                    ListItem(
                      title: const Text('当前订阅'),
                      subtitle: Text(profile?.realLabel ?? '未选择'),
                    ),
                  ListItem(
                    leading: const GlyphIcon(AppGlyphs.refresh),
                    title: Text(
                      _refreshing
                          ? '正在刷新…'
                          : failed
                          ? '重试读取状态'
                          : '刷新运行状态',
                    ),
                    onTap: _busy || _refreshing
                        ? null
                        : () => unawaited(_refresh()),
                  ),
                ],
              ),
              if (!widget.readOnly) ...[
                generateSection(
                  title: 'Mihomo',
                  items: [
                    if (native)
                      ListItem(
                        leading: const GlyphIcon(AppGlyphs.cpu),
                        title: const Text('切回 Mihomo'),
                        subtitle: const Text('使用原订阅与节点设置'),
                        onTap: enabled ? () => _perform(_switchToMihomo) : null,
                      )
                    else if (actions.canControlMihomo)
                      ListItem(
                        leading: GlyphIcon(
                          AppGlyphs.playPause(running ? 1 : 0),
                        ),
                        title: Text(running ? '停止 Mihomo' : '启动 Mihomo'),
                        subtitle: Text(
                          running
                              ? '停止当前 VPN 连接'
                              : profile == null
                              ? '请先选择订阅'
                              : '使用当前 Clash 配置',
                        ),
                        onTap: enabled && (running || profile != null)
                            ? () => _perform(() => _mihomo(!running))
                            : null,
                      )
                    else
                      const ListItem(title: Text('等待服务状态稳定')),
                  ],
                ),
                if (concord || status?.concordInstalled == true)
                  generateSection(
                    title: 'Concord · 实验版',
                    items: [
                      if (concord)
                        ListItem(
                          title: const Text('停止 Concord'),
                          subtitle: const Text('结束本次会话并返回普通首页'),
                          onTap: enabled && actions.canStopNative
                              ? () => _perform(_stop)
                              : null,
                        )
                      else
                        ListItem(
                          leading: const GlyphIcon(AppGlyphs.code),
                          title: const Text('从独立 YAML 启动 Concord'),
                          subtitle: Text(
                            failed || !actions.settled
                                ? '等待服务确认状态'
                                : owned
                                ? '请先停止其他原生内核'
                                : switch (status?.concordAdmission) {
                                    'ready' => '手动接管整机 VPN · 不更改默认内核',
                                    'notReady' => '等待订阅和 VPN 设置同步后刷新',
                                    'vpnDisabled' =>
                                      '需要启用 Android VPN，安全模式下不可用',
                                    'incompatible' =>
                                      '仅支持整机路由，不支持绕过、系统代理、分应用、DNS 劫持或 MITM。不会自动修改设置。',
                                    _ => '当前环境不支持 Concord',
                                  },
                          ),
                          onTap: enabled && actions.canPrepareConcord
                              ? () => _perform(_concord)
                              : null,
                        ),
                    ],
                  ),
                if (!concord)
                  generateSection(
                    title: 'sing-box',
                    items: [
                      if (native)
                        ListItem.open(
                          leading: const GlyphIcon(AppGlyphs.bolt),
                          title: const Text('节点、流量与日志'),
                          subtitle: const Text('查看运行数据与策略组'),
                          widget: const AndroidNativeDashboard(),
                        ),
                      if (actions.canStopNative)
                        ListItem(
                          title: Text(native ? '停止 sing-box' : '释放 VPN 并清理会话'),
                          onTap: enabled ? () => _perform(_stop) : null,
                        )
                      else if (failed || !actions.settled)
                        const ListItem(title: Text('等待服务确认状态'))
                      else if (!available)
                        ListItem(
                          title: Text(
                            sdk > 0 && sdk < 29
                                ? '需要 Android 10 或更高版本'
                                : '未检测到原生组件',
                          ),
                          subtitle: Text(
                            sdk > 0 && sdk < 29
                                ? '当前系统可继续使用 Mihomo'
                                : '请安装包含双内核的 Android 安装包，再刷新状态。',
                          ),
                        )
                      else ...[
                        ListItem(
                          leading: const GlyphIcon(AppGlyphs.checkCircle),
                          title: const Text('检查订阅兼容性'),
                          subtitle: const Text('只做配置预检，不切换 VPN'),
                          onTap: ready && profile != null
                              ? () => _perform(() => _prepare(checkOnly: true))
                              : null,
                        ),
                        ListItem(
                          leading: const GlyphIcon(AppGlyphs.bolt),
                          title: const Text('使用当前订阅切换'),
                          subtitle: Text(
                            profile == null
                                ? '请先选择订阅'
                                : '先校验配置，启动失败时尝试恢复 Mihomo',
                          ),
                          onTap: ready && profile != null
                              ? () => _perform(() => _prepare())
                              : null,
                        ),
                        ListItem(
                          leading: const GlyphIcon(AppGlyphs.listAdd),
                          title: const Text('仅导入兼容节点'),
                          subtitle: const Text('全局代理 · 系统 DNS · 确认后切换'),
                          onTap: ready && profile != null
                              ? () => _perform(() => _prepare(nodesOnly: true))
                              : null,
                        ),
                        ListItem(
                          leading: const GlyphIcon(AppGlyphs.code),
                          title: const Text('从 JSON 文件启动'),
                          subtitle: const Text('选择包含 TUN 入站的 sing-box 原生配置'),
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
                        if (status != null && !failed) ...[
                          status.concordInstalled
                              ? 'Concord 实验版已安装'
                              : 'Concord 不可用',
                          available ? 'sing-box 已安装' : 'sing-box 不可用',
                        ],
                      ].join(' · '),
                    ),
                  ),
                  if (exit != null)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.clock),
                      title: Text('上次应用退出 · ${androidExitLabel(exit.reason)}'),
                      subtitle: Text(_stamp(exit.timestamp)),
                    ),
                  if (!owned && !widget.readOnly)
                    ListItem.open(
                      leading: const GlyphIcon(AppGlyphs.code),
                      title: const Text('查看日志'),
                      widget: const LogsView(),
                    ),
                ],
                last: true,
                footer: '切换 VPN 会短暂中断连接。原订阅文件不会被覆盖。',
              ),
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
