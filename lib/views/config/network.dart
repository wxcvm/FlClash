import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/windows_adguard_dns.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/views/config/override.dart';
import 'package:fl_clash/views/config/tun.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' show dirname, isAbsolute, join;

typedef _VpnUpdate<T> = VpnProps Function(VpnProps state, T value);

typedef _NetworkUpdate<T> = NetworkProps Function(NetworkProps state, T value);

typedef _TunUpdate<T> =
    PatchClashConfig Function(PatchClashConfig state, T value);

ConfigWriter<T> _vpnWriter<T>(_VpnUpdate<T> update) {
  return (ref, value) => ref
      .read(vpnSettingProvider.notifier)
      .update((state) => update(state, value));
}

ConfigWriter<T> _networkWriter<T>(_NetworkUpdate<T> update) {
  return (ref, value) => ref
      .read(networkSettingProvider.notifier)
      .update((state) => update(state, value));
}

ConfigWriter<T> _tunWriter<T>(_TunUpdate<T> update) {
  return (ref, value) => ref
      .read(patchClashConfigProvider.notifier)
      .update((state) => update(state, value));
}

ConfigToggleItem _vpnToggle({
  required ConfigLabel title,
  required bool Function(VpnProps state) select,
  required _VpnUpdate<bool> update,
}) {
  return ConfigToggleItem(
    title: title,
    selector: vpnSettingProvider.select(select),
    onChanged: _vpnWriter(update),
  );
}

ConfigToggleItem _networkToggle({
  required ConfigLabel title,
  required bool Function(NetworkProps state) select,
  required _NetworkUpdate<bool> update,
}) {
  return ConfigToggleItem(
    title: title,
    selector: networkSettingProvider.select(select),
    onChanged: _networkWriter(update),
  );
}

class VPNItem extends ConsumerWidget {
  const VPNItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return _vpnToggle(
      title: (l) => 'VPN',
      select: (state) => state.enable,
      update: (state, value) => state.copyWith(enable: value),
    );
  }
}

class TUNItem extends ConsumerWidget {
  const TUNItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return ConfigToggleItem(
      title: (l) => l.tun,
      selector: patchClashConfigProvider.select((state) => state.tun.enable),
      onChanged: _tunWriter(
        (state, value) => state.copyWith.tun(enable: value),
      ),
    );
  }
}

class AllowBypassItem extends ConsumerWidget {
  const AllowBypassItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return _vpnToggle(
      title: (l) => l.allowBypass,
      select: (state) => state.allowBypass,
      update: (state, value) => state.copyWith(allowBypass: value),
    );
  }
}

class VpnSystemProxyItem extends ConsumerWidget {
  const VpnSystemProxyItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return _vpnToggle(
      title: (l) => l.systemProxy,
      select: (state) => state.systemProxy,
      update: (state, value) => state.copyWith(systemProxy: value),
    );
  }
}

class SystemProxyItem extends ConsumerWidget {
  const SystemProxyItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return _networkToggle(
      title: (l) => l.systemProxy,
      select: (state) => state.systemProxy,
      update: (state, value) => state.copyWith(systemProxy: value),
    );
  }
}

class Ipv6Item extends ConsumerWidget {
  const Ipv6Item({super.key});

  @override
  Widget build(BuildContext context, ref) {
    // Keep the core config subscribed while this toggle updates both settings.
    ref.watch(patchClashConfigProvider.select((state) => state.ipv6));
    return ConfigToggleItem(
      title: (l) => 'IPv6',
      selector: vpnSettingProvider.select((state) => state.ipv6),
      onChanged: (toggleRef, value) {
        toggleRef
            .read(vpnSettingProvider.notifier)
            .update((state) => state.copyWith(ipv6: value));
        toggleRef
            .read(patchClashConfigProvider.notifier)
            .update(
              (state) => state.copyWith(
                ipv6: value,
                generalOverrideKeys: {
                  ...state.generalOverrideKeys,
                  GeneralOverrideKey.ipv6,
                },
                dns: state.dns.copyWith(ipv6: value),
                dnsOverrideKeys: {
                  ...state.dnsOverrideKeys,
                  DnsOverrideKey.ipv6,
                },
              ),
            );
      },
    );
  }
}

