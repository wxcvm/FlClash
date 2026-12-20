import 'dart:async';
import 'dart:io';
import 'concord_dashboard.dart';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/clash_native_file.dart';
import 'package:fl_clash/core/connection_topology.dart';
import 'package:fl_clash/core/desktop/native_clash_controller.dart';
import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/core/desktop/native_installer.dart';
import 'package:fl_clash/core/desktop/network_diagnostics.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/native_core.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/views/connection/topology_graph.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/state.dart';

/// Desktop-only control for native external cores.
/// System proxy and process ownership are coordinated by NativeCoreHandoff.
class NativeCoreView extends ConsumerStatefulWidget {
  const NativeCoreView({super.key});

  @override
  ConsumerState<NativeCoreView> createState() => _NativeCoreViewState();
}

class _NativeCoreViewState extends ConsumerState<NativeCoreView> {
  String _result = '';
  final List<String> _logs = [];
  StreamSubscription<String>? _logSubscription;
  StreamSubscription<String>? _handoffSubscription;
  StreamSubscription<bool>? _handoffStateSubscription;
  bool _busy = false;
  int _nativeSnapshotRevision = 0;
  List<TrackerInfo>? _nativeConnections;
  Map<String, NativeProxyGroup> _nativeGroups = const {};
  String _nativeTestUrl = 'https://www.cloudflare.com/cdn-cgi/trace';

  @override
  void initState() {
    super.initState();
    void addLog(String line) {
      if (!mounted) return;
      setState(() {
        _logs.add(line.trimRight());
        if (_logs.length > 100) _logs.removeAt(0);
      });
    }

    _logSubscription = nativeCoreRuntime.logs.listen(addLog);
    _handoffSubscription = nativeCoreHandoff.messages.listen(addLog);
    _handoffStateSubscription = nativeCoreHandoff.busyChanges.listen((_) {
      _nativeSnapshotRevision++;
      if (mounted) {
        setState(() {
          _nativeConnections = null;
          _nativeGroups = const {};
          _nativeTestUrl = 'https://www.cloudflare.com/cdn-cgi/trace';
        });
      }
    });
  }

  @override
  void dispose() {
    unawaited(_logSubscription?.cancel());
    unawaited(_handoffSubscription?.cancel());
    unawaited(_handoffStateSubscription?.cancel());
    super.dispose();
  }

  Future<String> _useCurrentSubscription() =>
      _activateSubscription(NativeCoreKind.singBox);

  Future<String> _activateSubscription(
    NativeCoreKind kind, {
    bool tailscale = false,
  }) async {
    final profile = ref.read(currentProfileProvider);
    if (profile == null) return '请先在订阅页导入链接';
    if (ref.read(networkSettingProvider).authentication.enable) {
      return '当前代理入口需要认证，保留 Mihomo 和原连接';
    }
    final settings = ref.read(patchClashConfigProvider);
    final concord = kind == NativeCoreKind.concord;
    if (concord && settings.tun.enable) return 'Concord 独立模式使用本机代理，当前 TUN 保持不变';
    final yaml = await ref
        .read(setupActionProvider.notifier)
        .getProfileWithId(profile.id);
    if (!mounted || yaml.isEmpty) return '未读取到当前订阅，原连接保持不变';
    final directory = await Directory(
      await appPath.homeDirPath,
    ).createTemp('${kind.executableName}-clash-');
    String? preparedPath;
    final tailnetHome = concord && tailscale
        ? Directory('${directory.parent.path}/concord-tailnet/${profile.id}')
        : null;
    try {
      await tailnetHome?.create(recursive: true);
      final candidate = concord
          ? await createConcordCandidate(
              yaml,
              directory,
              settings.mixedPort > 0 ? settings.mixedPort : 17890,
              tailscale: tailscale,
            )
          : await createClashNativeCandidateFromYaml(
              yaml,
              directory,
              recoveryGroup: ref.read(downloadSpeedAutoGroupProvider),
              selected: profile.selectedMap,
              inbounds: nativeSubscriptionInbounds(
                tun: settings.tun.enable,
                ipv6: settings.ipv6,
                mixedPort: settings.mixedPort > 0 ? settings.mixedPort : 17890,
              ),
            );
      preparedPath = candidate.path;
      final executable =
          await nativeCoreInstaller.installedExecutable(kind) ??
          (await nativeCoreInstaller.installLatest(kind)).executable;
      if (!mounted ||
          ref.read(currentProfileProvider) != profile ||
          ref.read(patchClashConfigProvider) != settings) {
        await directory.delete(recursive: true);
        return '订阅或网络设置已变化，原连接保持不变';
      }
      await nativeCoreHandoff.activate(
        NativeCoreSpec(
          kind: kind,
          executable: executable,
          configPath: candidate.path,
          selection: concord ? profile.selectedMap : const {},
          profileId: profile.id,
          tailnetHome: tailnetHome?.path,
        ),
      );
      if (concord) return 'Concord 已启动，使用独立配置；外网连通性待验证';
      return settings.tun.enable
          ? '已使用当前订阅启动 sing-box TUN，外网连通性待验证'
          : '已使用当前订阅启动 sing-box';
    } catch (_) {
      if (preparedPath == null ||
          nativeCoreRuntime.activeSpec?.configPath != preparedPath) {
        await directory.delete(recursive: true);
      }
      rethrow;
    }
  }

