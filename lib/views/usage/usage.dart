import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/features/usage/usage_period.dart';
import 'package:fl_clash/features/usage/usage_session.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

import 'recent_usage.dart' show recentUsageTitle;
import 'usage_history.dart';

bool _zh(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh';

String _title(BuildContext context) =>
    _zh(context) ? '流量统计' : 'Traffic statistics';

class UsageEntry extends StatelessWidget {
  const UsageEntry({super.key, required this.builder});

  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) => ListItem.open(
    key: const ValueKey('usage-entry'),
    leading: const GlyphIcon(AppGlyphs.dataUsage),
    title: Text(_title(context)),
    builder: builder,
  );
}

String _two(int n) => n.toString().padLeft(2, '0');
String _date(DateTime date) =>
    '${date.year}-${_two(date.month)}-${_two(date.day)}';

String _duration(Duration time) => time.inSeconds < 1
    ? '< 1 s'
    : '${_two(time.inHours)}:${_two(time.inMinutes % 60)}:${_two(time.inSeconds % 60)}';

String _periodTitle(UsageRange range) => switch (range.period) {
  UsagePeriod.day => _date(range.first),
  UsagePeriod.week => '${_date(range.first)} – ${_date(range.last)}',
  UsagePeriod.month => '${range.first.year}-${_two(range.first.month)}',
};

String _barName(UsageRange range, int index) => range.period == UsagePeriod.day
    ? '${_two(index)}:00 – ${_two(index)}:59'
    : _date(range.dateOfBar(index));

class UsageView extends StatefulWidget {
  const UsageView({super.key, required this.session, this.recentBuilder});

  final UsageSession session;
  final WidgetBuilder? recentBuilder;

  @override
  State<UsageView> createState() => _UsageViewState();
}

class _UsageViewState extends State<UsageView> {
  late final ScrollController _controller;
  Timer? _refresh;
  UsagePeriod _period = UsagePeriod.day;
  int _offset = 0;
  int? _selection;
  late int _today;

  @override
  void initState() {
    super.initState();
    _controller = sheetScrollController(context);
    _today = usageDay(widget.session.now);
    widget.session.addListener(_update);
    _scheduleRefresh();
  }

  // Refresh once when the last sample becomes stale, then at local midnight.
  // Neither case requests counters. There is no timer while disabled.
  void _scheduleRefresh() {
    _refresh?.cancel();
    if (!widget.session.enabled) return;
    final now = widget.session.now;
    final nextDay = DateTime(now.year, now.month, now.day + 1);
    final delay = widget.session.receiving
        ? const Duration(seconds: 4)
        : nextDay.difference(now);
    _refresh = Timer(delay, _update);
  }