class AutoSetSystemDnsItem extends ConsumerWidget {
  const AutoSetSystemDnsItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return _networkToggle(
      title: (l) => l.autoSetSystemDns,
      select: (state) => state.autoSetSystemDns,
      update: (state, value) => state.copyWith(autoSetSystemDns: value),
    );
  }
}

class DNSHijackingItem extends ConsumerWidget {
  const DNSHijackingItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return _vpnToggle(
      title: (l) => l.dnsHijacking,
      select: (state) => state.dnsHijacking,
      update: (state, value) => state.copyWith(dnsHijacking: value),
    );
  }
}

class TunStackItem extends ConsumerWidget {
  const TunStackItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return ConfigOptionsItem<TunStack>(
      title: (l) => l.stackMode,
      options: TunStack.values,
      textBuilder: (stack) => stack.name,
      selector: patchClashConfigProvider.select((state) => state.tun.stack),
      onChanged: _tunWriter((state, value) => state.copyWith.tun(stack: value)),
    );
  }
}

class InterfaceNameModeItem extends ConsumerWidget {
  const InterfaceNameModeItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    final appLocalizations = context.appLocalizations;
    return ConfigOptionsItem<InterfaceNameMode>(
      title: (l) => l.interfaceNameMode,
      options: InterfaceNameMode.values,
      textBuilder: (mode) => switch (mode) {
        InterfaceNameMode.clear => appLocalizations.interfaceNameModeClear,
        InterfaceNameMode.follow => appLocalizations.interfaceNameModeFollow,
        InterfaceNameMode.custom => appLocalizations.interfaceNameModeCustom,
      },
      selector: patchClashConfigProvider.select(
        (state) => state.interfaceNameMode,
      ),
      onChanged: _tunWriter(
        (state, value) => state.copyWith(interfaceNameMode: value),
      ),
    );
  }
}

class InterfaceNameItem extends ConsumerWidget {
  const InterfaceNameItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return ConfigTextItem(
      title: (l) => l.interfaceName,
      maxLength: TextInputLimits.name,
      selector: patchClashConfigProvider.select((state) => state.interfaceName),
      onChanged: _tunWriter(
        (state, value) => state.copyWith(interfaceName: value.trim()),
      ),
    );
  }
}

class BypassPrivateRouteItem extends ConsumerWidget {
  const BypassPrivateRouteItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return _networkToggle(
      title: (l) => l.bypassPrivateRoute,
      select: (state) => state.bypassPrivateRoute,
      update: (state, value) => state.copyWith(bypassPrivateRoute: value),
    );
  }
}

class BypassDomainItem extends ConsumerWidget {
  const BypassDomainItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return ConfigListEditItem(
      title: (l) => l.bypassDomain,
      itemMaxLength: TextInputLimits.domain,
      selector: networkSettingProvider.select((state) => state.bypassDomain),
      onChanged: _networkWriter(
        (state, value) => state.copyWith(bypassDomain: value),
      ),
    );
  }
}

class RouteAddressItem extends ConsumerWidget {
  const RouteAddressItem({super.key});

  @override
  Widget build(BuildContext context, ref) {
    return ConfigListEditItem(
      title: (l) => l.routeAddress,
      itemMaxLength: TextInputLimits.cidr,
      itemValidator: validateCidr,
      selector: patchClashConfigProvider.select(
        (state) => state.tun.routeAddress,
      ),
      onChanged: _tunWriter(
        (state, value) => state.copyWith.tun(routeAddress: value),
      ),
    );
  }
}

class LoopbackItem extends StatelessWidget {
  const LoopbackItem({super.key});

