import 'dart:math' as math;

import 'package:fl_clash/features/usage/request_usage.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

part 'usage_summary.dart';

typedef _FormatBytes = String Function(int bytes);

bool _zh(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh';

String _dimension(BuildContext context, UsageDimension dimension) {
  final zh = _zh(context);
  return switch (dimension) {
    UsageDimension.app => zh ? '应用与进程' : 'Apps & processes',
    UsageDimension.host => zh ? '主机与 IP' : 'Hosts & IPs',
    UsageDimension.exit => zh ? '出口节点' : 'Exits',
  };
}

String _label(BuildContext context, String name) =>
    name.isEmpty ? (_zh(context) ? '未知' : 'Unknown') : name;

String _date(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _rangeTitle(UsageRange range) => switch (range.period) {
  UsagePeriod.day => _date(range.first),
  UsagePeriod.week => '${_date(range.first)} – ${_date(range.last)}',
  UsagePeriod.month => _date(range.first).substring(0, 7),
};

String _barTitle(UsageRange range, int index) => range.period == UsagePeriod.day
    ? '${index.toString().padLeft(2, '0')}:00 – ${(index + 1).toString().padLeft(2, '0')}:00'
    : _date(range.dateOf(index));

TextStyle _labelStyle(BuildContext context) => AppTextStyle.footnote
    .of(context)
    .toTabular
    .copyWith(color: context.colorScheme.onSurfaceVariant);

class _UsageRowKey extends ValueKey<(UsageDimension, String)> {
  const _UsageRowKey(super.value);

  @override
  String toString() => '[usage row]';
}

/// The preview's initial fallback without a package query or an icon cache.
class _UsageAppMark extends StatelessWidget {
  const _UsageAppMark(this.name);

  final String name;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final letter = name.characters.firstOrNull?.toUpperCase() ?? '?';
    return ExcludeSemantics(
      child: Container(
        width: 32,
        height: 32,
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: colors.primaryContainer,
          borderRadius: AppRadius.md,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            letter,
            style: AppTextStyle.body
                .of(context, emphasized: true)
                .copyWith(color: colors.onPrimaryContainer),
          ),
        ),
      ),
    );
  }
}

/// Screen-local filters only. A search or date selection never alters the
/// Requests feed, the proxy-only dashboard setting, or the active core.
class UsagePanel extends StatefulWidget {
  const UsagePanel({
    super.key,
    required this.snapshot,
    required this.capacity,
    required this.today,
    required this.period,
    required this.onPeriod,
    required this.formatBytes,
    required this.controller,
    required this.padding,
  });

  final UsageSnapshot snapshot;
  final int capacity;
  final DateTime today;
  final UsagePeriod period;
  final ValueChanged<UsagePeriod> onPeriod;
  final _FormatBytes formatBytes;
  final ScrollController controller;
  final EdgeInsets padding;

  @override
  State<UsagePanel> createState() => _UsagePanelState();
}

class _UsagePanelState extends State<UsagePanel> {
  final _filters = <UsageDimension, String>{};
  final _search = TextEditingController();
  DateTime? _anchor;
  int? _selected;
  UsageDimension? _all;
  UsageReport? _cached;

  UsageRange get _range => UsageRange(widget.period, _anchor ?? widget.today);

