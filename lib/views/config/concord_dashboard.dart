import 'package:fl_clash/core/api/core_api.dart';
import 'package:fl_clash/core/api/dto.dart';
import 'package:fl_clash/core/api/model_api.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:fl_clash/core/desktop/concord_usage.dart';
import 'concord_usage_view.dart';
import 'package:url_launcher/url_launcher.dart';

Uri? tailnetLoginUri(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'login.tailscale.com' ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443) {
    return null;
  }
  return uri;
}

class ConcordDashboard extends StatefulWidget {
  final CoreApi api;
  final bool tailscale;
  final ConcordUsage? usage;
  const ConcordDashboard({
    super.key,
    required this.api,
    this.usage,
    required this.tailscale,
  });

  @override
  State<ConcordDashboard> createState() => _ConcordDashboardState();
}

class _ConcordDashboardState extends State<ConcordDashboard> {
  late final _traffic = widget.api.watchTraffic(intervalMs: 1000);
  late Future<CoreStats> _stats = widget.api.stats(view: StatsView.detail);
  late final _certificate = widget.api.getMitmCertificate().then(
    (c) => c == null ? '未配置证书' : '${c.subject}\n${c.fingerprint}',
  );
  late final _modules = widget.api.getMitmModuleStatus();
  @override
  Widget build(BuildContext context) => BaseScaffold(
    title: 'Concord 运行面板',
    body: ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
        top: context.sectionsTopPadding,
        bottom: 16 + context.bottomInset,
      ),
      children: [
        StreamBuilder<TrafficSample>(
          stream: _traffic,
          builder: (_, snapshot) {
            final t = snapshot.data;
            return ListItem(
              title: const Text('当前会话流量'),
              subtitle: Text(
                snapshot.hasError ||
                        snapshot.connectionState == ConnectionState.done
                    ? '流量监测已断开'
                    : t == null
                    ? '等待采样'
                    : '↓ ${_size(t.down)}/s · ↑ ${_size(t.up)}/s\n累计下载 ${_size(t.totalDown)} · 上传 ${_size(t.totalUp)}',
              ),
            );
          },
        ),
        if (widget.usage case final recorder?)
          ListItem.open(
            title: const Text('流量历史'),
            subtitle: const Text('按应用、域名、主机与节点统计 · 默认关闭'),
            builder: (_) => ConcordUsageView(recorder: recorder),
          ),
        FutureBuilder<CoreStats>(
          future: _stats,
          builder: (_, snapshot) {
            final s = snapshot.data;
            return ListItem(
              title: const Text('内核资源 · 点击刷新'),
              subtitle: Text(
                snapshot.hasError
                    ? '资源状态不可用'
                    : s == null
                    ? '读取中'
                    : '驻留内存 ${_size(s.rss)} · 连接 ${s.connections?.open ?? "—"} · DNS 缓存 ${s.cacheEntries ?? "—"}',
              ),
              onTap: () => setState(
                () => _stats = widget.api.stats(view: StatsView.detail),
              ),
            );
          },
        ),
        FutureBuilder<String>(
          future: _certificate,
          builder: (_, snapshot) => ListItem(
            title: const Text('HTTPS 证书'),
            subtitle: Text(
              snapshot.hasError ? '证书状态不可用' : snapshot.data ?? '读取中',
            ),
          ),
        ),
        FutureBuilder<List<MitmModuleStatus>>(
          future: _modules,
          builder: (_, snapshot) => ListItem(
            title: const Text('HTTPS 模块'),
            subtitle: Text(
              snapshot.hasError
                  ? '模块状态不可用'
                  : snapshot.hasData
                  ? '${snapshot.data!.length} 个模块'
                  : '读取中',
            ),
          ),
        ),
        if (widget.tailscale) TailnetPanel(api: widget.api),
      ],
    ),
  );
}

String _size(int bytes) => bytes < 1024
    ? '$bytes B'
    : bytes < 1048576
    ? '${(bytes / 1024).toStringAsFixed(1)} KiB'
    : '${(bytes / 1048576).toStringAsFixed(2)} MiB';

class TailnetPanel extends StatefulWidget {
  const TailnetPanel({super.key, required this.api});
  final ConcordFeatures api;

