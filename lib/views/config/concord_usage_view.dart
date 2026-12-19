import 'package:fl_clash/core/desktop/concord_usage.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/usage_period.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

class ConcordUsageView extends StatefulWidget {
  const ConcordUsageView({super.key, required this.recorder});
  final ConcordUsage recorder;

  @override
  State<ConcordUsageView> createState() => _ConcordUsageViewState();
}

class _ConcordUsageViewState extends State<ConcordUsageView> {
  UsagePeriod _period = UsagePeriod.day;
  UsageDimension _dimension = UsageDimension.app;
  int _offset = 0;
  bool _busy = false;
  bool _confirm = false;
  String? _error;
  UsageSum _total = const UsageSum();
  List<UsageRank> _rows = const [];
  ConcordUsage get _recorder => widget.recorder;
  UsageRange get _range => UsageRange(_period, _offset, DateTime.now());

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load([Future<void> Function()? action]) async {
    if (_busy) return;
    setState(() {
      _confirm = false;
      _busy = true;
      _error = null;
    });
    try {
      await action?.call();
      final range = _range;
      final db = _recorder.database;
      final days = await db.days(range.from, range.to);
      final rows = await db.ranking(
        _dimension,
        range.from,
        range.to,
        limit: 100,
      );
      if (mounted) {
        setState(() {
          _rows = rows;
          _total = days.values.fold(const UsageSum(), (sum, day) => sum + day);
        });
      }
    } catch (_) {
      _error = '操作失败，点击刷新重试';
      _rows = const [];
      _total = const UsageSum();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _size(int bytes) => bytes < 1024
      ? '$bytes B'
      : bytes < 1048576
      ? '${(bytes / 1024).toStringAsFixed(1)} KiB'
      : '${(bytes / 1048576).toStringAsFixed(2)} MiB';

  ListItem _button(String label, VoidCallback run) =>
      ListItem(title: Text(label), onTap: _busy ? null : run);

  @override
  Widget build(BuildContext context) {
    final range = _range;
    return BaseScaffold(
      title: '流量历史',
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
          top: context.sectionsTopPadding,
          bottom: 16 + context.bottomInset,
        ),
        children: [
          ListItem.toggle(
            title: const Text('记录本次 Concord 会话'),
            subtitle: const Text(
              '开启后每 30 秒将应用、域名、主机、节点与流量写入本地数据库。历史合并所有订阅，关闭后保留。',
            ),
            value: _recorder.active,
            onChanged: _busy || _recorder.closed
                ? null
                : (value) => _load(value ? _recorder.start : _recorder.stop),
          ),
          _button(
            _error ?? (_busy ? '读取中' : '刷新统计'),
            () => _load(_recorder.collect),
          ),
          if (!_recorder.active)
            _button(_confirm ? '确认永久清除全部流量历史' : '清除全部流量历史', () {
              if (_confirm) {
                _load(_recorder.database.clearHistory);
              } else {
                setState(() => _confirm = true);
              }
            }),
          _button(
            '统计周期：${const ["日", "周", "月"][_period.index]} · ${range.from} – ${range.to}',
            () {
              _period = UsagePeriod
                  .values[(_period.index + 1) % UsagePeriod.values.length];
              _offset = 0;
              _load();
            },
          ),
          _button('上一周期', () {
            _offset++;
            _load();
          }),
          if (_offset > 0)
            _button('下一周期', () {
              _offset--;
              _load();
            }),
          ListItem(
            title: Text('↓ ${_size(_total.down)} · ↑ ${_size(_total.up)}'),
            subtitle: Text(
              '代理 ${_size(_total.proxy)} · 直连 ${_size(_total.direct)}',
            ),
          ),
          _button(
            '按${const ["应用", "域名", "主机", "节点"][_dimension.index]}排名 · 点击切换（前 100）',
            () {
              _dimension =
                  UsageDimension.values[(_dimension.index + 1) %
                      UsageDimension.values.length];
              _load();
            },
          ),
          for (final row in _rows)
            ListItem(
              title: Text(row.name.isEmpty ? '未知' : row.name),
              subtitle: Text('↓ ${_size(row.down)} · ↑ ${_size(row.up)}'),
            ),
        ],
      ),
    );
  }
}
