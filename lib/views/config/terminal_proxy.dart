import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/desktop/terminal_proxy_launcher.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'local_proxy_launch.dart';

class TerminalProxyLaunchSection extends ConsumerStatefulWidget {
  const TerminalProxyLaunchSection({
    this.launcher = const TerminalProxyLauncher(),
    super.key,
  });

  final TerminalProxyLauncher launcher;

  @override
  ConsumerState<TerminalProxyLaunchSection> createState() =>
      _TerminalProxyLaunchSectionState();
}

class _TerminalProxyLaunchSectionState
    extends ConsumerState<TerminalProxyLaunchSection> {
  ProxyTerminal? _launching;

  String _label(ProxyTerminal terminal) => switch (terminal) {
    ProxyTerminal.powershell => 'PowerShell 7',
    ProxyTerminal.windowsPowerShell => 'Windows PowerShell 5.1',
    ProxyTerminal.commandPrompt => context.appLocalizations.terminalProxyCmd,
  };

  Future<void> _launch(ProxyTerminal terminal) async {
    if (_launching != null) return;
    final l10n = context.appLocalizations;
    if (proxyLaunchHasAuthentication(ref)) {
      dialogs.showBanner(
        l10n.codexProxyAuthenticated,
        level: BannerLevel.error,
      );
      return;
    }
    final port = ref.read(patchClashConfigProvider).mixedPort;
    setState(() => _launching = terminal);
    try {
      final result = await widget.launcher.launch(
        terminal,
        port: port,
        isCurrent: () => mounted && proxyLaunchIsCurrent(ref, port),
      );
      if (!mounted) return;
      final label = _label(terminal);
      final message = switch (result) {
        TerminalProxyLaunchResult.requested => l10n.terminalProxyRequested(
          label,
        ),
        TerminalProxyLaunchResult.unavailable => l10n.codexProxyUnavailable,
        TerminalProxyLaunchResult.notInstalled => l10n.terminalProxyMissing(
          label,
        ),
        TerminalProxyLaunchResult.standardUserRequired =>
          l10n.terminalProxyStandardUserRequired,
        TerminalProxyLaunchResult.failed => l10n.terminalProxyFailed(label),
      };
      dialogs.showBanner(
        message,
        level: result == TerminalProxyLaunchResult.requested
            ? BannerLevel.success
            : BannerLevel.error,
      );
    } finally {
      if (mounted) setState(() => _launching = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final port = ref.watch(
      patchClashConfigProvider.select((state) => state.mixedPort),
    );
    return generateSection(
      title: l10n.terminalProxyTitle,
      footer: l10n.terminalProxyDesc,
      items: [
        for (final terminal in ProxyTerminal.values)
          ListItem(
            leading: const GlyphIcon(AppGlyphs.code),
            title: Text(_label(terminal)),
            subtitle: Text(
              _launching == terminal
                  ? l10n.loading
                  : port > 0
                  ? '127.0.0.1:$port'
                  : l10n.mixedPort,
            ),
            onTap: _launching == null ? () => _launch(terminal) : null,
          ),
      ],
    );
  }
}
