import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/concord_features.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/config/android_core.dart';
import 'package:fl_clash/views/usage/usage.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ConcordHome extends ConsumerStatefulWidget {
  const ConcordHome({super.key, required this.startedAt});
  final int startedAt;

  @override
  ConsumerState<ConcordHome> createState() => _ConcordHomeState();
}

class _ConcordHomeState extends ConsumerState<ConcordHome> {
  int _page = 0;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final titles = [l.dashboard, l.proxies, l.tools];
    const icons = [AppGlyphs.dashboard, AppGlyphs.proxies, AppGlyphs.tools];
    final label = _page == 0 ? PageLabel.dashboard : PageLabel.proxies;
    return Surface(
      color: SurfaceLevel.page.colorOf(context.colorScheme),
      child: Column(
        children: [
          Expanded(
            child: _page == 2
                ? const ToolsView()
                : ConcordRuntimePage(
                    key: ValueKey(label),
                    startedAt: widget.startedAt,
                    page: label,
                    onBusyChanged: (busy) => setState(() => _busy = busy),
                  ),
          ),
          NavigationBar(
            destinations: [
              for (final (index, glyph) in icons.indexed)
                NavigationDestination(
                  icon: AnimatedGlyph(glyph: glyph, filled: _page == index),
                  label: titles[index],
                ),
            ],
            selectedIndex: _page,
            onDestinationSelected: (index) {
              if (_busy || _page == index) return;
              setState(() => _page = index);
            },
          ),
        ],
      ),
    );
  }
}

class ConcordRuntimePage extends StatelessWidget {
  const ConcordRuntimePage({
    super.key,
    required this.startedAt,
    required this.page,
    this.active = true,
    this.onBusyChanged,
  }) : assert(page == PageLabel.dashboard || page == PageLabel.proxies);

  final int startedAt;
  final PageLabel page;
  final bool active;
  final ValueChanged<bool>? onBusyChanged;

  @override
  Widget build(BuildContext context) {
    return _ConcordRuntimePage(
      key: ValueKey((startedAt, page)),
      startedAt: startedAt,
      page: page,
      active: active,
      onBusyChanged: onBusyChanged,
    );
  }
}

class _ConcordRuntimePage extends ConsumerStatefulWidget {
  const _ConcordRuntimePage({
    super.key,
    required this.startedAt,
    required this.page,
    this.active = true,
    this.onBusyChanged,
  });

  final int startedAt;
  final PageLabel page;
  final bool active;
  final ValueChanged<bool>? onBusyChanged;

  @override
  ConsumerState<_ConcordRuntimePage> createState() =>
      _ConcordRuntimePageState();
}

