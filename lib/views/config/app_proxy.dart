import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/desktop/app_proxy_launcher.dart';
import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/core/desktop/native_proxy.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/providers/native_core.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import 'local_proxy_launch.dart';
import 'persistent_edge_proxy.dart';

final _store = AppProxyStore(() async => Directory(await appPath.homeDirPath));

String _routeLabel(AppLocalizations l10n, AppProxyRoute route) =>
    switch (route) {
      AppProxyRoute.mihomo => l10n.appProxyMihomo,
      AppProxyRoute.native => l10n.appProxyNative,
      AppProxyRoute.independent => l10n.appProxyIndependent,
    };

String _modeLabel(AppLocalizations l10n, AppProxyMode mode) => switch (mode) {
  AppProxyMode.environment => l10n.appProxyEnvironment,
  AppProxyMode.chromium => l10n.appProxyChromium,
};

class AppProxyView extends ConsumerStatefulWidget {
  const AppProxyView({
    this.store,
    this.launcher = const AppProxyLauncher(),
    super.key,
  });

  final AppProxyStore? store;
  final AppProxyLauncher launcher;

  @override
  ConsumerState<AppProxyView> createState() => _AppProxyViewState();
}

class _AppProxyViewState extends ConsumerState<AppProxyView> {
  List<AppProxyEntry>? _apps;
  bool _loadFailed = false;
  bool _editing = false;
  String? _launching;

