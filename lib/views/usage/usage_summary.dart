part of 'usage_panel.dart';

/// Keep the share distinct from the DIRECT ring and from the ranking bars
/// (which are relative to the largest row, not to the period total).
class _UsageScope extends StatelessWidget {
  const _UsageScope({
    required this.report,
    required this.filtered,
    required this.formatBytes,
  });

  final UsageReport report;
  final bool filtered;
  final _FormatBytes formatBytes;

  String _percent(int part, int total) {
    if (part == total) return '100%';
    // Counters can approach signed int64. Avoid both multiplication overflow
    // and rounding a tiny nonzero remainder to a claim of 100%.
    final scaled = BigInt.from(part) * BigInt.from(100);
    final denominator = BigInt.from(total);
    if (scaled < denominator) return '<1%';
    if (scaled > denominator * BigInt.from(99)) return '>99%';
    return '${(scaled + (denominator >> 1)) ~/ denominator}%';
  }

  @override
  Widget build(BuildContext context) {
    final total = report.scopeBytes;
    if (total == 0) return const SizedBox.shrink();
    final zh = _zh(context);
    final text = formatBytes(total);
    final amount = report.sum.total;
    final showShare = filtered && amount > 0;
    final colors = context.colorScheme;
    return Wrap(
      spacing: 10,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (showShare)
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.primaryContainer,
              borderRadius: AppRadius.md,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                zh
                    ? '筛选占比 ${_percent(amount, total)}'
                    : '${_percent(amount, total)} of recorded bytes',
                style: _labelStyle(context).copyWith(
                  fontWeight: FontWeight.w600,
                  color: colors.onPrimaryContainer,
                ),
              ),
            ),
          ),
        Text(
          zh ? '本时段已记录 $text' : 'Observed in period: $text',
          style: _labelStyle(context),
        ),
      ],
    );
  }
}

class _UsageSummary extends StatelessWidget {
  const _UsageSummary({
    required this.range,
    required this.report,
    required this.filtered,
    required this.selected,
    required this.onSelect,
    required this.onOlder,
    required this.onCurrent,
    required this.onNewer,
    required this.formatBytes,
  });

  final UsageRange range;
  final UsageReport report;
  final bool filtered;
  final int? selected;
  final ValueChanged<int?> onSelect;
  final VoidCallback? onOlder;
  final VoidCallback? onCurrent;
  final VoidCallback? onNewer;
  final _FormatBytes formatBytes;

  Widget _dates(BuildContext context) {
    final zh = _zh(context);
    return Row(
      children: [
        IconButton(
          // Prism's styled button syncs disabled state in didUpdateWidget.
          // Recreate a button whose enabled state changed while pressed.
          key: ValueKey(('older', onOlder != null)),
          tooltip: zh ? '上一时段' : 'Earlier',
          icon: const GlyphIcon(Glyphs.chevronBack),
          onPressed: onOlder,
        ),
        Expanded(
          child: PressSurface(
            fill: Colors.transparent,
            shape: AppShape.lg,
            onPressed: onCurrent,
            child: Column(
              children: [
                Text(
                  _rangeTitle(range),
                  textAlign: TextAlign.center,
                  style: AppTextStyle.subheadline
                      .of(context, emphasized: true)
                      .toTabular,
                ),
                if (onCurrent != null)
                  Text(
                    zh ? '回到当前' : 'Return to current',
                    textAlign: TextAlign.center,
                    style: _labelStyle(
                      context,
                    ).copyWith(color: context.colorScheme.primary),
                  ),
              ],
            ),
          ),
        ),
        IconButton(
          key: ValueKey(('newer', onNewer != null)),
          tooltip: zh ? '下一时段' : 'Later',
          icon: const GlyphIcon(Glyphs.chevronForward),
          onPressed: onNewer,
        ),
      ],
    );
  }