  @override
  Widget build(BuildContext context) {
    return ListItem(
      title: Text(context.appLocalizations.loopback),
      onTap: () {
        windows?.runas(
          '"${join(dirname(Platform.resolvedExecutable), "EnableLoopback.exe")}"',
          '',
        );
      },
    );
  }
}

const _maxUint32 = 0xFFFFFFFF;

class _NumberItem extends ConsumerWidget {
  const _NumberItem({
    required this.title,
    required this.select,
    required this.update,
    this.isSeconds = false,
    this.min = 0,
    this.max = _maxUint32,
  });

  final ConfigLabel title;
  final int Function(PatchClashConfig state) select;
  final _TunUpdate<int> update;
  final bool isSeconds;
  final int min;
  final int max;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final label = title(appLocalizations);
    final value = ref.watch(patchClashConfigProvider.select(select));
    return ListItem.input(
      title: Text(label),
      subtitle: Text(
        isSeconds ? appLocalizations.secondsCount(value) : '$value',
      ),
      dialogTitle: label,
      value: '$value',
      resetValue: '${select(defaultClashConfig)}',
      suffixText: isSeconds ? appLocalizations.seconds : null,
      maxLength: TextInputLimits.number,
      keyboardType: TextInputType.number,
      validator: (value) {
        final number = int.tryParse(value?.trim() ?? '');
        if (number == null) {
          return appLocalizations.numberTip(label);
        }
        return number < min || number > max
            ? appLocalizations.numberRangeTip(label, '$min', '$max')
            : null;
      },
      onChanged: (value) {
        if (value == null) {
          return;
        }
        ref
            .read(patchClashConfigProvider.notifier)
            .update((state) => update(state, int.parse(value.trim())));
      },
    );
  }
}

// Android's VPN service starts from these rows; the desktop TUN takes the
// same keys as overrides, so a profile's own values apply unless picked.
List<Widget> tunItems({required bool isMipsStack}) {
  return [
    _NumberItem(
      title: (l) => 'MTU',
      min: minTunMtu,
      max: maxTunMtu,
      select: (state) => state.tun.mtu,
      update: (state, value) => state.copyWith.tun(mtu: value),
    ),
    if (isMipsStack)
      ConfigOptionsItem<String>(
        title: (l) => l.congestionController,
        options: congestionControllers,
        textBuilder: (value) => value,
        selector: patchClashConfigProvider.select(
          (state) => state.tun.congestionController,
        ),
        onChanged: _tunWriter(
          (state, value) => state.copyWith.tun(congestionController: value),
        ),
      ),
    const BypassPrivateRouteItem(),
    const RouteAddressItem(),
    ConfigListEditItem(
      title: (l) => l.routeExcludeAddress,
      itemMaxLength: TextInputLimits.cidr,
      itemValidator: validateCidr,
      selector: patchClashConfigProvider.select(
        (state) => state.tun.routeExcludeAddress,
      ),
      onChanged: _tunWriter(
        (state, value) => state.copyWith.tun(routeExcludeAddress: value),
      ),
    ),
  ];
}

class TunSection extends ConsumerWidget {
  const TunSection({
    super.key,
    required this.isDesktop,
    required this.isLinux,
    required this.isWindows,
  });

