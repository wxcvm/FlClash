import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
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
    } catch (error) {
      if (mounted) {
        setState(() {
          _refreshFailed = true;
          if (!widget.readOnly) _result = error.toString();
        });
      }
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
      if (mounted) setState(() => _result = error.toString());
    } finally {
      await _refresh();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _useCurrentSubscription() async {
    final originalProfile = ref.read(currentProfileProvider);
    if (originalProfile == null) return '请先在订阅页导入链接';
    final ipv6 = ref.read(patchClashConfigProvider).ipv6;
    final yaml = await ref
        .read(setupActionProvider.notifier)
        .getProfileWithId(originalProfile.id);
    if (!mounted || yaml.isEmpty) return '未读取到当前订阅，原连接保持不变';
    final directory = await Directory(
      await appPath.homeDirPath,
    ).createTemp('singbox-clash-');
    final String configPath;
    try {
      final candidate = await createClashNativeCandidateFromYaml(
        yaml,
        directory,
        recoveryGroup: ref.read(downloadSpeedAutoGroupProvider),
        selected: originalProfile.selectedMap,
        inbounds: nativeSubscriptionInbounds(tun: true, ipv6: ipv6),
      );
      if (mounted) setState(() => _progress = '正在验证配置…');
      await _service.validateNativeCore(candidate.path);
      if (!mounted) {
        await directory.delete(recursive: true);
        return '未选择配置';
      }
      if (ref.read(currentProfileProvider) != originalProfile) {
        await directory.delete(recursive: true);
        return '订阅已变化，请重新切换';
      }
      configPath = candidate.path;
    } catch (_) {
      await directory.delete(recursive: true);
      rethrow;
    }
    return _start(configPath, originalProfile: originalProfile);
  }

  Future<String> _start(
    String configPath, {
    required Object originalProfile,
  }) async {
    if (!mounted) return '已取消切换';
    setState(() => _progress = '正在确认内核状态…');
    final latest = await _service.getNativeStatus();
    if (!mounted) return '已取消切换';
    if (!AndroidCoreActions(latest, refreshFailed: false).canPrepareNative) {
      return '内核状态已变化，请重新选择操作';
    }
    if (ref.read(currentProfileProvider) != originalProfile) {
      return '订阅已变化，请重新切换';
    }
    setState(() => _progress = '正在切换内核…');
    final outcome = await _service.startNativeCore(configPath);
    if (outcome.started) return 'sing-box VPN 已启动；请验证实际联网';
    return outcome.restoredMihomo
        ? '启动失败，已恢复 Mihomo：${outcome.error}'
        : '启动未成功：${outcome.error}';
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
    return BaseScaffold(
      title: widget.readOnly ? '内核状态' : '内核切换',
      body: ValueListenableBuilder<AndroidNativeStatus?>(
        valueListenable: _service.nativeStatus,
        builder: (context, status, _) {
          final available = status?.available == true;
          final actions = AndroidCoreActions(
            status,
            refreshFailed: _refreshFailed || _refreshing,
          );
          final native = actions.nativeRunning;
          final owned = status?.ownsRuntime == true;
          final busy =
              _busy ||
              _refreshing ||
              status?.state == 'STARTING' ||
              status?.state == 'STOPPING';
          final canConfigure = actions.canPrepareNative && !busy;
          final hasProfile = ref.watch(currentProfileProvider) != null;
          final insight = AndroidCoreInsight.fromStatus(
            status,
            hasProfile: hasProfile,
            refreshFailed: _refreshFailed,
          );
          return ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
              top: context.sectionsTopPadding,
              bottom: 16 + context.bottomInset,
            ),
            children: [
              generateSection(
                title: '当前内核',
                items: [
                  ListItem(
                    title: Text('${insight.engine} · ${insight.status}'),
                    subtitle: Text(insight.explanation),
                  ),
                  if (_refreshFailed)
                    ListItem(
                      title: const Text('重试读取状态'),
                      onTap: _busy || _refreshing
                          ? null
                          : () => unawaited(_refresh()),
                    ),
                ],
              ),
              if (!widget.readOnly && native)
                generateSection(
                  title: 'sing-box 运行管理',
                  items: [
                    ListItem.open(
                      title: const Text('节点、流量与日志'),
                      subtitle: const Text('原生策略组、延迟、运行数据'),
                      widget: const AndroidNativeDashboard(),
                    ),
                  ],
                ),
              if (!widget.readOnly)
                generateSection(
                  title: '切换内核',
                  items: [
                    if (actions.settled && !native && !owned)
                      ListItem(
                        title: const Text('使用当前订阅切换到 sing-box'),
                        subtitle: Text(
                          !available
                              ? '当前安装包不支持'
                              : !hasProfile
                              ? '请先在订阅页导入链接'
                              : '自动转换、预检；启动失败时尝试恢复 Mihomo',
                        ),
                        onTap: canConfigure && hasProfile
                            ? () => _perform(_useCurrentSubscription)
                            : null,
                      ),
                    if (native)
                      ListItem(
                        title: const Text('切回 Mihomo'),
                        subtitle: const Text('恢复原订阅配置'),
                        onTap: busy || _refreshFailed
                            ? null
                            : () => _perform(_switchToMihomo),
                      ),
                    if (native || owned)
                      ListItem(
                        title: const Text('停止 sing-box'),
                        onTap: !busy && actions.canStopNative
                            ? () => _perform(_stop)
                            : null,
                      ),
                  ],
                ),
              if (!widget.readOnly && _busy)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(_progress),
                ),
              if (_result.isNotEmpty && !widget.readOnly)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: SelectableText(_result),
                ),
            ],
          );
        },
      ),
    );
  }
}
