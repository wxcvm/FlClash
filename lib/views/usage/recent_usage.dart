import 'package:fl_clash/features/usage/request_usage.dart';
import 'package:fl_clash/features/usage/usage_period.dart'
    show formatUsageBytes;
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

import 'usage_panel.dart';

typedef RecentUsageData = ({
  UsageSnapshot snapshot,
  int capacity,
  DateTime today,
});

String recentUsageTitle(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh'
    ? '最近请求排行'
    : 'Recent request rankings';

/// A point-in-time view over existing in-memory observations. It never
/// starts connection polling and has no preferences or history writer.
class RecentUsageView extends StatefulWidget {
  const RecentUsageView({super.key, required this.read});

  final RecentUsageData Function() read;

  @override
  State<RecentUsageView> createState() => _RecentUsageViewState();
}

class _RecentUsageViewState extends State<RecentUsageView> {
  late final ScrollController _controller;
  late RecentUsageData _data;
  var _period = UsagePeriod.day;

  @override
  void initState() {
    super.initState();
    _controller = sheetScrollController(context);
    _data = widget.read();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return Scaffold(
      title: recentUsageTitle(context),
      actions: [
        AppBarActionButton(
          key: const ValueKey('recent-usage-refresh'),
          data: IconButtonData(
            glyph: AppGlyphs.sync,
            tooltip: zh ? '刷新排行' : 'Refresh rankings',
            onPressed: () => setState(() => _data = widget.read()),
          ),
        ),
      ],
      body: Builder(
        builder: (context) => UsagePanel(
          snapshot: _data.snapshot,
          capacity: _data.capacity,
          today: _data.today,
          period: _period,
          onPeriod: (period) => setState(() => _period = period),
          formatBytes: formatUsageBytes,
          controller: _controller,
          padding: context.listInsets.page(
            top: context.contentTopPadding,
            bottom: 20 + context.bottomInset,
          ),
        ),
      ),
    );
  }
}