class _ConcordRuntimePageState extends ConsumerState<_ConcordRuntimePage>
    with WidgetsBindingObserver {
  final _service = Service();
  bool get _isDashboard => widget.page == PageLabel.dashboard;
  int _revision = 0;
  bool _busy = false;
  bool _failed = false;
  Map<String, dynamic>? _data;
  Timer? _timer;

  bool get _current {
    final owner = _service.nativeStatus.value;
    return mounted &&
        owner?.engine == 'concord' &&
        owner?.startedAt == widget.startedAt &&
        owner?.state == 'STARTED' &&
        !_service.nativeStatusUnavailable.value;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.active) unawaited(_refresh());
  }

  @override
  void didUpdateWidget(_ConcordRuntimePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    if (!widget.active) {
      _timer?.cancel();
      if (!_busy) _revision++;
    } else if (!_busy) {
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _timer?.cancel();
    _revision++;
    if (state == AppLifecycleState.resumed && widget.active && !_busy) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    _timer?.cancel();
    final revision = ++_revision;
    if (!_current) return;
    try {
      final snapshot = await (!_isDashboard
          ? _service.getNativeSnapshot()
          : _service.getNativeStatusSnapshot());
      if (!_current || revision != _revision) return;
      setState(() {
        _data = snapshot;
        _failed = false;
      });
    } catch (_) {
      if (_current && revision == _revision) setState(() => _failed = true);
    }
    if (_current &&
        revision == _revision &&
        widget.active &&
        _isDashboard &&
        !_failed) {
      _timer = Timer(const Duration(seconds: 1), _refresh);
    }
  }

  Future<void> _perform(Future<void> Function() operation) async {
    if (!_current || _busy) return;
    setState(() => _busy = true);
    widget.onBusyChanged?.call(true);
    _timer?.cancel();
    _revision++;
    try {
      await operation();
    } catch (_) {
      if (mounted) dialogs.showBanner(context.appLocalizations.engineUpdated);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        widget.onBusyChanged?.call(false);
      }
      if (_current && widget.active && _isDashboard) unawaited(_refresh());
    }
  }

  Future<void> _select(String group, String tag) async {
    final generation = _data?['generation'] as int;
    await _service.selectNativeOutbound(group, tag, generation: generation);
    if (!_current) return;
    await _refresh();
    if (!_current ||
        _failed ||
        generation != _data?['generation'] ||
        !_groups.any(
          (entry) => entry['name'] == group && entry['now'] == tag,
        )) {
      throw StateError('Selection not confirmed');
    }
    final id = _data?['profileId'];
    if (id != null && id == ref.read(currentProfileProvider)?.id) {
      ref
          .read(profilesActionProvider.notifier)
          .updateCurrentSelectedMap(group, tag);
    }
  }

  Future<void> _stop() async {
    try {
      await ref
          .read(concordUsageProvider)
          ?.collect()
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      commonPrint.log('Usage flush failed at disconnect');
    }
    if (_current && !await _service.stopNativeCore()) {
      throw StateError('VPN not stopped');
    }
  }

  Iterable<Map> get _groups => (_data?['groups'] as List? ?? const [])
      .whereType<Map>()
      .where((g) => g['hidden'] != true && g['name'] is String);

  String _rate(Object? value) {
    if (value is! num) return '—';
    if (value < 1024) return '$value B/s';
    if (value < 1048576) return '${(value / 1024).toStringAsFixed(1)} KiB/s';
    return '${(value / 1048576).toStringAsFixed(2)} MiB/s';
  }

  Widget _body(BuildContext context, String title) {
    final l = context.appLocalizations;
    final current = ref.watch(currentProfileProvider);
    final same = current != null && current.id == _data?['profileId'];
    final groups = _groups.toList(growable: false);
    return BaseScaffold(
      title: title,
      body: ListView(
        padding: context.listInsets.page().copyWith(
          top: context.sectionsTopPadding,
          bottom: context.bottomInset + 20,
        ),
        children: [
          if (_failed)
            ListItem(
              title: Text(l.retry),
              leading: const GlyphIcon(AppGlyphs.refresh),
              onTap: _refresh,
            ),
          if (_isDashboard) ...[
            generateSection(
              items: [
                ListItem.open(
                  leading: const GlyphIcon(AppGlyphs.cpu),
                  title: Text(
                    'Concord',
                    style: AppTextStyle.title2.of(context, emphasized: true),
                  ),
                  subtitle: Text(same ? current.realLabel : l.running),
                  builder: (_) => const AndroidCoreView(readOnly: false),
                ),
                ListItem(
                  title: Text(
                    "↓ ${_rate(_data?['download'])}    ↑ ${_rate(_data?['upload'])}",
                  ),
                  subtitle: Text(l.networkSpeed),
                ),
                ListItem(
                  title: Text(l.engineDisconnect),
                  leading: GlyphIcon(AppGlyphs.playPause(1)),
                  onTap: _busy ? null : () => _perform(_stop),
                ),
              ],
            ),
            generateSection(
              items: [
                ListItem.open(
                  leading: const GlyphIcon(AppGlyphs.dataUsage),
                  title: Text(l.trafficUsage),
                  builder: (_) => const UsageView(),
                ),
              ],
            ),
          ] else if (!_failed) ...[
            if (_data == null)
              ListItem(title: Text(l.engineReading))
            else if (groups.isEmpty)
              ListItem(title: Text(l.proxyGroupEmpty))
            else
              generateSection(
                items: [
                  for (final group in groups)
                    if (group['type'].toString().toLowerCase() == 'selector' &&
                        group['all'] is List &&
                        group['now'] is String &&
                        (group['all'] as List).contains(group['now']))
                      ListItem<String>.options(
                        title: Text(group['name'] as String),
                        options: (group['all'] as List)
                            .whereType<String>()
                            .toList(),
                        value: group['now'] as String,
                        textBuilder: (value) => value,
                        onChanged: (value) => _perform(
                          () => _select(group['name'] as String, value),
                        ),
                      )
                    else
                      ListItem(
                        title: Text(group['name'] as String),
                        subtitle: Text(group['now']?.toString() ?? '—'),
                      ),
                ],
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    return _body(context, _isDashboard ? l.dashboard : l.proxies);
  }
}
