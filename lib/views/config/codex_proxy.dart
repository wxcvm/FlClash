import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/desktop/codex_proxy_launcher.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/config.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class CodexProxyLaunchSection extends ConsumerStatefulWidget {
  const CodexProxyLaunchSection({
    this.launcher = const CodexProxyLauncher(),
    super.key,
  });

  final CodexProxyLauncher launcher;

  @override
  ConsumerState<CodexProxyLaunchSection> createState() =>
      _CodexProxyLaunchSectionState();
}

class _CodexProxyLaunchSectionState
    extends ConsumerState<CodexProxyLaunchSection> {
  bool _launching = false;

  bool get _authenticated =>
      ref.read(networkSettingProvider).authentication.credentials.isNotEmpty;

  bool _isCurrent(int port) =>
      mounted &&
      !ref.read(safeModeProvider) &&
      ref.read(isStartProvider) &&
      !ref.read(suspendProvider) &&
      ref.read(coreStatusProvider) == CoreStatus.connected &&
      ref.read(patchClashConfigProvider).mixedPort == port &&
      !_authenticated;

  Future<void> _launch() async {
    if (_launching) return;
    final l10n = context.appLocalizations;
    if (_authenticated) {
      dialogs.showBanner(
        l10n.codexProxyAuthenticated,
        level: BannerLevel.error,
      );
      return;
    }
    final port = ref.read(patchClashConfigProvider).mixedPort;
    setState(() => _launching = true);
    try {
      final result = await widget.launcher.launch(
        port: port,
        isCurrent: () => _isCurrent(port),
      );
      if (!mounted) return;
      final message = switch (result) {
        CodexProxyLaunchResult.requested => l10n.codexProxyRequested,
        CodexProxyLaunchResult.unavailable => l10n.codexProxyUnavailable,
        CodexProxyLaunchResult.aliasMissing => l10n.codexProxyAliasMissing,
        CodexProxyLaunchResult.standardUserRequired =>
          l10n.codexProxyStandardUserRequired,
        CodexProxyLaunchResult.alreadyRunning => l10n.codexProxyAlreadyRunning,
        CodexProxyLaunchResult.failed => l10n.codexProxyFailed,
      };
      dialogs.showBanner(
        message,
        level: result == CodexProxyLaunchResult.requested
            ? BannerLevel.success
            : BannerLevel.error,
      );
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final port = ref.watch(
      patchClashConfigProvider.select((state) => state.mixedPort),
    );
    final l10n = context.appLocalizations;
    return generateSection(
      footer: l10n.codexProxyLaunchDesc,
      items: [
        ListItem(
          leading: const GlyphIcon(AppGlyphs.link),
          title: Text(l10n.codexProxyLaunch),
          subtitle: Text(
            _launching
                ? l10n.loading
                : port > 0
                ? '127.0.0.1:$port'
                : l10n.mixedPort,
          ),
          onTap: _launching ? null : _launch,
        ),
      ],
    );
  }
}