  AppProxyStore get store => widget.store ?? _store;
  bool get _isAllowed => mounted && !ref.read(safeModeProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final apps = await store.read();
      if (mounted) setState(() => _apps = apps);
    } on Exception {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  Future<void> _edit([AppProxyEntry? entry]) async {
    if (_editing || _launching != null) return;
    setState(() => _editing = true);
    try {
      final saved = await showFormSheet<AppProxyEntry>(
        context: context,
        builder: (_) => _AppProxyForm(entry: entry),
      );
      if (!mounted || saved == null) return;
      final apps = await store.save(saved);
      if (mounted) setState(() => _apps = apps);
    } on Exception {
      if (mounted) _banner(context.appLocalizations.appProxyStorageError);
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  Future<void> _remove(AppProxyEntry entry) async {
    if (_editing || _launching != null) return;
    setState(() => _editing = true);
    try {
      final l10n = context.appLocalizations;
      final confirmed = await dialogs.showMessage(
        context: context,
        title: l10n.delete,
        confirmText: l10n.delete,
        destructive: true,
        message: TextSpan(text: entry.name),
      );
      if (!mounted || confirmed != true) return;
      final apps = await store.remove(entry.id);
      if (mounted) setState(() => _apps = apps);
    } on Exception {
      if (mounted) _banner(context.appLocalizations.appProxyStorageError);
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  Future<AppProxyTarget?> _selectTarget(AppProxyRoute route) async {
    switch (route) {
      case AppProxyRoute.mihomo:
        final port = ref.read(patchClashConfigProvider).mixedPort;
        if (!proxyLaunchIsCurrent(ref, port)) return null;
        return AppProxyTarget(
          port,
          () => _isAllowed && proxyLaunchIsCurrent(ref, port),
        );
      case AppProxyRoute.native:
        final spec = nativeCoreRuntime.activeSpec;
        bool current() =>
            _isAllowed &&
            !nativeCoreHandoff.busy &&
            nativeCoreRuntime.isRunning &&
            identical(nativeCoreRuntime.activeSpec, spec);
        if (spec == null || !current()) return null;
        final endpoint = await detectNativeHttpEndpoint(spec);
        return endpoint == null || !current()
            ? null
            : AppProxyTarget(endpoint.port, current);
      case AppProxyRoute.independent:
        final port = await startIndependentAppProxy();
        return port == null ? null : AppProxyTarget(port, () => _isAllowed);
    }
  }

  void _banner(String message, {bool success = false}) {
    dialogs.showBanner(
      message,
      level: success ? BannerLevel.success : BannerLevel.error,
    );
  }

  Future<void> _launch(AppProxyEntry entry) async {
    if (_editing || _launching != null) return;
    final l10n = context.appLocalizations;
    if (entry.route == AppProxyRoute.mihomo &&
        proxyLaunchHasAuthentication(ref)) {
      _banner(l10n.codexProxyAuthenticated);
      return;
    }
    setState(() => _launching = entry.id);
    try {
      final result = await widget.launcher.launch(
        entry,
        selectTarget: _selectTarget,
        profileRoot: path.join(
          (await store.directory()).path,
          'app-proxy-browser-profiles',
        ),
        isAllowed: () => _isAllowed,
      );
      if (!mounted) return;
      final message = switch (result) {
        AppProxyLaunchResult.requested => l10n.terminalProxyRequested(
          entry.name,
        ),
        AppProxyLaunchResult.notInstalled => l10n.terminalProxyMissing(
          entry.name,
        ),
        AppProxyLaunchResult.standardUserRequired =>
          l10n.terminalProxyStandardUserRequired,
        AppProxyLaunchResult.alreadyRunning => l10n.appProxyAlreadyRunning,
        AppProxyLaunchResult.failed => l10n.terminalProxyFailed(entry.name),
        AppProxyLaunchResult.unavailable =>
          entry.route == AppProxyRoute.independent
              ? l10n.appProxyIndependentUnavailable
              : l10n.appProxyRouteUnavailable,
      };
      _banner(message, success: result == AppProxyLaunchResult.requested);
    } on Exception {
      if (mounted) _banner(l10n.terminalProxyFailed(entry.name));
    } finally {
      if (mounted) setState(() => _launching = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final apps = _apps;
    final busy = _editing || _launching != null;
    return Scaffold(
      title: l10n.appProxyTitle,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.add,
          tooltip: l10n.appProxyAdd,
          onPressed: apps == null || busy ? null : _edit,
        ),
      ],
      body: ListView(
        padding: context.listInsets.page(
          top: context.sectionsTopPadding,
          bottom: 20 + context.bottomInset,
        ),
        children: [
          if (system.isWindows && !ref.watch(safeModeProvider))
            generateSection(
              items: [
                ListItem.open(
                  leading: const GlyphIcon(AppGlyphs.settings),
                  title: Text(l10n.edgeProxyTitle),
                  widget: const PersistentEdgeProxyView(),
                ),
              ],
            ),
          generateSection(
            footer: l10n.appProxyDesc,
            items: [
              if (_loadFailed)
                ListItem(
                  title: Text(l10n.appProxyStorageError),
                  subtitle: Text(l10n.retry),
                  onTap: () {
                    setState(() => _loadFailed = false);
                    unawaited(_load());
                  },
                )
              else if (apps == null)
                ListItem(title: Text(l10n.loading))
              else if (apps.isEmpty)
                ListItem(
                  title: Text(l10n.appProxyAdd),
                  leading: const GlyphIcon(AppGlyphs.add),
                  onTap: busy ? null : _edit,
                )
              else
                for (final entry in apps)
                  ContextMenuRegion(
                    key: ValueKey(entry.id),
                    menuItems: busy
                        ? const []
                        : [
                            PopupMenuItem(
                              glyph: AppGlyphs.edit,
                              label: l10n.edit,
                              onPressed: () => _edit(entry),
                            ),
                            PopupMenuItem(
                              glyph: AppGlyphs.delete,
                              label: l10n.delete,
                              danger: true,
                              onPressed: () => _remove(entry),
                            ),
                          ],
                    child: ListItem(
                      leading: const GlyphIcon(AppGlyphs.appsList),
                      title: Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        _launching == entry.id
                            ? l10n.loading
                            : '${_routeLabel(l10n, entry.route)} · ${_modeLabel(l10n, entry.mode)}',
                      ),
                      onTap: busy ? null : () => _launch(entry),
                    ),
                  ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AppProxyForm extends StatefulWidget {
  const _AppProxyForm({this.entry});

  final AppProxyEntry? entry;

  @override
  State<_AppProxyForm> createState() => _AppProxyFormState();
}

class _AppProxyFormState extends State<_AppProxyForm> {
  late final _name = TextEditingController(text: widget.entry?.name);
  late String? _exe = widget.entry?.executable;
  late AppProxyMode _mode = widget.entry?.mode ?? AppProxyMode.environment;
  late AppProxyRoute _route = widget.entry?.route ?? AppProxyRoute.mihomo;
  bool _invalid = false;
  bool _picking = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final file = await picker.pickerFile();
      if (!mounted || file == null) return;
      final executable = file.path;
      setState(() {
        _invalid = executable == null || !AppProxyEntry.isLocalExe(executable);
        if (_invalid) return;
        _exe = executable;
        if (_name.text.isEmpty) {
          _name.text = path.windows.basenameWithoutExtension(executable!);
        }
      });
    } on Exception {
      if (mounted) setState(() => _invalid = true);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _save() {
    if (_picking) return;
    final entry = AppProxyEntry(
      id: widget.entry?.id ?? AppProxyEntry.newId(),
      name: _name.text.trim(),
      executable: _exe ?? '',
      mode: _mode,
      route: _route,
    );
    if (!entry.isValid) {
      setState(() => _invalid = true);
      return;
    }
    Navigator.of(context).pop(entry);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    return FormPage(
      title: widget.entry == null ? l10n.appProxyAdd : l10n.edit,
      onSave: _save,
      saving: _picking,
      error: _invalid ? l10n.appProxyInvalid : null,
      children: [
        generateSection(
          items: [
            FormRow(
              title: l10n.name,
              trailing: FormRowTextField(
                controller: _name,
                hintText: l10n.required,
                onChanged: (_) {
                  if (_invalid) setState(() => _invalid = false);
                },
              ),
            ),
            ListItem(
              title: Text(l10n.appProxyExecutable),
              subtitle: _exe == null
                  ? null
                  : Text(_exe!, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: _picking ? null : _choose,
            ),
            ListItem<AppProxyMode>.options(
              title: Text(l10n.mode),
              options: AppProxyMode.values,
              value: _mode,
              textBuilder: (mode) => _modeLabel(l10n, mode),
              onChanged: (value) => setState(() => _mode = value),
            ),
            ListItem<AppProxyRoute>.options(
              title: Text(l10n.appProxyRoute),
              options: AppProxyRoute.values,
              value: _route,
              textBuilder: (route) => _routeLabel(l10n, route),
              onChanged: (value) => setState(() => _route = value),
            ),
          ],
        ),
      ],
    );
  }
}
