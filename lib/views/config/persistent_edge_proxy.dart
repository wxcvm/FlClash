import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/desktop/app_proxy_launcher.dart';
import 'package:fl_clash/core/desktop/persistent_edge_proxy.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

final _policy = PersistentEdgeProxy(const WindowsEdgeProxyRegistry(), () async {
  return File(
    path.join(await appPath.homeDirPath, 'edge-proxy-ownership.json'),
  );
});

class PersistentEdgeProxyView extends ConsumerStatefulWidget {
  const PersistentEdgeProxyView({super.key});

  @override
  ConsumerState<PersistentEdgeProxyView> createState() =>
      _PersistentEdgeProxyViewState();
}

class _PersistentEdgeProxyViewState
    extends ConsumerState<PersistentEdgeProxyView> {
  EdgeProxyStatus? _status;
  bool _busy = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    try {
      final status = await _policy.status();
      if (mounted) {
        setState(() {
          _status = status;
          _failed = false;
        });
      }
    } on Exception {
      if (mounted) setState(() => _failed = true);
    } on StateError {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _change({required bool enable}) async {
    if (_busy || ref.read(safeModeProvider)) return;
    final l10n = context.appLocalizations;
    setState(() => _busy = true);
    try {
      if (enable) {
        final confirmed = await dialogs.showMessage(
          context: context,
          title: l10n.edgeProxyTitle,
          message: TextSpan(text: l10n.edgeProxyEnableDetail),
        );
        if (confirmed != true || !mounted || ref.read(safeModeProvider)) return;
        final command = WindowsEdgeProxyRegistry.startupCommand(
          Platform.environment,
        );
        final port = await startIndependentAppProxy();
        if (!mounted || ref.read(safeModeProvider)) return;
        if (port == null || command == null) {
          dialogs.showBanner(
            l10n.appProxyIndependentUnavailable,
            level: BannerLevel.error,
          );
          return;
        }
        await _policy.enable(port, command);
      } else {
        await _policy.disable();
      }
    } on Exception {
      if (mounted) {
        dialogs.showBanner(l10n.edgeProxyError, level: BannerLevel.error);
      }
    } on StateError {
      if (mounted) {
        dialogs.showBanner(l10n.edgeProxyConflict, level: BannerLevel.error);
      }
    } finally {
      if (mounted) await _read();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final status = _status;
    final disabled = _busy || _failed || ref.watch(safeModeProvider);
    final canEnable =
        !disabled &&
        (status == EdgeProxyStatus.off || status == EdgeProxyStatus.pending);
    final canDisable =
        !disabled &&
        (status == EdgeProxyStatus.on ||
            status == EdgeProxyStatus.pending ||
            status == EdgeProxyStatus.ownedConflict);
    final detail = _failed
        ? l10n.edgeProxyError
        : switch (status) {
            null => l10n.loading,
            EdgeProxyStatus.off => l10n.edgeProxyOff,
            EdgeProxyStatus.on => l10n.edgeProxyOn,
            EdgeProxyStatus.pending => l10n.edgeProxyPending,
            EdgeProxyStatus.conflict ||
            EdgeProxyStatus.ownedConflict => l10n.edgeProxyConflict,
          };
    return Scaffold(
      title: l10n.edgeProxyTitle,
      body: ListView(
        padding: context.listInsets.page(
          top: context.sectionsTopPadding,
          bottom: 20 + context.bottomInset,
        ),
        children: [
          generateSection(
            footer: l10n.edgeProxyEnableDetail,
            items: [
              ListItem(
                leading: const GlyphIcon(AppGlyphs.appsList),
                title: const Text('Microsoft Edge'),
                subtitle: Text(detail),
              ),
              if (_failed)
                ListItem(
                  title: Text(l10n.retry),
                  onTap: _busy
                      ? null
                      : () {
                          setState(() => _busy = true);
                          unawaited(_read());
                        },
                ),
              if (canEnable)
                ListItem(
                  title: Text(l10n.edgeProxyEnable),
                  onTap: () => _change(enable: true),
                ),
              if (canDisable)
                ListItem(
                  title: Text(l10n.edgeProxyDisable),
                  onTap: () => _change(enable: false),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