  @override
  State<TailnetPanel> createState() => _TailnetPanelState();
}

class _TailnetPanelState extends State<TailnetPanel> {
  late final _network = widget.api.watchTailnet();
  bool _busy = false;
  String _message = '';

  Future<void> _run(Future<String> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = '正在处理';
    });
    String message;
    try {
      message = await operation();
    } catch (_) {
      message = '操作失败，请检查内核与组网状态';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _message = message;
      });
    }
  }

  Widget _mesh(BuildContext context, AsyncSnapshot<MeshStatus> snapshot) {
    final status = snapshot.data;
    if (snapshot.hasError ||
        status == null ||
        snapshot.connectionState == ConnectionState.done) {
      return Text(
        snapshot.hasError || snapshot.connectionState == ConnectionState.done
            ? '组网状态不可用'
            : '读取组网状态',
      );
    }
    final login = tailnetLoginUri(status.loginUrl);
    return generateSection(
      title: 'Tailscale',
      items: [
        ListItem(
          title: Text(switch (status.state) {
            MeshState.starting => '正在启动',
            MeshState.needsLogin => '等待登录',
            MeshState.needsApproval => '等待管理员批准',
            MeshState.running => '已连接 · ${status.name}',
            MeshState.stopped => '已停止',
            MeshState.failed => '连接失败',
          }),
          subtitle: Text(
            [
              if (status.own case final own?)
                '${own.name} · ${own.addrs.join(', ')}',
              '${status.onlineCount} / ${status.peers.length} 台设备在线',
              if (status.loginError.isNotEmpty) '获取登录链接失败',
              if (_message.isNotEmpty) _message,
            ].join('\n'),
          ),
        ),
        if (status.state == MeshState.needsLogin)
          ListItem(
            title: Text(login == null ? '请求登录链接' : '打开 Tailscale 登录页'),
            onTap: _busy
                ? null
                : () => _run(() async {
                    if (login == null) {
                      await widget.api.loginTailnet();
                      return '已请求登录链接';
                    }
                    return await launchUrl(
                          login,
                          mode: LaunchMode.externalApplication,
                        )
                        ? '等待浏览器登录'
                        : '浏览器未打开';
                  }),
          ),
        if (status.state == MeshState.running ||
            status.state == MeshState.needsApproval)
          ListItem(
            title: const Text('退出 Tailscale 登录'),
            onTap: _busy
                ? null
                : () => _run(() async {
                    await widget.api.logoutTailnet();
                    return '已退出登录';
                  }),
          ),
        if (status.exitNode.isNotEmpty)
          ListItem(
            title: const Text('停用出口节点'),
            subtitle: Text(status.exitPeer?.name ?? status.exitNode),
            onTap: _busy
                ? null
                : () => _run(() async {
                    await widget.api.setExitNode('');
                    return '已停用出口节点';
                  }),
          ),
        for (final peer in status.peers) ...[
          ListItem(
            title: Text(status.nameOf(peer)),
            subtitle: Text(
              '${peer.online ? "在线" : "离线"} · ${peer.addrs.join(", ")}\n↓ ${_size(peer.rx)} · ↑ ${_size(peer.tx)}',
            ),
            trailing: const Text('Ping'),
            onTap: _busy || !peer.online || peer.addrs.isEmpty
                ? null
                : () => _run(() async {
                    final ping = await widget.api.pingPeer(
                      peer.addrs.first,
                      timeout: const Duration(seconds: 5),
                    );
                    return '${status.nameOf(peer)} · ${ping.latency.inMilliseconds} ms · ${ping.path.name}';
                  }),
          ),
          if (peer.online &&
              peer.exitOption &&
              peer.addrs.isNotEmpty &&
              peer.id != status.exitNode)
            ListItem(
              title: Text('使用 ${status.nameOf(peer)} 作为出口'),
              onTap: _busy
                  ? null
                  : () => _run(() async {
                      await widget.api.setExitNode(peer.addrs.first);
                      return '已请求切换出口';
                    }),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) =>
      StreamBuilder<MeshStatus>(stream: _network, builder: _mesh);
}
