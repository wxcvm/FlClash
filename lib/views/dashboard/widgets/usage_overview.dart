import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/usage/usage_period.dart';
import 'package:fl_clash/features/usage/usage_session.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

import 'card.dart';

// Adapts the today / seven-day overview of concord-net/FlClash 86051228
// (GPL-3.0) to FIC's opt-in foreground session rather than a usage database.
class UsageOverviewCard extends StatefulWidget {
  const UsageOverviewCard({
    super.key,
    required this.session,
    required this.onOpen,
  });

  final UsageSession session;
  final VoidCallback onOpen;

  @override
  State<UsageOverviewCard> createState() => _UsageOverviewCardState();
}

class _UsageOverviewCardState extends State<UsageOverviewCard> {
  Timer? _midnight;
  DateTime? _scheduledDay;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_refresh);
    _scheduleMidnight();
  }

  @override
  void didUpdateWidget(covariant UsageOverviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == widget.session) return;
    oldWidget.session.removeListener(_refresh);
    _scheduledDay = null;
    widget.session.addListener(_refresh);
    _scheduleMidnight();
  }

  void _scheduleMidnight() {
    if (!widget.session.enabled) {
      _midnight?.cancel();
      _scheduledDay = null;
      return;
    }
    final now = widget.session.now;
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    if (_scheduledDay == tomorrow && _midnight?.isActive == true) return;
    _midnight?.cancel();
    _scheduledDay = tomorrow;
    _midnight = Timer(tomorrow.difference(now), _refresh);
  }

  void _refresh() {
    _scheduleMidnight();
    setState(() {});
  }

  @override
  void dispose() {
    _midnight?.cancel();
    widget.session.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final session = widget.session;
    final now = session.now;
    final days = <(DateTime, UsageAmount?)>[
      if (session.enabled)
        for (var offset = 6; offset >= 0; offset--)
          (
            DateTime(now.year, now.month, now.day - offset),
            usageSum(session.bars(UsageRange(UsagePeriod.day, offset, now))),
          ),
    ];
    final today = days.lastOrNull?.$2;
    final missing = zh ? '未观测' : 'Not observed';
    final title = zh ? '本次运行流量' : 'Session traffic';
    final note = switch ((session.enabled, session.scopeChanged)) {
      (false, _) => zh ? '统计未开启' : 'Statistics off',
      (true, true) => zh ? '范围已改变 · 已暂停' : 'Scope changed · Paused',
      _ => zh ? '仅限前台已观测时段' : 'Observed foreground intervals only',
    };
    final caption = zh ? '今天' : 'Today';
    final amount = today == null
        ? missing
        : formatUsageBytes(today.up + today.down);
    final peak = days.fold<int>(0, (largest, day) {
      final part = day.$2;
      return part == null ? largest : math.max(largest, part.up + part.down);
    });
    final color = context.colorScheme;
    return DashboardCard(
      semanticLabel: title,
      onTap: widget.onOpen,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          DashboardCardHeader(
            glyph: AppGlyphs.dataUsage,
            title: title,
            chevron: true,
          ),
          Text(
            note,
            key: const ValueKey('usage-overview-status'),
            style: DashboardText.label(context),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (session.enabled) ...[
            Text(
              '$caption · $amount · ${session.onlyProxy ? strings.onlyStatisticsProxy : (zh ? '全部流量' : 'All traffic')}',
              key: const ValueKey('usage-overview-today'),
              style: DashboardText.label(context),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              zh
                  ? '近 7 天 · 灰线表示未观测'
                  : 'Last 7 days · Gray marks mean no observation',
              style: DashboardText.label(context),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            Row(
              spacing: 5,
              children: [
                for (final (date, part) in days)
                  Expanded(
                    child: _DayBar(
                      date: date,
                      part: part,
                      missing: missing,
                      peak: peak,
                      activeColor: color.primary,
                      missingColor: DashboardColors.of(context).track,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _DayBar extends StatelessWidget {
  const _DayBar({
    required this.date,
    required this.part,
    required this.missing,
    required this.peak,
    required this.activeColor,
    required this.missingColor,
  });

  final DateTime date;
  final UsageAmount? part;
  final String missing;
  final int peak;
  final Color activeColor;
  final Color missingColor;

  @override
  Widget build(BuildContext context) {
    final part = this.part;
    final total = part == null ? null : part.up + part.down;
    final iso =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
    final label = '$iso: ${total == null ? missing : formatUsageBytes(total)}';
    const height = 23.0;
    return Semantics(
      key: ValueKey('usage-overview-day-$iso'),
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: Column(
          spacing: 3,
          children: [
            SizedBox(
              height: height,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  height: total == null
                      ? 2
                      : 4 + (peak == 0 ? 0 : (height - 4) * total / peak),
                  decoration: BoxDecoration(
                    color: total == null ? missingColor : activeColor,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('${date.day}', style: DashboardText.label(context)),
            ),
          ],
        ),
      ),
    );
  }
}