  @override
  void didUpdateWidget(UsagePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.period != widget.period) {
      _anchor = null;
      _selected = null;
      _cached = null;
    } else if (_anchor == null &&
        UsageRange(oldWidget.period, oldWidget.today).first != _range.first) {
      _selected = null;
      _cached = null;
    }
    if (widget.snapshot != oldWidget.snapshot) {
      _cached = null;
      if (widget.snapshot.count == 0) {
        // A reset must not leave a host or process on the screen.
        _filters.clear();
        _search.clear();
        _all = null;
        _anchor = null;
        _selected = null;
      }
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _setRange(DateTime? day) {
    setState(() {
      _anchor = day;
      _selected = null;
      _cached = null;
    });
  }

  void _setSelected(int? index) {
    if (_selected == index) return;
    setState(() {
      _selected = index;
      _cached = null;
    });
  }

  void _show(UsageDimension? all) {
    if (widget.controller.hasClients) {
      widget.controller.jumpTo(0);
    }
    setState(() {
      _search.clear();
      _all = all;
      _cached = null;
    });
  }

  void _focus(UsageDimension dimension, String name) {
    _filters[dimension] = name;
    _show(null);
  }

  Widget _coverage(BuildContext context) {
    final zh = _zh(context);
    final snapshot = widget.snapshot;
    final note = zh
        ? '仅含最近 ${snapshot.count} 条请求（上限 ${widget.capacity} 条），不是完整历史。已上报流量按请求开始的本地时间分组，旧记录移出后总量可能减少。点右上角刷新。'
        : 'Recent requests only (${snapshot.count}/${widget.capacity}). Reported bytes count toward the local start time. Totals may fall as records roll off; this is not a full history. Use Refresh to update.';
    return Text(
      snapshot.skipped == 0
          ? note
          : zh
          ? '$note 已忽略 ${snapshot.skipped} 条异常计数。'
          : '$note Skipped ${snapshot.skipped} invalid counters.',
      style: _labelStyle(context),
    );
  }

  Widget _header(BuildContext context, UsageRange range, UsageReport report) {
    final zh = _zh(context);
    final now = UsageRange(widget.period, widget.today);
    final earlier = widget.snapshot.earliest?.isBefore(range.first) ?? false;
    final latest = range.first.isBefore(now.first);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: SegmentedControl<UsagePeriod>(
              segments: [
                (UsagePeriod.day, zh ? '日' : 'Day'),
                (UsagePeriod.week, zh ? '周' : 'Week'),
                (UsagePeriod.month, zh ? '月' : 'Month'),
              ],
              value: widget.period,
              onChanged: widget.onPeriod,
            ),
          ),
        ),
        if (_filters.isNotEmpty)
          generateGroup([
            for (final entry in _filters.entries)
              DecorationListItem(
                leading: entry.key == UsageDimension.app
                    ? _UsageAppMark(entry.value)
                    : null,
                title: Text(_label(context, entry.value), softWrap: true),
                subtitle: Text(_dimension(context, entry.key)),
                trailing: const GlyphIcon(Glyphs.close, size: 18),
                onPressed: () {
                  _filters.remove(entry.key);
                  _show(null);
                },
              ),
          ]),
        _UsageSummary(
          range: range,
          report: report,
          filtered: _filters.isNotEmpty,
          selected: _selected,
          onSelect: _setSelected,
          onOlder: earlier ? () => _setRange(range.older.first) : null,
          onCurrent: _anchor != null ? () => _setRange(null) : null,
          onNewer: latest
              ? () => _setRange(
                  range.newer.first == now.first ? null : range.newer.first,
                )
              : null,
          formatBytes: widget.formatBytes,
        ),
        _coverage(context),
      ],
    );
  }

  Widget _rank(
    BuildContext context,
    UsageDimension dimension,
    UsageRank row,
    int largest,
  ) {
    final title = _label(context, row.name);
    final amount = widget.formatBytes(row.sum.total);
    return DecorationListItem(
      // A refresh can reorder the ranking while a row is pressed.
      // Never transfer a pending tap to its replacement.
      key: _UsageRowKey((dimension, row.name)),
      leading: dimension == UsageDimension.app ? _UsageAppMark(row.name) : null,
      minVerticalPadding: 12,
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        spacing: 12,
        children: [
          Expanded(
            child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          Flexible(
            child: Text(
              amount,
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _labelStyle(context),
            ),
          ),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 7),
        child: ClipRSuperellipse(
          borderRadius: AppRadius.full,
          child: SizedBox(
            height: 5,
            child: ColoredBox(
              color: context.colorScheme.surfaceContainerHighest,
              child: FractionallySizedBox(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: row.sum.total / largest,
                child: ColoredBox(color: context.colorScheme.primary),
              ),
            ),
          ),
        ),
      ),
      onPressed: () => _focus(dimension, row.name),
    );
  }

  Widget _top(
    BuildContext context,
    UsageDimension dimension,
    List<UsageRank> rows,
  ) {
    const limit = 5;
    return generateSection(
      title: _dimension(context, dimension),
      items: [
        for (final row in rows.take(limit))
          _rank(context, dimension, row, rows.first.sum.total),
        if (rows.length > limit)
          DecorationListItem(
            title: Text(
              _zh(context)
                  ? '查看全部（${rows.length}）'
                  : 'View all (${rows.length})',
            ),
            trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
            onPressed: () => _show(dimension),
          ),
      ],
    );
  }

  Widget _fullList(
    BuildContext context,
    UsageRange range,
    UsageReport report,
    UsageDimension dimension,
  ) {
    final zh = _zh(context);
    final query = _search.text.trim().toLowerCase();
    final rows = report.ranking(dimension);
    final filtered = query.isEmpty
        ? rows
        : rows
              .where(
                (r) => _label(context, r.name).toLowerCase().contains(query),
              )
              .toList();
    return PrismListView(
      controller: widget.controller,
      padding: widget.padding,
      itemCount: 1 + math.max(1, filtered.length),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            spacing: 10,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DecorationListItem(
                leading: const GlyphIcon(Glyphs.chevronBack),
                title: Text(_dimension(context, dimension)),
                subtitle: Text(
                  [
                    _rangeTitle(range),
                    if (_selected != null) _barTitle(range, _selected!),
                    for (final name in _filters.values) _label(context, name),
                  ].join(' · '),
                ),
                onPressed: () => _show(null),
              ),
              // Search narrows the visible names, not the time window.
              _UsageScope(
                report: report,
                filtered: _filters.isNotEmpty,
                formatBytes: widget.formatBytes,
              ),
              _coverage(context),
              SearchField(
                controller: _search,
                hintText: zh ? '搜索排名' : 'Search rankings',
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox.shrink(),
            ],
          );
        }
        if (filtered.isEmpty) {
          return Text(zh ? '没有匹配的记录' : 'No matching records');
        }
        return _rank(
          context,
          dimension,
          filtered[index - 1],
          rows.first.sum.total,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final range = _range;
    final report = _cached ??= widget.snapshot.report(
      range,
      selected: _selected,
      filters: _filters,
    );
    if (_all case final dimension?) {
      return PopGuard(
        onPop: (_) {
          _show(null);
          return false;
        },
        child: _fullList(context, range, report, dimension),
      );
    }
    final sections = [
      for (final dimension in UsageDimension.values)
        if (!_filters.containsKey(dimension) && report.sum.total > 0)
          _top(context, dimension, report.ranking(dimension)),
    ];
    return PopGuard(
      onPop: _filters.isEmpty
          ? null
          : (_) {
              _filters.remove(_filters.keys.last);
              _show(null);
              return false;
            },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide =
              sections.length > 1 &&
              constraints.maxWidth - widget.padding.horizontal >=
                  sections.length * 286;
          final items = [
            _header(context, range, report),
            if (wide)
              Row(
                spacing: 16,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final section in sections) Expanded(child: section),
                ],
              )
            else
              ...sections,
          ];
          return PrismListView(
            controller: widget.controller,
            padding: widget.padding,
            itemCount: items.length,
            itemBuilder: (_, index) => items[index],
          );
        },
      ),
    );
  }
}