  Widget _figures(BuildContext context) {
    final zh = _zh(context);
    final sum = report.sum;
    final style = _labelStyle(context);
    if (sum.total == 0) {
      final empty = sum.count == 0;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          empty
              ? (zh
                    ? '这个时段没有匹配的最近请求'
                    : 'No matching recent requests in this period')
              : (zh
                    ? '${sum.count} 条请求，尚无可统计字节'
                    : '${sum.count} requests, no bytes reported'),
          style: style,
        ),
      );
    }
    final colors = context.colorScheme;
    final percent = '${(100 * (sum.direct / sum.total)).round()}%';
    final namedColor = Color.alphaBlend(
      colors.primary.withValues(alpha: 0.48),
      colors.surface,
    );
    final unknownColor = colors.surfaceContainerHighest;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  Text(
                    zh ? '${sum.count} 条请求' : '${sum.count} requests',
                    style: style,
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      formatBytes(sum.total),
                      style: AppTextStyle.largeTitle
                          .of(context, emphasized: true)
                          .toTabular,
                    ),
                  ),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(
                        '↓ ${formatBytes(sum.down)}',
                        style: style,
                        semanticsLabel:
                            '${zh ? '下载' : 'Download'} ${formatBytes(sum.down)}',
                      ),
                      Text(
                        '↑ ${formatBytes(sum.up)}',
                        style: style,
                        semanticsLabel:
                            '${zh ? '上传' : 'Upload'} ${formatBytes(sum.up)}',
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Semantics(
              label: zh
                  ? 'DIRECT 标记占比 $percent'
                  : 'DIRECT label share $percent',
              excludeSemantics: true,
              child: SizedBox.square(
                dimension: 78,
                child: CustomPaint(
                  painter: _ExitRing(
                    direct: sum.direct / sum.total,
                    named: sum.named / sum.total,
                    active: colors.primary,
                    secondary: namedColor,
                    track: unknownColor,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(11),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            percent,
                            style: AppTextStyle.headline.of(context).toTabular,
                          ),
                          Text(
                            'DIRECT',
                            style: AppTextStyle.caption2.of(context),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            for (final (label, bytes, color) in [
              ('DIRECT', sum.direct, colors.primary),
              (zh ? '其他出口' : 'Other exits', sum.named, namedColor),
              if (sum.unknown > 0)
                (zh ? '未知出口' : 'Unknown exit', sum.unknown, unknownColor),
            ])
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  Flexible(
                    child: Text('$label  ${formatBytes(bytes)}', style: style),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  Widget _bars(BuildContext context, {required bool wide}) {
    final bars = report.bars;
    final peak = bars.fold(0, (max, bar) => math.max(max, bar.total));
    final colors = context.colorScheme;
    final labels = _labelStyle(context);
    final first = range.first;
    final last = range.last;
    final hourly = range.period == UsagePeriod.day;
    return Column(
      spacing: 6,
      children: [
        SizedBox(
          height: wide ? 152 : 106,
          child: LayoutBuilder(
            builder: (context, constraints) => GestureDetector(
              onHorizontalDragUpdate: (event) {
                final fraction = event.localPosition.dx / constraints.maxWidth;
                final logical = Directionality.of(context) == TextDirection.rtl
                    ? 1 - fraction
                    : fraction;
                onSelect(
                  (logical * bars.length).floor().clamp(0, bars.length - 1),
                );
              },
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, bar) in bars.indexed)
                    Expanded(
                      child: Semantics(
                        label:
                            '${_barTitle(range, i)}, ${formatBytes(bar.total)}',
                        button: true,
                        selected: selected == i,
                        child: PressSurface(
                          key: ValueKey('usage-bar-$i'),
                          fill: selected == i
                              ? colors.primaryContainer
                              : Colors.transparent,
                          shape: AppShape.all(6),
                          childFills: true,
                          onPressed: () => onSelect(selected == i ? null : i),
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: FractionallySizedBox(
                              widthFactor: .65,
                              heightFactor: peak == 0 ? 0.0 : bar.total / peak,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 48),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: AppRadius.sm,
                                    color: selected == null || selected == i
                                        ? colors.primary
                                        : colors.primary.withValues(alpha: .42),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: 8,
          children: [
            for (final text in [
              hourly ? '00:00' : '${first.month}/${first.day}',
              if (hourly) '12:00',
              hourly ? '24:00' : '${last.month}/${last.day}',
            ])
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(text, style: labels),
                ),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final zh = _zh(context);
    final hasBars = report.bars.any((bar) => bar.total > 0);
    final details = Column(
      spacing: 12,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _dates(context),
        if (selected case final selected?)
          Row(
            children: [
              Expanded(
                child: Text(
                  _barTitle(range, selected),
                  style: _labelStyle(context),
                ),
              ),
              IconButton(
                tooltip: zh ? '取消时段筛选' : 'Clear time filter',
                icon: const GlyphIcon(Glyphs.close),
                onPressed: () => onSelect(null),
              ),
            ],
          ),
        if (filtered)
          _UsageScope(report: report, filtered: true, formatBytes: formatBytes),
        _figures(context),
      ],
    );
    return Card(
      shape: AppShape.lg,
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!hasBars) return details;
          final wide = constraints.maxWidth >= 760;
          final chart = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              _bars(context, wide: wide),
              Text(
                zh
                    ? '点按或滑动柱形图筛选时段，点按排名查看明细'
                    : 'Tap or slide across bars to filter. Select a ranking for details.',
                style: _labelStyle(context),
              ),
            ],
          );
          return wide
              ? Row(
                  spacing: 32,
                  children: [
                    SizedBox(width: 300, child: details),
                    Expanded(child: chart),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [details, chart],
                );
        },
      ),
    );
  }
}

class _ExitRing extends CustomPainter {
  const _ExitRing({
    required this.direct,
    required this.named,
    required this.active,
    required this.secondary,
    required this.track,
  });

  final double direct;
  final double named;
  final Color active;
  final Color secondary;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const turn = math.pi * 2;
    const start = -math.pi / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7;
    final rect = (Offset.zero & size).deflate(paint.strokeWidth / 2);
    canvas.drawOval(rect, paint..color = track);
    canvas.drawArc(rect, start, turn * direct, false, paint..color = active);
    canvas.drawArc(
      rect,
      start + turn * direct,
      turn * named,
      false,
      paint..color = secondary,
    );
  }

  @override
  bool shouldRepaint(_ExitRing oldDelegate) =>
      oldDelegate.direct != direct ||
      oldDelegate.named != named ||
      oldDelegate.active != active ||
      oldDelegate.secondary != secondary ||
      oldDelegate.track != track;
}