  Future<void> _perform(Future<String> Function() task) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final text = await task();
      if (mounted) setState(() => _result = text);
    } catch (error) {
      if (mounted) setState(() => _result = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _stop() async {
    await nativeCoreHandoff.deactivate();
    if (!mounted) return '独立内核已停止';
    if (!ref.read(isStartProvider) &&
        ref.read(currentProfileProvider) != null) {
      final started = await ref
          .read(setupActionProvider.notifier)
          .setRunning(true, initialize: true);
      if (!started) return '独立内核已停止，Mihomo 未启动';
    }
    return '已切回 Mihomo';
  }

  Future<String> _readNativeSnapshot() async {
    final spec = nativeCoreRuntime.activeSpec;
    if (spec == null || nativeCoreHandoff.busy) return '当前没有可读取的独立内核';
    final revision = ++_nativeSnapshotRevision;
    setState(() {
      _nativeConnections = null;
      _nativeGroups = const {};
    });
    bool current() =>
        mounted &&
        revision == _nativeSnapshotRevision &&
        identical(nativeCoreRuntime.activeSpec, spec) &&
        !nativeCoreHandoff.busy;
    final session = nativeCoreRuntime.concord;
    if (session != null && spec.kind == NativeCoreKind.concord) {
      final (connections, groups) = await (
        session.connections(),
        session.groups(),
      ).wait;
      if (!current()) return '内核会话已变化，请重新读取';
      setState(() {
        _nativeConnections = connections;
        _nativeGroups = {
          for (final group in groups)
            group.name: NativeProxyGroup(
              tag: group.name,
              type: group.type,
              selected: group.now ?? '',
              members: group.all ?? const [],
            ),
        };
        _nativeTestUrl = 'https://www.gstatic.com/generate_204';
      });
      return '已读取 Concord 当前连接与策略组快照';
    }
    final controller = await NativeClashController.fromSpec(spec);
    if (!current()) return '内核会话已变化，请重新读取';
    if (controller == null) {
      return '需要已启用且配置密钥的 127.0.0.1 Clash API；本次未修改原生配置';
    }
    final results = await Future.wait([
      controller.connections(),
      controller.groups(),
    ]);
    if (!current()) return '内核会话已变化，请重新读取';
    final connections = results[0] as List<TrackerInfo>;
    final groups = results[1] as List<NativeProxyGroup>;
    setState(() {
      _nativeConnections = connections;
      _nativeGroups = {for (final group in groups) group.tag: group};
      _nativeTestUrl = controller.testUrl;
    });
    return '已读取 sing-box 当前连接与策略组快照';
  }

  Future<String> _selectNativeOutbound(String group, String outbound) async {
    final spec = nativeCoreRuntime.activeSpec;
    final session = nativeCoreRuntime.concord;
    if (session != null &&
        spec != null &&
        spec.kind == NativeCoreKind.concord) {
      await session.api.selectProxy(group, outbound);
      if (!mounted || !identical(nativeCoreRuntime.concord, session))
        return '内核会话已变化';
      await _readNativeSnapshot();
      if (!mounted ||
          !identical(nativeCoreRuntime.concord, session) ||
          _nativeGroups[group]?.selected != outbound)
        return '策略组切换未得到当前内核确认';
      if (spec.profileId != null &&
          spec.profileId == ref.read(currentProfileProvider)?.id) {
        ref
            .read(profilesActionProvider.notifier)
            .updateCurrentSelectedMap(group, outbound);
      }
      return 'Concord 已确认切换至 $outbound';
    }
    if (spec == null || spec.kind != NativeCoreKind.singBox) {
      return 'sing-box 会话已结束';
    }
    final revision = _nativeSnapshotRevision;
    final controller = await NativeClashController.fromSpec(spec);
    if (!mounted ||
        revision != _nativeSnapshotRevision ||
        !identical(nativeCoreRuntime.activeSpec, spec) ||
        controller == null) {
      return '内核会话已变化，未执行切换';
    }
    await controller.select(group, outbound);
    final message = await _readNativeSnapshot();
    if (_nativeGroups[group]?.selected == outbound) {
      return '已切换至 $outbound，内核返回值已确认';
    }
    return '$message；切换请求尚未由内核快照确认';
  }

  Future<String> _testNativeGroup(String groupTag) async {
    final group = _nativeGroups[groupTag];
    final spec = nativeCoreRuntime.activeSpec;
    if (group == null ||
        !group.selectable ||
        group.selected.isEmpty ||
        !group.members.contains(group.selected) ||
        spec == null ||
        (spec.kind != NativeCoreKind.singBox &&
            spec.kind != NativeCoreKind.concord)) {
      return '当前策略组没有可测速的已选节点';
    }
    final revision = _nativeSnapshotRevision;
    if (spec.kind == NativeCoreKind.concord) {
      final session = nativeCoreRuntime.concord;
      if (session == null) return 'Concord 会话已结束';
      final result = await session.api.testDelay(
        group.selected,
        url: _nativeTestUrl,
        timeout: 8000,
      );
      if (!mounted ||
          revision != _nativeSnapshotRevision ||
          !identical(nativeCoreRuntime.concord, session))
        return '内核会话已变化';
      if (result.value <= 0) return result.value == -1 ? '延迟测试超时' : '延迟测试失败';
      return '已测试 ${group.selected}：${result.value} ms（${result.url}）';
    }
    final controller = await NativeClashController.fromSpec(spec);
    if (!mounted ||
        revision != _nativeSnapshotRevision ||
        !identical(nativeCoreRuntime.activeSpec, spec) ||
        controller == null) {
      return '内核会话已变化，未开始测速';
    }
    final delay = await controller.testDelay(group.selected);
    if (!mounted ||
        revision != _nativeSnapshotRevision ||
        !identical(nativeCoreRuntime.activeSpec, spec)) {
      return '内核会话已变化，测速结果未应用';
    }
    await _readNativeSnapshot();
    if (_nativeGroups[groupTag]?.selected != group.selected) {
      return '测速完成，但策略组已变化；请重新读取当前状态';
    }
    return '已测试 ${group.selected}：$delay ms（${controller.testUrl}）';
  }

  Future<String> _diagnose() async {
    final kind = nativeCoreRuntime.activeKind;
    final mihomoRunning = ref.read(isStartProvider);
    final config = ref.read(patchClashConfigProvider);
    final selectedGroupName = kind == null
        ? ref.read(currentProfileProvider)?.currentGroupName
        : null;
    final selectedNodeName =
        selectedGroupName == null || selectedGroupName.isEmpty
        ? null
        : ref.read(realSelectedProxyStateProvider(selectedGroupName)).proxyName;
    final followingWindowsDns =
        kind == null && await preferences.getFollowWindowsSystemDns();
    final checks =
        await DesktopNetworkDiagnostics(
          hostSnapshot: () =>
              ref.read(coreHandlerProvider).getNetworkSnapshot(),
          coreDnsTrace: () => ref.read(coreHandlerProvider).traceNetworkDns(),
          coreHealth: () => ref.read(coreHandlerProvider).getNetworkHealth(),
          nodeDns: (name) => ref.read(coreHandlerProvider).checkNodeDns(name),
          nodeHttps: (name) =>
              ref.read(coreHandlerProvider).checkNodeHttps(name),
        ).run(
          engine: kind?.label ?? 'Mihomo',
          running: kind != null || mihomoRunning,
          switching: nativeCoreHandoff.busy,
          systemProxyEnabled: ref.read(networkSettingProvider).systemProxy,
          nativeSystemProxy: nativeCoreHandoff.ownsNativeSystemProxy,
          nativeEngine: kind != null,
          proxyPort: kind != null
              ? systemProxyQueue?.nativeHttpPort
              : mihomoRunning
              ? config.mixedPort
              : null,
          tunConfigured: kind != null
              ? nativeCoreHandoff.nativeTunConfigured
              : config.tun.enable,
          followingWindowsDns: followingWindowsDns,
          selectedNodeName: selectedNodeName,
        );
    if (nativeCoreHandoff.busy ||
        nativeCoreRuntime.activeKind != kind ||
        (kind == null && ref.read(isStartProvider) != mihomoRunning) ||
        (kind == null &&
            ref.read(currentProfileProvider)?.currentGroupName !=
                selectedGroupName) ||
        (kind == null &&
            selectedGroupName != null &&
            selectedGroupName.isNotEmpty &&
            ref
                    .read(realSelectedProxyStateProvider(selectedGroupName))
                    .proxyName !=
                selectedNodeName)) {
      return '诊断过程中内核状态已变化，请重新运行';
    }
    return [
      'Windows 只读网络诊断（不修改代理、DNS 或 TUN）',
      ...checks.map((check) => check.summary),
      '说明：代理 HTTPS 仅验证 Cloudflare 测试地址；'
          '系统 DNS 和 Windows 路由读取结果不等于代理内核 DNS 或 TUN 实际接管。',
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final active = nativeCoreRuntime.activeKind;
    final recoveryPending = nativeCoreHandoff.recoveryPending;
    final hasSubscription = ref.watch(currentProfileProvider) != null;
    return BaseScaffold(
      title: '内核切换',
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
          top: context.sectionsTopPadding,
          bottom: 16 + context.bottomInset,
        ),
        children: [
          generateSection(
            title: '当前内核',
            items: [
              ListItem(
                title: Text(
                  nativeCoreHandoff.busy
                      ? '正在切换'
                      : recoveryPending
                      ? '待恢复'
                      : active?.label ?? 'Mihomo',
                ),
                subtitle: Text(
                  recoveryPending
                      ? '上次切换尚未恢复，网络状态未确认'
                      : active != null
                      ? '独立内核已运行，实际连通性仍需验证'
                      : ref.watch(isStartProvider)
                      ? '已启动'
                      : '未启动',
                ),
              ),
              if (nativeCoreRuntime.concord case final session?)
                ListItem.open(
                  title: const Text('Concord 运行面板'),
                  subtitle: const Text('实时流量、资源、证书与组网状态'),
                  builder: (_) => ConcordDashboard(
                    api: session.api,
                    usage: session.usage,
                    tailscale:
                        nativeCoreRuntime.activeSpec?.tailnetHome != null,
                  ),
                ),
              if (active != null ||
                  nativeCoreHandoff.hasMihomoToRestore ||
                  nativeCoreHandoff.ownsNativeSystemProxy)
                ListItem(
                  title: const Text('切回 Mihomo'),
                  onTap: _busy || nativeCoreHandoff.busy
                      ? null
                      : () => _perform(_stop),
                ),
            ],
          ),
          generateSection(
            title: '切换内核',
            items: [
              ListItem.toggle(
                title: const Text('主页启动时优先使用 Concord'),
                subtitle: const Text('下次手动启动生效。未安装内核或网络设置不兼容时使用 Mihomo。'),
                value: preferences.preferConcord,
                onChanged: _busy
                    ? null
                    : (value) =>
                          _perform(() => preferences.setPreferConcord(value)),
              ),
              ListItem(
                title: const Text('使用当前订阅切换到 Concord'),
                subtitle: const Text(
                  '优先使用内置内核，缺失时下载并校验官方版本。启动时同步节点选择，仅使用本机混合代理。',
                ),
                onTap:
                    _busy ||
                        !hasSubscription ||
                        !nativeCoreInstaller.supported ||
                        active != null ||
                        nativeCoreHandoff.blocksMihomoStart
                    ? null
                    : () => _perform(
                        () => _activateSubscription(NativeCoreKind.concord),
                      ),
              ),
              ListItem(
                title: const Text('启动 Concord 并加入 Tailscale'),
                subtitle: const Text('按订阅保存设备身份，不接收子网路由。启动后在运行面板登录。'),
                onTap:
                    _busy ||
                        !hasSubscription ||
                        !nativeCoreInstaller.supported ||
                        active != null ||
                        nativeCoreHandoff.blocksMihomoStart
                    ? null
                    : () => _perform(
                        () => _activateSubscription(
                          NativeCoreKind.concord,
                          tailscale: true,
                        ),
                      ),
              ),
              ListItem(
                title: const Text('使用当前订阅切换到 sing-box'),
                subtitle: Text(
                  !nativeCoreInstaller.supported
                      ? '当前安装包不支持'
                      : !hasSubscription
                      ? '请先在订阅页导入链接'
                      : '自动转换、预检；启动失败时尝试恢复 Mihomo',
                ),
                onTap:
                    _busy ||
                        !hasSubscription ||
                        !nativeCoreInstaller.supported ||
                        active != null ||
                        nativeCoreHandoff.blocksMihomoStart
                    ? null
                    : () => _perform(_useCurrentSubscription),
              ),
            ],
          ),
          generateSection(
            title: '运行',
            items: [
              ListItem(
                title: const Text('运行状态'),
                subtitle: Text(
                  recoveryPending
                      ? '恢复尚未完成'
                      : active == null
                      ? ref.watch(isStartProvider)
                            ? 'Mihomo 已启动（外网连通性未验证）'
                            : '内核未运行'
                      : '${active.label} 进程运行中（外网连通性未验证）',
                ),
              ),
              ListItem(
                title: const Text('系统代理接管'),
                subtitle: Text(
                  recoveryPending && nativeCoreHandoff.ownsNativeSystemProxy
                      ? '系统代理待清理，未确认恢复'
                      : nativeCoreHandoff.ownsNativeSystemProxy
                      ? '系统代理已设置（不代表代理出口可用）'
                      : '未由独立内核设置',
                ),
              ),
              ListItem(
                title: const Text('原生 TUN'),
                subtitle: Text(
                  nativeCoreHandoff.nativeTunConfigured
                      ? 'sing-box 已配置 TUN 自动路由，未独立验证实际网络接管'
                      : '未启动原生 TUN 自动路由',
                ),
              ),
              if (system.isWindows)
                ListItem(
                  title: const Text('一键诊断 Windows 网络'),
                  subtitle: const Text(
                    '只读检查代理、系统 DNS、节点入口 DNS、节点 HTTPS、历史证据和 TUN 路由',
                  ),
                  onTap: _busy || nativeCoreHandoff.busy
                      ? null
                      : () => _perform(_diagnose),
                ),
            ],
            footer: '默认使用 Mihomo。支持转换的订阅才切换内核，不修改原订阅。',
          ),
          if (active == NativeCoreKind.singBox ||
              active == NativeCoreKind.concord)
            generateSection(
              title: '${active!.label} 连接与策略组',
              items: [
                ListItem(
                  title: const Text('刷新原生连接快照'),
                  subtitle: Text(
                    active == NativeCoreKind.concord
                        ? '使用已认证的 Concord 内核会话'
                        : '使用已配置的本机 Clash API，不额外开启监听',
                  ),
                  onTap: _busy || nativeCoreHandoff.busy
                      ? null
                      : () => _perform(_readNativeSnapshot),
                ),
                if (_nativeConnections case final connections?) ...[
                  ListItem(title: Text('当前连接：${connections.length}')),
                  for (final group in _nativeGroups.values)
                    if (group.selectable &&
                        group.selected.isNotEmpty &&
                        group.members.contains(group.selected)) ...[
                      ListItem<String>.options(
                        title: Text(group.tag),
                        subtitle: Text(
                          '${active.label} Selector · '
                          '${group.selectedDelayMs == null ? '未测速' : '上次延迟 ${group.selectedDelayMs} ms'}',
                        ),
                        options: group.members,
                        value: group.selected,
                        textBuilder: (tag) => tag,
                        onChanged: (tag) => _perform(
                          () => _selectNativeOutbound(group.tag, tag),
                        ),
                      ),
                      ListItem(
                        title: const Text('测试当前节点延迟'),
                        subtitle: Text('测试地址：$_nativeTestUrl'),
                        onTap: _busy
                            ? null
                            : () => _perform(() => _testNativeGroup(group.tag)),
                      ),
                    ] else
                      ListItem(
                        title: Text(group.tag),
                        subtitle: Text('${group.type} · ${group.selected}'),
                      ),
                  TopologyGraphView(
                    key: ValueKey(_nativeSnapshotRevision),
                    routes: connectionRoutes(connections),
                    viewportHeight: 260,
                    fitToViewport: true,
                  ),
                ],
              ],
              footer: '按需读取当前内核实际数据；不显示 Mihomo 缓存或自动切换节点。',
            ),
          if (_result.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: SelectableText(_result),
            ),
          if (_logs.isNotEmpty)
            generateSection(
              title: '运行日志',
              items: [ListItem(title: SelectableText(_logs.join('\n')))],
            ),
        ],
      ),
    );
  }
}
