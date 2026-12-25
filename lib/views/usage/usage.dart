import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/start_policy.dart';
import 'package:fl_clash/core/usage_recording_port.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/usage_period.dart';
import 'package:fl_clash/models/usage_history.dart';
import 'package:fl_clash/plugins/app_icon.dart';
import 'package:fl_clash/providers/usage_recorder.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/usage.dart';
import 'package:fl_clash/providers/usage_history.dart';
import 'package:fl_clash/providers/usage_availability.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'usage_all.dart';
import 'usage_detail.dart';
import 'usage_summary.dart';

const _dimensions = [
  UsageDimension.app,
  UsageDimension.domain,
  UsageDimension.node,
];

typedef _Shown = ({
  UsageRange range,
  int? selected,
  int from,
  int to,
  List<UsageHistoryTotals> bars,
  List<UsageTop> tops,
});

class UsageView extends ConsumerStatefulWidget {
  const UsageView({super.key});

  @override
  ConsumerState<UsageView> createState() => _UsageViewState();
}

class _UsageViewState extends ConsumerState<UsageView>
    with WidgetsBindingObserver, ActivePollingMixin<UsageView> {
  static const _columnsFrom = 840.0;
  static const _periodsWidth = 300.0;

  late final ScrollController _controller;
  late var _period = ref.read(appSettingProvider).usagePeriod;
  var _offset = 0;
  var _today = _currentDay();
  int? _selected;
  _Shown? _shown;

  static DateTime _currentDay() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  @override
  Duration get pollInterval => const Duration(minutes: 1);

  bool _busy = false;
  bool _showLiveDisplay = false;
  (bool, bool)? _lastRecorderState;

  @override
  void didStartPolling() {
    final recorder = ref.read(usageRecorderProvider);
    if (recorder?.active != true ||
        ref.read(usageRuntimeProvider).availability !=
            UsageAvailability.available) {
      return;
    }
    unawaited(
      recorder!.collect().catchError((Object _) {
        if (mounted && identical(recorder, ref.read(usageRecorderProvider))) {
          dialogs.showBanner(context.appLocalizations.error);
        }
      }),
    );
  }

  Future<void> _setRecording(bool enable, UsageRecorderPort? expected) async {
    final recorder = ref.read(usageRecorderProvider);
    if (_busy ||
        recorder == null ||
        !identical(recorder, expected) ||
        recorder.active == enable ||
        ref.read(usageRuntimeProvider).availability !=
            UsageAvailability.available) {
      return;
    }
    setState(() => _busy = true);
    try {
      if (enable) {
        await recorder.start();
      } else {
        await recorder.stop();
      }
    } catch (_) {
      if (mounted) dialogs.showBanner(context.appLocalizations.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _canClear =>
      !_busy &&
      ref.read(usageRecorderProvider)?.active != true &&
      switch (ref.read(usageRuntimeProvider).availability) {
        UsageAvailability.available ||
        UsageAvailability.disconnected ||
        UsageAvailability.unsupported => true,
        _ => false,
      };

  Future<void> _clear() async {
    final l = context.appLocalizations;
    if (!_canClear) return;
    final expectedRuntime = ref.read(usageRuntimeProvider);
    final expectedPort = ref.read(usageRecorderProvider);
    final confirmed = await dialogs.showMessage(
      context: context,
      title: l.clearAll,
      message: TextSpan(text: l.deleteTip(l.trafficUsage)),
    );
    if (confirmed != true ||
        !mounted ||
        !_canClear ||
        expectedRuntime != ref.read(usageRuntimeProvider) ||
        !identical(expectedPort, ref.read(usageRecorderProvider))) {
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(usageClearHistoryProvider)();
    } catch (_) {
      if (mounted) dialogs.showBanner(l.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Future<void> poll(PollGuard isCurrent) async {
    final recorder = ref.read(usageRecorderProvider);
    final state = (recorder?.active == true, recorder?.failed == true);
    if (!isCurrent()) return;
    if (_currentDay() != _today || state != _lastRecorderState) {
      setState(() {
        if (_currentDay() != _today) {
          _today = _currentDay();
          _selected = null;
        }
        _lastRecorderState = state;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    // No design library is imported to load these.
    unawaited(initializeDateFormatting());
    _controller = sheetScrollController(context);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _show(UsagePeriod period, int offset) {
    setState(() {
      _period = period;
      _offset = offset;
      _selected = null;
    });
  }

  /// The last period read in full, so a switch never empties the page.
  _Shown? _read() {
    final range = UsageRange(_period, _offset, _today);
    // An hour has only its total stored, so the rankings stay on its day.
    final day = _period == UsagePeriod.day || _selected == null
        ? null
        : usageDay(range.dateOfBar(_selected!));
    final from = day ?? range.from;
    final to = day ?? range.to;
    final bars = ref.watch(usageHistoryBarsProvider(range)).value;
    final tops = [
      for (final dimension in _dimensions)
        ref.watch(usageTopProvider(dimension, from, to)),
    ];
    if (bars != null && tops.every((top) => top.hasValue || top.hasError)) {
      _shown = (
        range: range,
        selected: _selected,
        from: from,
        to: to,
        bars: bars,
        tops: [
          for (final top in tops)
            top.value ?? (rows: const <UsageRank>[], count: 0),
        ],
      );
    }
    return _shown;
  }

  List<Widget> _items(
    _Shown shown, {
    required bool recording,
    required bool wide,
    required UsageRuntime runtime,
    required UsageRecorderPort? recorder,
  }) {
    final l = context.appLocalizations;
    final (:range, :selected, :from, :to, :bars, :tops) = shown;
    final hour = range.period == UsagePeriod.day && selected != null;
    final note = hour ? l.usageAllDay(usageRangeTitle(context, range)) : null;
    final scope =
        note ??
        (selected == null
            ? usageRangeTitle(context, range)
            : usageBarName(context, range, selected));
    final periods = SegmentedControl<UsagePeriod>(
      segments: [
        (UsagePeriod.day, l.usageDay),
        (UsagePeriod.week, l.usageWeek),
        (UsagePeriod.month, l.usageMonth),
      ],
      value: _period,
      onChanged: (period) {
        _show(period, 0);
        ref
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(usagePeriod: period));
      },
    );
    final rankingHistory = hour || selected == null
        ? historySumOf(bars)
        : bars[selected];
    final sections = [
      for (final (index, dimension) in _dimensions.indexed)
        _Ranking(
          dimension: dimension,
          top: tops[index],
          note: note,
          scope: scope,
          range: range,
          from: from,
          to: to,
        ),
    ];
    return [
      if (!recording) ...[
        _OffNotice(
          runtime: runtime,
          busy: _busy,
          onEnable: () => _setRecording(true, recorder),
        ),
        const SizedBox(height: 12),
      ],
      if (recording && recorder?.failed == true)
        generateGroup([
          DecorationListItem(
            title: Text(l.error),
            subtitle: Text(l.serviceUnavailable),
          ),
        ]),
      if (wide)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SizedBox(width: _periodsWidth, child: periods),
        )
      else
        periods,
      const SizedBox(height: 12),
      UsageSummary(
        range: range,
        bars: bars.map(classifiedUsage).toList(),
        history: bars,
        selected: selected,
        wide: wide,
        onSelect: (index) {
          if (range == UsageRange(_period, _offset, _today)) {
            setState(() => _selected = index);
          }
        },
        onOlder: () => _show(_period, _offset + 1),
        onNewer: _offset == 0 ? null : () => _show(_period, _offset - 1),
      ),
      if (rankingHistory.unclassified != 0)
        ListFooter(
          text:
              '${l.usageApps} / ${l.usageDomains} / ${l.usageNodes}: '
              '${l.unknown} · ${dashboardTraffic(rankingHistory.unclassified)}',
        ),
      if (wide)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [for (final section in sections) Expanded(child: section)],
        )
      else
        ...sections,
      generateSection(
        last: true,
        items: [
          if (recording)
            ListItem(
              title: Text(l.turnOff),
              subtitle: Text(l.usageOffNotice),
              onTap: _busy ? null : () => _setRecording(false, recorder),
            )
          else
            ListItem(title: Text(l.clearAll), onTap: _canClear ? _clear : null),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final shown = _read();
    final recorder = ref.watch(usageRecorderProvider);
    final runtime = ref.watch(usageRuntimeProvider);
    _lastRecorderState = (recorder?.active == true, recorder?.failed == true);
    final recording =
        runtime.availability == UsageAvailability.available &&
        recorder?.active == true;
    final notice = _usageNotice(context, runtime, _busy);
    final history = recording ? null : ref.watch(usageHistoryRecordedProvider);
    final recorded = history == null || history.hasError ? true : history.value;
    final loading = recorded == null || (recorded && shown == null);
    return Scaffold(
      title: l.trafficUsage,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.sliders,
          tooltip: 'Mihomo · ${l.liveStatus}',
          isSelected: _showLiveDisplay,
          onPressed: () => setState(() => _showLiveDisplay = !_showLiveDisplay),
        ),
      ],
      header: _showLiveDisplay
          ? Padding(
              padding: context.listInsets.page(top: 8, bottom: 8),
              child: generateSection(
                title: 'Mihomo · ${l.liveStatus}',
                items: [
                  ConfigToggleItem(
                    title: (l) => l.onlyStatisticsProxy,
                    selector: appSettingProvider.select(
                      (state) => state.onlyStatisticsProxy,
                    ),
                    onChanged: (ref, value) => ref
                        .read(appSettingProvider.notifier)
                        .update(
                          (state) => state.copyWith(onlyStatisticsProxy: value),
                        ),
                  ),
                ],
                footer: l.usageLiveMihomoDesc,
                last: true,
              ),
            )
          : null,
      isLoading: loading,
      body: loading
          ? const SizedBox.expand()
          : !recorded
          ? NullStatus(
              label: notice.title,
              description: notice.description,
              illustration: NullStatusIllustration.usage,
              action: !notice.canEnable
                  ? null
                  : TonalButton(
                      size: TonalButtonSize.bar,
                      label: l.turnOn,
                      onPressed: _busy
                          ? null
                          : () => _setRecording(true, recorder),
                    ),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final items = _items(
                  shown!,
                  recording: recording,
                  wide: constraints.maxWidth >= _columnsFrom,
                  runtime: runtime,
                  recorder: recorder,
                );
                final padding = context.listInsets.page(
                  top: context.contentTopPadding,
                  bottom: 20 + context.bottomInset,
                );
                return ArrivalCacheExtentBuilder(
                  builder: (cacheExtent) => PrismListView(
                    controller: _controller,
                    scrollCacheExtent: cacheExtent,
                    itemCount: items.length,
                    itemBuilder: (_, index) => items[index],
                    padding: padding,
                  ),
                );
              },
            ),
    );
  }
}

typedef _UsageNotice = ({String title, String description, bool canEnable});

_UsageNotice _usageNotice(
  BuildContext context,
  UsageRuntime runtime,
  bool busy,
) {
  final l = context.appLocalizations;
  final available = runtime.availability == UsageAvailability.available;
  final status = switch (runtime.availability) {
    UsageAvailability.available =>
      busy
          ? l.loading
          : runtime.active == 'Concord'
          ? l.usageOffDesc
          : '${l.local} · ${l.total}: ${l.upload} / ${l.download}\n'
                '${l.usageApps} / ${l.usageDomains} / ${l.usageNodes}: ${l.unknown}',
    UsageAvailability.disconnected => l.disconnected,
    UsageAvailability.changing => l.connecting,
    UsageAvailability.unsupported => l.serviceUnavailable,
    UsageAvailability.unknown => l.serviceUnavailable,
  };
  final description = [
    status,
    if (!available) l.usageOffNotice,
    if (runtime.active != null &&
        runtime.availability != UsageAvailability.unknown)
      '${l.core}: ${runtime.active}',
    '${l.startupEngine}: ${runtime.selected.label(l)}',
  ].join('\n');
  return (
    title: available ? l.usageOff : l.usageNotRecording,
    description: description,
    canEnable: available,
  );
}

class _OffNotice extends StatelessWidget {
  const _OffNotice({
    required this.runtime,
    required this.busy,
    required this.onEnable,
  });

  final UsageRuntime runtime;
  final bool busy;
  final VoidCallback onEnable;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final notice = _usageNotice(context, runtime, busy);
    return generateGroup([
      DecorationListItem(
        title: Text(notice.title),
        subtitle: Text(notice.description),
        trailing: notice.canEnable
            ? TonalButton(label: l.turnOn, onPressed: busy ? null : onEnable)
            : null,
      ),
    ]);
  }
}

class _Ranking extends StatelessWidget {
  const _Ranking({
    required this.dimension,
    required this.top,
    required this.note,
    required this.scope,
    required this.range,
    required this.from,
    required this.to,
  });

  final UsageDimension dimension;
  final UsageTop top;
  final String? note;
  final String scope;
  final UsageRange range;
  final int from;
  final int to;

  @override
  Widget build(BuildContext context) {
    final rows = top.rows;
    if (rows.isEmpty) {
      return const SizedBox.shrink();
    }
    final largest = usageLargest(rows);
    final note = this.note;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListHeader(
          title: usageDimensionTitle(context, dimension),
          trailing: note == null
              ? null
              : Text(note, style: context.listCaptionStyle),
        ),
        generateGroup([
          for (final row in rows)
            MemoBuilder(
              inputs: [dimension, row, largest, scope, range, from, to],
              builder: (context) => UsageRankRow(
                dimension: dimension,
                rank: row,
                largest: largest,
                onTap: () => showUsageDetail(
                  context,
                  dimension: dimension,
                  name: row.name,
                  scope: scope,
                  range: range,
                  from: from,
                  to: to,
                ),
              ),
            ),
          if (top.count > rows.length) _buildAll(context),
        ]),
      ],
    );
  }

  Widget _buildAll(BuildContext context) {
    final l = context.appLocalizations;
    return DecorationListItem(
      title: Text(switch (dimension) {
        UsageDimension.app => l.usageAllApps,
        UsageDimension.domain || UsageDimension.host => l.usageAllDomains,
        UsageDimension.node => l.usageAllNodes,
      }),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Text('${top.count}', style: context.listValueStyle.toTabular),
          GlyphIcon(
            AppGlyphs.chevronForward,
            size: 16,
            color: context.colorScheme.onSurfaceVariant,
          ),
        ],
      ),
      onPressed: () => BaseNavigator.push(
        context,
        UsageAllView(
          dimension: dimension,
          scope: scope,
          range: range,
          from: from,
          to: to,
        ),
      ),
    );
  }
}

int usageLargest(List<UsageRank> rows) => rows.fold(
  1,
  (value, row) => value > row.up + row.down ? value : row.up + row.down,
);

String usageItemName(
  BuildContext context,
  WidgetRef ref,
  UsageDimension dimension,
  String name,
) {
  return usageShownName(
    context.appLocalizations,
    dimension,
    name,
    label: dimension == UsageDimension.app && name.isNotEmpty
        ? ref.watch(appLabelProvider(name)).value
        : null,
  );
}

class UsageRankRow extends ConsumerWidget {
  const UsageRankRow({
    super.key,
    required this.dimension,
    required this.rank,
    required this.largest,
    this.onTap,
  });

  final UsageDimension dimension;
  final UsageRank rank;
  final int largest;
  final VoidCallback? onTap;

  static const _verticalPadding = 11.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final total = rank.up + rank.down;
    final name = usageItemName(context, ref, dimension, rank.name);
    // The names folded together have no one item to open.
    final folded = rank.name.isEmpty && dimension != UsageDimension.app;
    final mark = dimension == UsageDimension.app
        ? UsageAppMark(name: rank.name, shown: name)
        : null;
    return DecorationListItem(
      minVerticalPadding: _verticalPadding,
      minHeight: mark == null
          ? null
          : math.max(
              context.listRowHeight,
              mark.visibleSize(context) + 2 * _verticalPadding,
            ),
      leading: mark,
      onPressed: folded ? null : onTap,
      title: Row(
        spacing: 12,
        children: [
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: folded
                  ? TextStyle(color: context.colorScheme.onSurfaceVariant)
                  : null,
            ),
          ),
          Text(
            dashboardTraffic(total),
            style: context.listValueStyle.toTabular,
          ),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 7),
        child: ClipRSuperellipse(
          borderRadius: AppRadius.full,
          child: SizedBox(
            height: 4,
            child: ColoredBox(
              color: SurfaceLevel.inset.colorOf(context.colorScheme),
              child: FractionallySizedBox(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: (total / largest).clamp(0.02, 1),
                child: ColoredBox(color: context.colorScheme.primary),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class UsageAppMark extends StatelessWidget implements ListLeadingSpace {
  const UsageAppMark({
    super.key,
    required this.name,
    required this.shown,
    this.size = 40,
  });

  final String name;
  final String shown;
  final double size;

  @override
  ListLeadingFit leadingFitIn(BuildContext context) =>
      ListLeadingFit.ink(appIconMarginOf(size));

  /// What the icon draws of its [size], without the margin it declares.
  double visibleSize(BuildContext context) =>
      size - 2 * leadingFitIn(context).ink;

  @override
  Widget build(BuildContext context) {
    return OwnPackageIcon(
      packageName: name,
      size: size,
      builder: (context, icon) => SizedBox.square(
        dimension: size,
        child:
            icon ??
            Center(
              child: InsetWell(
                size: appIconBodyOf(size),
                label: shown.characters.first.toUpperCase(),
                style: AppTextStyle.body.of(context, emphasized: true),
              ),
            ),
      ),
    );
  }
}
