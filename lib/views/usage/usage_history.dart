import 'package:fl_clash/features/usage/usage_history.dart';
import 'package:fl_clash/features/usage/usage_period.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

bool _zh(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh';

String _title(BuildContext context) =>
    _zh(context) ? '本地流量历史' : 'Local traffic history';

class UsageHistoryEntry extends StatelessWidget {
  const UsageHistoryEntry({super.key, required this.history});

  final UsageHistory history;

  @override
  Widget build(BuildContext context) => ListItem.open(
    key: const ValueKey('usage-history-entry'),
    leading: const GlyphIcon(AppGlyphs.dataUsage),
    title: Text(_title(context)),
    builder: (_) => UsageHistoryView(history: history),
  );
}

class UsageHistoryView extends StatefulWidget {
  const UsageHistoryView({super.key, required this.history});

  final UsageHistory history;

  @override
  State<UsageHistoryView> createState() => _UsageHistoryViewState();
}

class _UsageHistoryViewState extends State<UsageHistoryView> {
  late final ScrollController _controller;
  bool _confirm = false;

  @override
  void initState() {
    super.initState();
    _controller = sheetScrollController(context);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final history = widget.history;
    final zh = _zh(context);
    final saving = zh ? '保存每日用量' : 'Keep daily totals';
    return Scaffold(
      title: _title(context),
      body: ListenableBuilder(
        listenable: history,
        builder: (context, _) {
          final days = history.days;
          return PrismListView(
            controller: _controller,
            padding: context.listInsets.page(
              top: context.sectionsTopPadding + 10,
              bottom: 20 + context.bottomInset,
            ),
            itemCount: days.length + 1,
            itemBuilder: (context, index) {
              if (index > 0) return _DayRow(day: days[index - 1]);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(saving)),
                      Switch(
                        key: const ValueKey('usage-history-toggle'),
                        semanticLabel: saving,
                        value: history.enabled,
                        onChanged:
                            history.busy || history.unreadable || _confirm
                            ? null
                            : history.setEnabled,
                      ),
                    ],
                  ),
                  Text(
                    zh
                        ? '默认关闭。仅在开启「本次运行统计」时记录前台 Mihomo 的每日上传和下载总量，保留最近 62 天，启动或写入时清理旧记录。不保存应用、域名或节点。关闭保存只停止记录，清空才会移除旧记录。意外退出可能漏掉最近一小段。'
                        : 'Off by default. While session counting is on, saves daily foreground Mihomo upload and download totals for the past 62 days, pruning on launch or save. No apps, domains or nodes are saved. Switching off stops recording; Clear removes past totals. A sudden exit can miss recent traffic.',
                  ),
                  if (history.unreadable)
                    Text(
                      zh
                          ? '无法读取历史。清空后才能继续记录。'
                          : 'Could not read history. Clear it before recording again.',
                    ),
                  if (history.writeFailed)
                    Text(
                      zh
                          ? '未能保存更改，请重试。'
                          : 'Could not save the change. Try again.',
                    ),
                  if (!history.busy && days.isEmpty && !history.unreadable)
                    Text(zh ? '没有已记录的用量。' : 'No recorded totals yet.'),
                  if (_confirm) ...[
                    Text(
                      zh ? '清除所有已保存的每日用量？' : 'Clear all saved daily totals?',
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TonalButton(
                          key: const ValueKey('usage-history-confirm'),
                          label: zh ? '确认清空' : 'Confirm clear',
                          onPressed: history.busy
                              ? null
                              : () async {
                                  await history.clear();
                                  if (mounted && !history.writeFailed) {
                                    setState(() => _confirm = false);
                                  }
                                },
                        ),
                        TonalButton(
                          key: const ValueKey('usage-history-cancel'),
                          label: zh ? '取消' : 'Cancel',
                          onPressed: history.busy
                              ? null
                              : () => setState(() => _confirm = false),
                        ),
                      ],
                    ),
                  ] else
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TonalButton(
                        key: const ValueKey('usage-history-clear'),
                        label: zh ? '清空历史' : 'Clear history',
                        onPressed:
                            history.busy ||
                                (!history.unreadable &&
                                    days.isEmpty &&
                                    !history.writeFailed)
                            ? null
                            : () => setState(() => _confirm = true),
                      ),
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow({required this.day});

  final UsageHistoryDay day;

  @override
  Widget build(BuildContext context) {
    final zh = _zh(context);
    final date = day.date;
    final scope = day.onlyProxy
        ? (zh ? '仅代理' : 'Proxy only')
        : (zh ? '全部转发' : 'All forwarded');
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} · '
            '$scope',
            style: AppTextStyle.callout.of(context, emphasized: true),
          ),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Text('${zh ? '上传' : 'Up'} ${formatUsageBytes(day.up)}'),
              Text('${zh ? '下载' : 'Down'} ${formatUsageBytes(day.down)}'),
            ],
          ),
        ],
      ),
    );
  }
}