  final bool isDesktop;
  final bool isLinux;
  final bool isWindows;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    if (!isDesktop) {
      final isMipsStack = ref.watch(
        patchClashConfigProvider.select(
          (state) => state.tun.stack == TunStack.mips,
        ),
      );
      return generateSection(
        title: appLocalizations.tun,
        items: tunItems(isMipsStack: isMipsStack),
      );
    }
    return OverrideSection(
      title: appLocalizations.tun,
      spec: appTunOverrideSpec(isLinux: isLinux, isWindows: isWindows),
      items: const [BypassPrivateRouteItem(key: ValueKey(#bypassPrivateRoute))],
    );
  }
}

// mihomo keeps TCP keep-alive off on Android whatever the config says
// (component/keepalive), and only Linux honours a routing mark.
List<Widget> outboundItems({required bool isDesktop, required bool isLinux}) {
  return [
    if (isDesktop) ...[
      ConfigToggleItem(
        title: (l) => l.disableKeepAlive,
        selector: patchClashConfigProvider.select(
          (state) => state.disableKeepAlive,
        ),
        onChanged: _tunWriter(
          (state, value) => state.copyWith(disableKeepAlive: value),
        ),
      ),
      _NumberItem(
        title: (l) => l.keepAliveIdle,
        isSeconds: true,
        select: (state) => state.keepAliveIdle,
        update: (state, value) => state.copyWith(keepAliveIdle: value),
      ),
      _NumberItem(
        title: (l) => l.keepAliveIntervalDesc,
        isSeconds: true,
        select: (state) => state.keepAliveInterval,
        update: (state, value) => state.copyWith(keepAliveInterval: value),
      ),
    ],
    if (isLinux)
      _NumberItem(
        title: (l) => l.routingMark,
        select: (state) => state.routingMark,
        update: (state, value) => state.copyWith(routingMark: value),
      ),
  ];
}

List<Widget> networkOptionsItems({
  required bool isDesktop,
  required bool isMacOS,
  required bool isCustomInterfaceName,
}) {
  return [
    if (isDesktop) const TUNItem(),
    if (isMacOS) const AutoSetSystemDnsItem(),
    const TunStackItem(),
    // mihomo's DefaultSocketHook ignores interface-name on Android
    // (core/lib.go installHooks, vendored dialer.go), so these rows only
    // apply on desktop.
    if (isDesktop) ...[
      const InterfaceNameModeItem(),
      if (isCustomInterfaceName) const InterfaceNameItem(),
    ],
  ];
}

class VpnSections extends ConsumerWidget {
  const VpnSections({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final authenticationEnable = ref.watch(
      networkSettingProvider.select((state) => state.authentication.enable),
    );
    return Column(
      children: [
        generateSection(items: const [VPNItem()]),
        generateSection(
          title: 'VPN',
          items: const [
            VpnSystemProxyItem(),
            BypassDomainItem(),
            AllowBypassItem(),
            Ipv6Item(),
            DNSHijackingItem(),
          ],
          footer: [
            if (authenticationEnable)
              appLocalizations.authenticationSystemProxyDesc,
            appLocalizations.bypassDomainDesc,
          ].join('\n'),
        ),
      ],
    );
  }
}

/// AdGuard owns its DNS server choice. FlClash only switches Mihomo's
/// generated upstreams to the Windows resolver; the saved DNS config is intact.
class WindowsAdGuardDnsItem extends ConsumerStatefulWidget {
  const WindowsAdGuardDnsItem({super.key});

  @override
  ConsumerState<WindowsAdGuardDnsItem> createState() =>
      _WindowsAdGuardDnsItemState();
}

class _WindowsAdGuardDnsItemState extends ConsumerState<WindowsAdGuardDnsItem> {
  bool? _enabled;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final enabled = await preferences.getFollowWindowsSystemDns();
    if (mounted) setState(() => _enabled = enabled);
  }

  Future<void> _toggle() async {
    final enabled = _enabled;
    if (enabled == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final setup = ref.read(setupActionProvider.notifier);
      await updateWindowsDnsPreference(
        previous: enabled,
        coreRunning: ref.read(isStartProvider),
        save: preferences.setFollowWindowsSystemDns,
        apply: () => setup.applyProfile(force: true),
      );
    } catch (error) {
      if (mounted) setState(() => _error = compactError(error));
    } finally {
      final saved = await preferences.getFollowWindowsSystemDns();
      if (mounted) {
        setState(() {
          _enabled = saved;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _enabled;
    return ListItem(
      title: const Text('跟随 Windows / AdGuard DNS'),
      subtitle: Text(
        _error ??
            (enabled == null
                ? '读取设置中'
                : enabled
                ? '已启用：使用 Windows DNS；TUN 不再接管 DNS。请到 AdGuard 查询日志确认生效'
                : '未启用：保留当前 DNS 配置。开启后由 Windows / AdGuard 处理解析，原设置不会被覆盖'),
      ),
      onTap: _busy || enabled == null ? null : _toggle,
    );
  }
}

class CodexProxyPreviewItem extends ConsumerWidget {
  const CodexProxyPreviewItem({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final port = ref.watch(
      patchClashConfigProvider.select((state) => state.mixedPort),
    );
    final l = context.appLocalizations;
    final validPort = port > 0 && port <= 65535;
    return ListItem(
      title: Text('Codex · ${l.copyEnvVar}'),
      subtitle: Text('~/.codex/.env · 127.0.0.1:$port'),
      onTap: !validPort
          ? null
          : () async {
              final config = codexProxyDotEnv(port);
              final confirmed = await dialogs.showMessage(
                message: TextSpan(text: config),
                confirmText: l.copy,
              );
              if (confirmed == true) {
                await Clipboard.setData(ClipboardData(text: config));
              }
            },
    );
  }
}

class CodexProxyCreateItem extends ConsumerStatefulWidget {
  const CodexProxyCreateItem({super.key});

  @override
  ConsumerState<CodexProxyCreateItem> createState() =>
      _CodexProxyCreateItemState();
}

class _CodexProxyCreateItemState extends ConsumerState<CodexProxyCreateItem> {
  bool _busy = false;

  Future<void> _create(int port) async {
    setState(() => _busy = true);
    final l = context.appLocalizations;
    try {
      final home = Platform.environment['CODEX_HOME'];
      final profile = Platform.environment['USERPROFILE'];
      final directory = home != null && home.isNotEmpty
          ? home
          : profile == null
          ? null
          : join(profile, '.codex');
      if (directory == null || !isAbsolute(directory)) {
        await dialogs.showMessage(
          message: TextSpan(text: l.unknown),
          confirmText: l.done,
        );
        return;
      }
      final file = File(join(directory, '.env'));
      final state = await inspectCodexProxyConfig(file, port);
      if (!mounted) return;
      if (state != CodexProxyConfigState.missing) {
        await dialogs.showMessage(
          message: TextSpan(
            text: state == CodexProxyConfigState.unavailable
                ? l.unknown
                : l.existsTip('.env'),
          ),
          confirmText: l.done,
        );
        return;
      }
      final confirmed = await dialogs.showMessage(
        message: TextSpan(
          text: '${file.path}\n${managedCodexProxyDotEnv(port)}',
        ),
        confirmText: l.create,
      );
      if (confirmed != true || !mounted) return;
      final created = await createManagedCodexProxyConfig(file, port);
      if (!mounted) return;
      await dialogs.showMessage(
        message: TextSpan(
          text: created ? '${file.path}\n${l.restart}: Codex' : l.error,
        ),
        confirmText: l.done,
      );
    } on Exception {
      if (mounted) {
        await dialogs.showMessage(
          message: TextSpan(text: l.error),
          confirmText: l.done,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final port = ref.watch(
      patchClashConfigProvider.select((state) => state.mixedPort),
    );
    final authentication = ref.watch(
      networkSettingProvider.select((state) => state.authentication.enable),
    );
    final l = context.appLocalizations;
    return ListItem(
      title: Text('Codex · ${l.create} .env'),
      subtitle: Text(_busy ? l.loading : 'HTTP_PROXY / HTTPS_PROXY'),
      onTap: _busy || safeModeBuild || authentication || port < 1 || port > 65535
          ? null
          : () => _create(port),
    );
  }
}

class CodexProxyDiagnosticsItem extends ConsumerStatefulWidget {
  const CodexProxyDiagnosticsItem({super.key});

  @override
  ConsumerState<CodexProxyDiagnosticsItem> createState() =>
      _CodexProxyDiagnosticsItemState();
}

class _CodexProxyDiagnosticsItemState
    extends ConsumerState<CodexProxyDiagnosticsItem> {
  bool _busy = false;

  Future<void> _check(int port, bool running, bool authentication) async {
    setState(() => _busy = true);
    final l = context.appLocalizations;
    try {
      final home = Platform.environment['CODEX_HOME'];
      final profile = Platform.environment['USERPROFILE'];
      final String? directory = home != null && home.isNotEmpty
          ? home
          : profile == null
          ? null
          : join(profile, '.codex');
      final config = directory == null || !isAbsolute(directory)
          ? CodexProxyConfigState.unavailable
          : await inspectCodexProxyConfig(File(join(directory, '.env')), port);
      final fileStatus = switch (config) {
        CodexProxyConfigState.missing => '.env: ∅',
        CodexProxyConfigState.matching => '.env: HTTP_PROXY / HTTPS_PROXY ✓',
        CodexProxyConfigState.existing => l.existsTip('.env'),
        CodexProxyConfigState.unavailable => '.env: ${l.unknown}',
      };
      final code = running && !authentication && !safeModeBuild
          ? await probeCodexProxy(port)
          : null;
      final connection = authentication
          ? l.authentication
          : !running || safeModeBuild
          ? l.notRunning
          : code == null
          ? l.networkConnectionError
          : 'HTTPS / HEAD: HTTP $code';
      if (!mounted) return;
      await dialogs.showMessage(
        message: TextSpan(
          text: '$fileStatus\n127.0.0.1:$port → chatgpt.com\n$connection',
        ),
        confirmText: l.done,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final port = ref.watch(
      patchClashConfigProvider.select((state) => state.mixedPort),
    );
    final running = ref.watch(isStartProvider);
    final authentication = ref.watch(
      networkSettingProvider.select((state) => state.authentication.enable),
    );
    final l = context.appLocalizations;
    return ListItem(
      title: Text('Codex · ${l.healthCheck}'),
      subtitle: Text(_busy ? l.loading : 'HTTPS / HEAD · chatgpt.com'),
      onTap: _busy || port < 1 || port > 65535
          ? null
          : () => _check(port, running, authentication),
    );
  }
}

class SystemProxySection extends StatelessWidget {
  const SystemProxySection({super.key});

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return generateSection(
      title: appLocalizations.system,
      items: [
        const SystemProxyItem(),
        if (system.isWindows) const WindowsAdGuardDnsItem(),
        if (system.isWindows) const CodexProxyPreviewItem(),
        if (system.isWindows) const CodexProxyCreateItem(),
        if (system.isWindows) const CodexProxyDiagnosticsItem(),
        const BypassDomainItem(),
        if (system.isWindows) const LoopbackItem(),
      ],
    );
  }
}

class NetworkOptionsSection extends ConsumerWidget {
  const NetworkOptionsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCustomInterfaceName = ref.watch(
      patchClashConfigProvider.select(
        (state) => state.interfaceNameMode == InterfaceNameMode.custom,
      ),
    );
    final appLocalizations = context.appLocalizations;
    return generateSection(
      title: appLocalizations.options,
      items: networkOptionsItems(
        isDesktop: system.isDesktop,
        isMacOS: system.isMacOS,
        isCustomInterfaceName: isCustomInterfaceName,
      ),
      footer: system.isDesktop ? appLocalizations.tunDesc : null,
    );
  }
}

class NetworkListView extends StatelessWidget {
  const NetworkListView({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
        top: context.sectionsTopPadding,
        bottom: 16 + context.bottomInset,
      ),
      children: [
        if (system.isAndroid) const VpnSections(),
        if (system.isDesktop) const SystemProxySection(),
        const NetworkOptionsSection(),
        TunSection(
          isDesktop: system.isDesktop,
          isLinux: system.isLinux,
          isWindows: system.isWindows,
        ),
        generateSection(
          title: context.appLocalizations.outbound,
          items: outboundItems(
            isDesktop: system.isDesktop,
            isLinux: system.isLinux,
          ),
        ),
      ],
    );
  }
}