  @override
  void didUpdateWidget(covariant UsageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.removeListener(_update);
      widget.session.addListener(_update);
      _scheduleRefresh();
      _offset = 0;
      _selection = null;
    }
  }

  @override
  void dispose() {
    _refresh?.cancel();
    widget.session.removeListener(_update);
    _controller.dispose();
    super.dispose();
  }

  void _update() {
    _scheduleRefresh();
    setState(() {
      final day = usageDay(widget.session.now);
      if (day != _today || !widget.session.enabled) {
        _today = day;
        _offset = 0;
        _selection = null;
      }
    });
  }

  void _show(UsagePeriod period, int offset) {
    setState(() {
      _period = period;
      _offset = offset;
      _selection = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final zh = _zh(context);
    final session = widget.session;
    final range = UsageRange(_period, _offset, session.now);
    final bars = session.bars(range);
    final index = _selection;
    final selected =
        index != null && index < bars.length && _today == usageDay(session.now)
        ? index
        : null;
    final amount = selected == null ? usageSum(bars) : bars[selected];
    final scope = session.onlyProxy
        ? (zh ? '仅代理' : 'Proxy only')
        : (zh ? '全部转发流量' : 'All forwarded traffic');
    final label = zh ? '本次运行统计' : 'Count this session';
    final note = switch ((
      session.enabled,
      session.scopeChanged,
      session.receiving,
    )) {
      (false, _, _) => zh ? '统计未开启' : 'Statistics off',
      (_, true, _) =>
        zh
            ? '统计范围已改变，已暂停。恢复原设置或关闭后重新开启。'
            : 'Scope changed. Restore the setting or switch off and on again.',
      (_, _, false) =>
        zh
            ? '等待前台 Mihomo 计数，暂停期间不计入。'
            : 'Waiting for foreground Mihomo counters. Pauses are excluded.',
      _ => zh ? '正在统计' : 'Counting observed intervals',
    };
    final colors = context.colorScheme;
    final caption = AppTextStyle.footnote
        .of(context)
        .copyWith(color: colors.onSurfaceVariant);
    return Scaffold(
      title: _title(context),
      body: Builder(
        builder: (context) => PrismListView(
          controller: _controller,
          padding: context.listInsets.page(
            top: context.sectionsTopPadding + 10,
            bottom: 20 + context.bottomInset,
          ),
          itemCount: 1,
          itemBuilder: (_, _) => Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 780),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  _Panel(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              style: AppTextStyle.headline.of(context),
                            ),
                          ),
                          Switch(
                            key: const ValueKey('usage-toggle'),
                            semanticLabel: label,
                            value: session.enabled,
                            onChanged: session.setEnabled,
                          ),
                        ],
                      ),
                      Text(
                        'Mihomo · $scope',
                        style: AppTextStyle.callout.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      Text(
                        note,
                        style: AppTextStyle.subheadline
                            .of(context)
                            .copyWith(color: colors.primary),
                      ),
                      Text(
                        zh
                            ? '只统计前台的 Mihomo 流量，其他内核不计入。不记录应用、域名或节点。仅在内存保留最多 62 天，关闭统计或退出应用即清空。'
                            : 'Foreground Mihomo only. Other cores are excluded. No apps, domains or nodes recorded. Held in memory for up to 62 days; cleared on switch-off or app exit.',
                        style: caption,
                      ),
                    ],
                  ),
                  if (session.history case final history?)
                    UsageHistoryEntry(history: history),
                  if (widget.recentBuilder case final recent?)
                    ListItem.open(
                      key: const ValueKey('recent-usage-entry'),
                      leading: const GlyphIcon(AppGlyphs.dataUsage),
                      title: Text(recentUsageTitle(context)),
                      builder: recent,
                    ),
                  _Periods(
                    value: _period,
                    onChanged: (period) => _show(period, 0),
                  ),
                  _Panel(
                    children: [
                      Row(
                        key: ValueKey((_period, _offset)),
                        children: [
                          IconButton(
                            key: const ValueKey('usage-prev'),
                            tooltip: zh ? '上一周期' : 'Previous period',
                            onPressed: session.hasEarlier(range)
                                ? () => _show(_period, _offset + 1)
                                : null,
                            icon: const GlyphIcon(AppGlyphs.chevronBack),
                          ),
                          Expanded(
                            child: Text(
                              _periodTitle(range),
                              style: AppTextStyle.subheadline.of(
                                context,
                                emphasized: true,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('usage-next'),
                            tooltip: zh ? '下一周期' : 'Next period',
                            onPressed: _offset > 0
                                ? () => _show(_period, _offset - 1)
                                : null,
                            icon: const GlyphIcon(AppGlyphs.chevronForward),
                          ),
                        ],
                      ),
                      if (selected != null)
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(_barName(range, selected), style: caption),
                            TextButton(
                              onPressed: () =>
                                  setState(() => _selection = null),
                              child: Text(zh ? '查看整期' : 'Whole period'),
                            ),
                          ],
                        ),
                      if (amount == null)
                        Text(
                          zh ? '暂无有效区间' : 'No measured intervals',
                          style: AppTextStyle.title3.of(
                            context,
                            emphasized: true,
                          ),
                        )
                      else ...[
                        Text(
                          formatUsageBytes(amount.up + amount.down),
                          key: const ValueKey('usage-total'),
                          style: AppTextStyle.title1.of(
                            context,
                            emphasized: true,
                          ),
                        ),
                        Wrap(
                          spacing: 18,
                          runSpacing: 4,
                          children: [
                            _Legend(
                              color: colors.primary,
                              text:
                                  '${zh ? "下载" : "Down"}  ${formatUsageBytes(amount.down)}',
                            ),
                            _Legend(
                              color: colors.tertiary,
                              text:
                                  '${zh ? "上传" : "Up"}  ${formatUsageBytes(amount.up)}',
                            ),
                          ],
                        ),
                        Text(
                          '${zh ? "有效覆盖" : "Observed"}  ${_duration(amount.covered)}',
                          style: caption,
                        ),
                      ],
                      _Bars(
                        range: range,
                        bars: bars,
                        selected: selected,
                        onSelect: (index) => setState(
                          () => _selection = selected == index ? null : index,
                        ),
                      ),
                      Text(
                        zh
                            ? '点柱形查看明细。灰线代表未观测，断档不补算；统计值不是整期账单。'
                            : 'Tap a bar for details. Gray marks mean no observation. Gaps are not estimated; these are not billing totals.',
                        style: caption,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Periods extends StatelessWidget {
  const _Periods({required this.value, required this.onChanged});
  final UsagePeriod value;
  final ValueChanged<UsagePeriod> onChanged;

  @override
  Widget build(BuildContext context) {
    final zh = _zh(context);
    final segments = [
      (UsagePeriod.day, zh ? '日' : 'Day'),
      (UsagePeriod.week, zh ? '周' : 'Week'),
      (UsagePeriod.month, zh ? '月' : 'Month'),
    ];
    final scale = MediaQuery.textScalerOf(context).scale(15);
    return LayoutBuilder(
      builder: (context, size) {
        if (scale > 29 || (!zh && size.maxWidth < 12 * scale + 60)) {
          return Wrap(
            spacing: 6,
            alignment: WrapAlignment.center,
            children: [
              for (final (period, name) in segments)
                Semantics(
                  selected: value == period,
                  child: value == period
                      ? FilledButton(
                          onPressed: () => onChanged(period),
                          child: Text(name),
                        )
                      : TextButton(
                          onPressed: () => onChanged(period),
                          child: Text(name),
                        ),
                ),
            ],
          );
        }
        return ConnectedButtonBar<UsagePeriod>(
          segments: segments,
          value: value,
          onChanged: onChanged,
        );
      },
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(
      shape: AppShape.lg,
      color: SurfaceLevel.card.colorOf(context.colorScheme),
    ),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        spacing: 8,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.text});
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      DecoratedBox(
        decoration: ShapeDecoration(color: color, shape: AppShape.circle),
        child: const SizedBox.square(dimension: 9),
      ),
      Flexible(child: Text(text, style: AppTextStyle.callout.of(context))),
    ],
  );
}

class _Bars extends StatelessWidget {
  const _Bars({
    required this.range,
    required this.bars,
    required this.selected,
    required this.onSelect,
  });
  final UsageRange range;
  final List<UsageAmount?> bars;
  final int? selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final maxBytes = bars.nonNulls.fold(
      1,
      (m, bar) => math.max(m, bar.up + bar.down),
    );
    final colors = context.colorScheme;
    final caption = AppTextStyle.caption1
        .of(context)
        .copyWith(color: colors.onSurfaceVariant);
    String tick(int index) => range.period == UsagePeriod.day
        ? '${_two(index)}:00'
        : '${range.dateOfBar(index).month}/${range.dateOfBar(index).day}';
    return Column(
      spacing: 5,
      children: [
        SizedBox(
          height: 116,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, value) in bars.indexed)
                Expanded(
                  child: Semantics(
                    label: _barName(range, index),
                    value: value == null
                        ? (_zh(context) ? '未观测' : 'Not observed')
                        : formatUsageBytes(value.up + value.down),
                    button: true,
                    selected: index == selected,
                    child: GestureDetector(
                      key: ValueKey('usage-bar-$index'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onSelect(index),
                      child: ColoredBox(
                        color: selected == index
                            ? colors.primaryContainer
                            : const Color(0x00000000),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 1,
                            vertical: 4,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              if (value == null || value.up + value.down == 0)
                                ColoredBox(
                                  color: value == null
                                      ? colors.outlineVariant
                                      : colors.primary,
                                  child: const SizedBox(height: 2),
                                )
                              else ...[
                                ColoredBox(
                                  color: colors.tertiary,
                                  child: SizedBox(
                                    height: 108 * value.up / maxBytes,
                                  ),
                                ),
                                ColoredBox(
                                  color: colors.primary,
                                  child: SizedBox(
                                    height: 108 * value.down / maxBytes,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(tick(0), style: caption),
            Text(tick(bars.length - 1), style: caption),
          ],
        ),
      ],
    );
  }
}
