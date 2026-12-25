import 'dart:async';

import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/common/context.dart';
import 'android_core.dart';
import 'general.dart';
import 'app_appearance.dart';
import 'package:fl_clash/views/usage/usage.dart';
import 'package:fl_clash/core/native_quality_ranking.dart';
import 'package:fl_clash/core/native_quality_schedule.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

enum AndroidNativeSection { all, overview, proxies, logs, tools }

class AndroidNativeDashboard extends StatefulWidget {
  const AndroidNativeDashboard({
    super.key,
    this.home = false,
    this.active = true,
    this.section = AndroidNativeSection.all,
  });

  final bool home;
  final bool active;

  /// Change sections on the same mounted instance to retain the session and quality controller.
  final AndroidNativeSection section;

  @override
  State<AndroidNativeDashboard> createState() => _AndroidNativeDashboardState();
}

class _AndroidNativeDashboardState extends State<AndroidNativeDashboard>
    with WidgetsBindingObserver {
  final Service _service = Service();
  Map<String, dynamic>? _snapshot;
  Map<String, dynamic>? _live;
  Timer? _liveTimer;
  bool _foreground = true;
  bool _polling = false;
  int _liveRevision = 0;
  String? _liveError;
  String _message = '';
  bool _busy = false;
  bool _showLogs = false;
  final _ranking = NativeQualityRanking();
  final _continuous = NativeQualitySchedule();
  Timer? _continuousTimer;
  bool _scheduledQualityRunning = false;
  final Map<String, int> _qualityCursors = {};
  Map<String, dynamic>? _quality;
  int _sessionStartedAt = 0;
  int? _networkGeneration;
  bool _qualityRunning = false;
  bool _qualityRequested = false;
  bool _cancelRequested = false;
  String _batchProgress = '';
  final Map<String, Map<String, dynamic>> _latestQuality = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _service.nativeStatus.addListener(_onNativeStatus);
    _onNativeStatus();
    _scheduleLive();
  }

  void _onNativeStatus() {
    final status = _service.nativeStatus.value;
    final started = status?.engine == 'sing-box' ? status!.startedAt : 0;
    if (started == _sessionStartedAt) return;
    _sessionStartedAt = started;
    _liveRevision++;
    _liveTimer?.cancel();
    _cancelRequested = true;
    _qualityRequested = false;
    _networkGeneration = null;
    _continuous.disable();
    _continuousTimer?.cancel();
    _ranking.clear();
    _qualityCursors.clear();
    _latestQuality.clear();
    if (mounted)
      setState(() {
        _quality = null;
        _qualityRunning = false;
        _snapshot = null;
        _live = null;
        _liveError = null;
        _batchProgress = '';
      });
    _scheduleLive();
    if (started != 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _sessionStartedAt == started && !_busy)
          unawaited(_refresh());
      });
    }
  }

  @override
  void didUpdateWidget(AndroidNativeDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    if (!widget.active) {
      if (_polling) _liveRevision++;
      _continuousTimer?.cancel();
      if (_scheduledQualityRunning) {
        _continuous.networkChanged(DateTime.now());
        if (_qualityRequested) unawaited(_cancelQuality());
      }
    }
    _scheduleLive();
    _scheduleContinuous();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _liveRevision++;
      _continuousTimer?.cancel();
      if (_scheduledQualityRunning) {
        _continuous.networkChanged(DateTime.now());
        if (_qualityRequested) unawaited(_cancelQuality());
      }
    }
    _scheduleLive();
    _scheduleContinuous();
  }

  void _scheduleLive() {
    _liveTimer?.cancel();
    if (!widget.home ||
        !widget.active ||
        !_foreground ||
        _sessionStartedAt == 0 ||
        !mounted) {
      return;
    }
    _liveTimer = Timer(
      const Duration(seconds: 4),
      () => unawaited(_pollLive()),
    );
  }

  Future<void> _pollLive() async {
    if (!mounted || !widget.active || !_foreground || _sessionStartedAt == 0)
      return;
    if (_busy || _polling || ModalRoute.of(context)?.isCurrent == false) {
      _scheduleLive();
      return;
    }
    _polling = true;
    final revision = ++_liveRevision;
    final session = _sessionStartedAt;
    bool current() =>
        mounted &&
        widget.active &&
        _foreground &&
        revision == _liveRevision &&
        session == _sessionStartedAt;
    try {
      final sample = await _service.getNativeStatusSnapshot();
      if (!current() || _busy) return;
      final changed = _acceptGeneration(sample['networkGeneration']);
      setState(() {
        _live = sample;
        _liveError = null;
        if (changed) _snapshot = null;
      });
    } catch (_) {
      if (current())
        setState(() {
          _live = null;
          _liveError = '暂时无法读取原生流量，请刷新';
        });
    } finally {
      _polling = false;
      _scheduleLive();
    }
  }

  void _scheduleContinuous({Duration? retry}) {
    _continuousTimer?.cancel();
    if (!mounted ||
        !widget.home ||
        !widget.active ||
        !_foreground ||
        _sessionStartedAt == 0 ||
        _continuous.group == null)
      return;
    final delay = retry ?? _continuous.delay(DateTime.now());
    if (delay == null) return;
    _continuousTimer = Timer(delay, () => unawaited(_runContinuous()));
  }

  void _toggleContinuous(Map<String, dynamic> group) {
    final key = group['tag'] as String;
    if (_continuous.group == key) {
      _stopContinuous();
      return;
    }
    setState(
      () => _continuous.enable(
        key,
        DateTime.now(),
        selected: group['selected'] as String,
      ),
    );
    _scheduleContinuous();
  }

  void _stopContinuous() {
    _continuousTimer?.cancel();
    if (mounted) setState(_continuous.disable);
    if (_scheduledQualityRunning && _qualityRequested) {
      unawaited(_cancelQuality());
    }
  }

  Future<void> _runContinuous() async {
    final key = _continuous.group;
    if (!mounted ||
        !widget.active ||
        !_foreground ||
        key == null ||
        _sessionStartedAt == 0) {
      return;
    }
    if (_busy || _polling || ModalRoute.of(context)?.isCurrent == false) {
      _scheduleContinuous(retry: const Duration(seconds: 15));
      return;
    }
    final session = _sessionStartedAt;
    final revision = _continuous.revision;
    _scheduledQualityRunning = true;
    try {
      await _perform(() async {
        await _readSnapshot();
        if (!mounted ||
            !widget.active ||
            !_foreground ||
            session != _sessionStartedAt ||
            revision != _continuous.revision ||
            ModalRoute.of(context)?.isCurrent == false) {
          return '自动优选已暂停，等待当前网络重新评估';
        }
        if (_snapshot?['networkReady'] != true) {
          return '底层网络尚未恢复，暂停测速，等待网络重新可用';
        }
        final matches = _rows(
          _snapshot?['groups'],
        ).where((g) => g['tag'] == key);
        if (matches.isEmpty || !_canAutoApply(matches.first)) {
          _stopContinuous();
          return '当前策略组已变化，持续优选已停止';
        }
        final group = matches.first;
        if (!_continuous.matchesSelection(group['selected'] as String?)) {
          _stopContinuous();
          return '检测到手动或外部节点切换，持续优选已停止';
        }
        final tags = _candidates(group);
        if (tags.length < 2) {
          _stopContinuous();
          return '没有可比较的候选节点，持续优选已停止';
        }
        _qualityCursors.update(key, (cursor) => cursor + 1, ifAbsent: () => 1);
        return _measureQuality(
          tags,
          autoGroup: group,
          scheduledRevision: revision,
        );
      });
    } finally {
      _scheduledQualityRunning = false;
      _continuous.complete(revision, DateTime.now());
      _scheduleContinuous();
    }
  }

  bool _confirmedSession(int session) {
    final status = _service.nativeStatus.value;
    return session > 0 &&
        !_service.nativeStatusUnavailable.value &&
        status?.engine == 'sing-box' &&
        status?.state == 'STARTED' &&
        status?.startedAt == session;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _liveRevision++;
    _liveTimer?.cancel();
    _continuousTimer?.cancel();
    _continuous.disable();
    _service.nativeStatus.removeListener(_onNativeStatus);
    _cancelRequested = true;
    if (_qualityRequested && _confirmedSession(_sessionStartedAt)) {
      unawaited(_service.cancelNativeQuality().catchError((Object _) {}));
    }
    super.dispose();
  }

  bool _acceptGeneration(Object? raw) {
    if (raw is! num) return false;
    final generation = raw.toInt();
    final changed =
        _networkGeneration != null && _networkGeneration != generation;
    if (changed) {
      _ranking.clear();
      _qualityCursors.clear();
      _latestQuality.clear();
      _continuous.networkChanged(DateTime.now());
      _scheduleContinuous();
    }
    _networkGeneration = generation;
    return changed;
  }

  Future<void> _startQuality(String tag) => _runQuality([tag]);

  static bool _isProxy(Map<String, dynamic> item) =>
      !const {
        'direct',
        'block',
        'dns',
        'selector',
        'urltest',
        'reject',
      }.contains(item['type']) &&
      item['tag'] is String &&
      (item['tag'] as String).isNotEmpty;

  List<String> _candidates(Map<String, dynamic> group) {
    final items = _rows(group['items']).where(_isProxy).toList();
    double delay(Map<String, dynamic> item) {
      final value = item['delay'];
      return value is num && value > 0 ? value.toDouble() : double.infinity;
    }

    items.sort((a, b) => delay(a).compareTo(delay(b)));
    return _ranking.candidates(
      items.map((item) => item['tag'] as String),
      incumbent: group['selected'] as String? ?? '',
      cursor: _qualityCursors[group['tag']] ?? 0,
      now: DateTime.now().millisecondsSinceEpoch,
    );
  }

  bool _canAutoApply(Map<String, dynamic> group) =>
      group['selectable'] == true &&
      _rows(
        group['items'],
      ).any((item) => _isProxy(item) && item['tag'] == group['selected']);

  Future<void> _runGroupQuality(
    Map<String, dynamic> group, {
    bool autoApply = false,
  }) async {
    final tags = _candidates(group);
    final key = group['tag'] as String;
    _qualityCursors.update(key, (cursor) => cursor + 1, ifAbsent: () => 1);
    await _runQuality(tags, autoGroup: autoApply ? group : null);
  }

  Future<void> _runQuality(
    List<String> tags, {
    Map<String, dynamic>? autoGroup,
  }) => _perform(() => _measureQuality(tags, autoGroup: autoGroup));

  Future<String> _measureQuality(
    List<String> tags, {
    Map<String, dynamic>? autoGroup,
    int? scheduledRevision,
  }) async {
    if (tags.isEmpty) return '没有可测速的代理节点';
    final session = _sessionStartedAt;
    final completed = <NativeQualitySample>[];
    _cancelRequested = false;
    _qualityRequested = true;
    bool active() =>
        mounted &&
        session == _sessionStartedAt &&
        _confirmedSession(session) &&
        !_cancelRequested &&
        (scheduledRevision == null ||
            (widget.active &&
                _foreground &&
                _continuous.revision == scheduledRevision &&
                ModalRoute.of(context)?.isCurrent != false));
    try {
      for (var index = 0; index < tags.length && active(); index++) {
        final tag = tags[index];
        setState(() {
          _qualityRunning = true;
          _quality = {'tag': tag, 'state': 'running'};
          _batchProgress = '${index + 1}/${tags.length} · $tag';
        });
        await _service.startNativeQuality(tag);
        if (!active()) break;
        final clock = Stopwatch()..start();
        while (active()) {
          final result = await _service.getNativeQuality();
          if (!active()) break;
          final sample = NativeQualitySample.fromMap(result);
          if (sample.tag != tag) {
            throw StateError('测速返回了其他节点的结果');
          }
          final changed = _acceptGeneration(result['currentNetworkGeneration']);
          setState(() => _quality = result);
          if (changed ||
              sample.state == 'canceled' ||
              result['networkGeneration'] !=
                  result['currentNetworkGeneration']) {
            _cancelRequested = true;
            return '网络已变化或测速已取消，请在新网络重新测试';
          }
          if (sample.state != 'running') {
            _ranking.record(sample);
            if (sample.state == 'done' || sample.state == 'failed') {
              completed.add(sample);
            }
            _latestQuality[tag] = result;
            break;
          }
          if (clock.elapsed > const Duration(seconds: 45)) {
            await _service.cancelNativeQuality();
            if (!active()) break;
            setState(
              () => _quality = {
                ...result,
                'state': 'failed',
                'error': '等待测速结果超时',
              },
            );
            _ranking.record(NativeQualitySample.fromMap(_quality!));
            _latestQuality[tag] = _quality!;
            break;
          }
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
      if (!active()) return '测速已取消';
      if (autoGroup == null) return '测速完成，可查看策略组中的实测推荐';
      if (!_foreground || _networkGeneration == null) {
        return '测速完成，当前状态已变化，未自动切换';
      }
      final incumbent = autoGroup['selected'] as String;
      final winner = NativeQualityRanking.chooseAutoSwitch(
        completed,
        incumbent: incumbent,
        now: DateTime.now().millisecondsSinceEpoch,
      );
      if (winner == null) return '测速完成，保持当前节点';
      final generation = _networkGeneration!;
      final snapshot = await _service.getNativeSnapshot();
      if (!active() ||
          !_foreground ||
          snapshot['networkReady'] != true ||
          snapshot['networkGeneration'] != generation) {
        return '网络或会话已变化，未自动切换';
      }
      final key = autoGroup['tag'] as String;
      final matches = _rows(snapshot['groups']).where((g) => g['tag'] == key);
      if (matches.isEmpty) return '策略组已变化，未自动切换';
      final group = matches.first;
      if (!_canAutoApply(group) ||
          group['selected'] != incumbent ||
          !_rows(
            group['items'],
          ).any((item) => _isProxy(item) && item['tag'] == winner)) {
        return '当前选择或策略组已变化，未自动切换';
      }
      await _service.selectNativeOutbound(key, winner, generation: generation);
      if (!active()) return '切换请求已提交，请刷新确认';
      await _readSnapshot();
      final applied = _rows(
        _snapshot?['groups'],
      ).any((g) => g['tag'] == key && g['selected'] == winner);
      if (applied && scheduledRevision != null) {
        _continuous.applied(scheduledRevision, winner);
      }
      return applied ? '实测自动优选：已切换至 $winner' : '切换请求已提交，请刷新确认';
    } finally {
      // Stop the native stream before releasing this page's single-test slot.
      if (session == _sessionStartedAt) {
        try {
          if (mounted && _confirmedSession(session)) {
            await _service.cancelNativeQuality();
          }
        } finally {
          _qualityRequested = false;
          if (mounted)
            setState(() {
              _qualityRunning = false;
              _batchProgress = '';
              if (_cancelRequested && _quality?['state'] == 'running') {
                _quality = {..._quality!, 'state': 'canceled'};
              }
            });
        }
      }
    }
  }

  Future<void> _cancelQuality() async {
    _cancelRequested = true;
    if (!mounted || !_confirmedSession(_sessionStartedAt)) return;
    try {
      await _service.cancelNativeQuality();
    } catch (error) {
      if (mounted) setState(() => _message = '取消请求失败：$error');
    }
  }

  String _bitrate(Object? value) => value is num && value > 0
      ? '${(value / 1000000).toStringAsFixed(2)} Mbps'
      : '—';

  Future<void> _perform(Future<String> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      final message = await work();
      if (mounted) setState(() => _message = message);
    } catch (error) {
      if (mounted) setState(() => _message = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _readSnapshot() async {
    final session = _sessionStartedAt;
    final revision = ++_liveRevision;
    final snapshot = await _service.getNativeSnapshot();
    if (mounted && session == _sessionStartedAt && revision == _liveRevision) {
      _acceptGeneration(snapshot['networkGeneration']);
      setState(() {
        _snapshot = snapshot;
        if (revision == _liveRevision) {
          _live = snapshot;
          _liveError = null;
        }
      });
    }
  }

  Future<void> _refresh() => _perform(() async {
    await _readSnapshot();
    return '已更新原生内核数据';
  });

  Future<void> _select(String group, String tag, {bool measured = false}) =>
      _perform(() async {
        if (measured && _networkGeneration == null) return '请先重新测速';
        if (_continuous.group == group) _stopContinuous();
        await _service.selectNativeOutbound(
          group,
          tag,
          generation: measured ? _networkGeneration! : -1,
        );
        await _readSnapshot();
        return '已提交节点切换，当前选择以策略组返回值为准';
      });

  Future<void> _resetNetwork() => _perform(() async {
    await _service.resetNativeNetwork();
    _ranking.clear();
    _qualityCursors.clear();
    _latestQuality.clear();
    _continuous.networkChanged(DateTime.now());
    _scheduleContinuous();
    await _readSnapshot();
    return '已请求内核重建网络连接；请重新检查联网和节点延迟';
  });

  Future<void> _test(String tag) => _perform(() async {
    await _service.testNativeOutbound(tag);
    await _readSnapshot();
    return '已请求延迟测试；结果可能尚未返回，可刷新查看';
  });

  List<Map<String, dynamic>> _rows(Object? value) =>
      (value as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();

  String _bytes(Object? value) {
    if (value is! num || value < 0) return '—';
    if (value < 1024) return '${value.toStringAsFixed(0)} B';
    if (value < 1048576) return '${(value / 1024).toStringAsFixed(1)} KiB';
    if (value < 1073741824) {
      return '${(value / 1048576).toStringAsFixed(1)} MiB';
    }
    return '${(value / 1073741824).toStringAsFixed(2)} GiB';
  }

  String _delay(Map<String, dynamic> row) {
    final delay = row['delay'];
    return delay is num && delay > 0 ? '${delay.toInt()} ms' : '暂无有效延迟';
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    final live = _live;
    final status = Map<String, dynamic>.from(
      (live?['status'] as Map?) ?? const {},
    );
    final groups = _rows(snapshot?['groups']);
    final quality = _quality;
    final qualityState = quality?['state'];
    final outbounds = _rows(snapshot?['outbounds']);
    final logs = (snapshot?['logs'] as List? ?? const []).whereType<String>();
    final traffic = status['trafficAvailable'] == true;
    final rates = traffic && live?['rateAvailable'] == true;
    final section = widget.section;
    final overview =
        section == AndroidNativeSection.all ||
        section == AndroidNativeSection.overview;
    final proxies =
        section == AndroidNativeSection.all ||
        section == AndroidNativeSection.proxies;
    final showLogs =
        section == AndroidNativeSection.all ||
        section == AndroidNativeSection.logs ||
        section == AndroidNativeSection.tools;
    final l = context.appLocalizations;
    return BaseScaffold(
      title: switch (section) {
        AndroidNativeSection.all =>
          widget.home ? 'FlClash · sing-box' : 'sing-box 运行管理',
        AndroidNativeSection.overview => l.dashboard,
        AndroidNativeSection.proxies => l.proxies,
        AndroidNativeSection.logs => l.logs,
        AndroidNativeSection.tools => l.tools,
      },
      body: ValueListenableBuilder<AndroidNativeStatus?>(
        valueListenable: _service.nativeStatus,
        builder: (context, native, _) {
          final running = native?.engine == 'sing-box';
          final transitioning =
              native?.state == 'STARTING' || native?.state == 'STOPPING';
          final enabled = running && !_busy && !transitioning;
          return ListView(
            key: ValueKey(section),
            padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
              top: context.sectionsTopPadding,
              bottom: 16 + context.bottomInset,
            ),
            children: [
              if (overview)
                generateSection(
                  title: '运行概览',
                  items: [
                    ListItem(
                      title: Text(
                        running
                            ? 'sing-box 正在运行'
                            : native?.ownsRuntime == true
                            ? '内核切换 / 清理中'
                            : '内核已停止',
                      ),
                      subtitle: Text(
                        _busy
                            ? '读取或执行命令中…'
                            : widget.home
                            ? '前台每 4 秒刷新状态 · 节点与日志按需读取'
                            : '按需刷新 · 无后台轮询',
                      ),
                    ),
                    if (widget.home) ...[
                      ListItem.open(
                        title: Text(context.appLocalizations.startupEngine),
                        builder: (_) => const AndroidCoreView(readOnly: false),
                      ),
                      ListItem(
                        title: const Text('切回 Mihomo'),
                        subtitle: const Text('恢复原订阅与策略组；切换可能中断连接'),
                        onTap: enabled
                            ? () => unawaited(
                                _perform(() async {
                                  final ok = await _service.startMihomoCore();
                                  return ok ? '已切回 Mihomo' : '切换失败，请检查配置';
                                }),
                              )
                            : null,
                      ),
                      ListItem(
                        title: const Text('停止 sing-box'),
                        subtitle: const Text('退出原生内核并返回普通首页'),
                        onTap:
                            !_busy &&
                                native?.state != 'STARTING' &&
                                native?.ownsRuntime == true
                            ? () => unawaited(
                                _perform(() async {
                                  final ok = await _service.stopNativeCore();
                                  return ok ? '已停止' : '停止未完成，请重试';
                                }),
                              )
                            : null,
                      ),
                    ],
                    ListItem(
                      title: const Text('刷新节点、流量和日志'),
                      onTap: enabled ? () => unawaited(_refresh()) : null,
                    ),
                    if (running)
                      ListItem(
                        title: const Text('网络异常 · 重新建立连接'),
                        subtitle: const Text('重置内核连接，不重启 VPN；现有连接可能中断'),
                        onTap: enabled
                            ? () => unawaited(_resetNetwork())
                            : null,
                      ),
                    if (running && widget.home && _continuous.group != null)
                      ListItem(
                        title: Text('持续智能优选：${_continuous.group}'),
                        subtitle: const Text('前台定期实测；点击停止'),
                        onTap: _stopContinuous,
                      ),
                    if (running && _liveError != null)
                      ListItem(title: Text(_liveError!)),
                    if (running && live?['networkReady'] == false)
                      const ListItem(
                        title: Text('底层网络尚未恢复'),
                        subtitle: Text('暂停自动测速，等待系统网络重新可用'),
                      ),
                    if (running && live != null) ...[
                      ListItem(
                        title: const Text('实时流量'),
                        subtitle: Text(
                          rates
                              ? '↑ ${_bytes(status['upload'])}/s  ↓ ${_bytes(status['download'])}/s'
                              : '暂无可用速率样本',
                        ),
                      ),
                      ListItem(
                        title: const Text('累计流量'),
                        subtitle: Text(
                          traffic
                              ? '↑ ${_bytes(status['uploadTotal'])}  ↓ ${_bytes(status['downloadTotal'])}'
                              : '当前配置未提供流量统计',
                        ),
                      ),
                      ListItem(
                        title: const Text('原生内核内存与连接'),
                        subtitle: Text(
                          '${_bytes(status['memory'])} · Go 协程 ${status['goroutines'] ?? '—'}'
                          ' · 连接 ${status['connections'] ?? '—'}',
                        ),
                      ),
                    ],
                  ],
                  footer:
                      '内存为 sing-box 原生报告值，不是 Android 整机或应用 PSS。'
                      '流量仅在内核提供计数时展示。',
                ),
              if (_message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: SelectableText(_message),
                ),
              if (running && snapshot?['truncated'] == true)
                const Text('节点过多，当前快照仅展示部分数据。'),
              if (running && snapshot?['warning'] is String)
                Text('原生数据流提示：${snapshot!['warning']}'),
              if (running && (proxies || _qualityRunning))
                generateSection(
                  title: '真实下载 / 上传测速',
                  items: [
                    ListItem(
                      title: Text(quality?['tag'] as String? ?? '尚未测速'),
                      subtitle: Text(switch (qualityState) {
                        'running' => '测速中',
                        'done' => '已完成',
                        'failed' => '测试失败：${quality?['error']}',
                        'canceled' => '已取消',
                        _ => '选择下方出站节点开始测试',
                      }),
                    ),
                    if (quality != null)
                      ListItem(
                        title: Text(
                          '↓ ${_bitrate(quality['downloadBps'])}  ↑ ${_bitrate(quality['uploadBps'])}',
                        ),
                        subtitle: Text(
                          '空闲延迟 ${quality['latencyMs'] ?? '—'} ms · 下载 RPM ${quality['downloadRpm'] ?? '—'}',
                        ),
                      ),
                    if (_batchProgress.isNotEmpty)
                      ListItem(title: Text('候选进度：$_batchProgress')),
                    if (_qualityRunning)
                      ListItem(
                        title: const Text('取消本轮测速'),
                        onTap: running && !_cancelRequested
                            ? () => unawaited(_cancelQuality())
                            : null,
                      ),
                  ],
                  footer:
                      '实际消耗网络流量，单次测试最长目标 30 秒；仅在主动选择自动优选时切换节点。'
                      '移动数据或限额网络请谨慎使用。',
                ),
              if (proxies && running && snapshot != null)
                for (final group in groups)
                  generateSection(
                    title: '${group['tag']} · ${group['type']}',
                    items: [
                      ListItem(
                        title: Text('当前：${group['selected']}'),
                        subtitle: Text(
                          group['selectable'] == true
                              ? '点击成员切换'
                              : '自动组，不支持手动选择',
                        ),
                        onTap: enabled
                            ? () => unawaited(_test(group['tag'] as String))
                            : null,
                      ),
                      if (group['selectable'] == true &&
                          _candidates(group).isNotEmpty)
                        ListItem(
                          title: const Text('智能优选 · 实测候选'),
                          subtitle: Text(
                            '最多 3 个候选（当前、实测优选及轮换探索）：${_candidates(group).join('、')}；依次测带宽，不自动切换',
                          ),
                          onTap: enabled && !_qualityRunning
                              ? () => unawaited(_runGroupQuality(group))
                              : null,
                        ),
                      if (_canAutoApply(group) && _candidates(group).length > 1)
                        ListItem(
                          title: const Text('智能优选 · 测速后自动切换'),
                          subtitle: const Text(
                            '实测当前与候选节点，综合质量至少提升 20% 或当前实测失败时切换',
                          ),
                          onTap: enabled && !_qualityRunning
                              ? () => unawaited(
                                  _runGroupQuality(group, autoApply: true),
                                )
                              : null,
                        ),
                      if (widget.home &&
                          _canAutoApply(group) &&
                          _candidates(group).length > 1)
                        ListItem(
                          title: Text(
                            _continuous.group == group['tag']
                                ? '持续智能优选 · 已开启'
                                : '开启持续智能优选',
                          ),
                          subtitle: const Text(
                            '前台每 15 分钟最多实测 3 个节点；网络变化后重新评估，实际消耗流量',
                          ),
                          onTap: enabled || _continuous.group == group['tag']
                              ? () => _toggleContinuous(group)
                              : null,
                        ),
                      if (group['selectable'] == true)
                        for (final best in [
                          _ranking.recommend(
                            _rows(
                              group['items'],
                            ).map((item) => item['tag'] as String),
                            now: DateTime.now().millisecondsSinceEpoch,
                          ),
                        ].whereType<String>())
                          ListItem(
                            title: Text('实测推荐：$best'),
                            subtitle: const Text('基于本次会话近期带宽、延迟和失败记录 · 点击应用'),
                            onTap: enabled && !_qualityRunning
                                ? () => unawaited(
                                    _select(
                                      group['tag'] as String,
                                      best,
                                      measured: true,
                                    ),
                                  )
                                : null,
                          ),
                      for (final item in _rows(group['items']))
                        ListItem(
                          title: Text(item['tag'] as String),
                          subtitle: Text(
                            item['type'] == 'urltest'
                                ? '内核自动测速组选路 · 可自动重新选择可用节点'
                                : '${item['type']} · ${_delay(item)}',
                          ),
                          onTap: enabled && group['selectable'] == true
                              ? () => unawaited(
                                  _select(
                                    group['tag'] as String,
                                    item['tag'] as String,
                                  ),
                                )
                              : null,
                        ),
                    ],
                    footer: '点击当前组可请求延迟测试；刷新查看返回结果。',
                  ),
              if (proxies && running && outbounds.isNotEmpty)
                generateSection(
                  title: '出站节点 · 点击测试延迟',
                  items: [
                    for (final item in outbounds)
                      ListItem(
                        title: Text(item['tag'] as String),
                        subtitle: Text('${item['type']} · ${_delay(item)}'),
                        onTap: enabled
                            ? () => unawaited(_test(item['tag'] as String))
                            : null,
                      ),
                  ],
                ),
              if (proxies && running && outbounds.isNotEmpty)
                generateSection(
                  title: '出站节点 · 真实测速',
                  items: [
                    for (final item in outbounds)
                      if (_isProxy(item))
                        ListItem(
                          title: Text(item['tag'] as String),
                          subtitle: Text(
                            _latestQuality[item['tag']] == null
                                ? '${item['type']} · 点击进行带宽测试'
                                : '${item['type']} · ↓ ${_bitrate(_latestQuality[item['tag']]?['downloadBps'])} · ${_latestQuality[item['tag']]?['state'] == 'done' ? '完成' : '失败'}',
                          ),
                          onTap: enabled && !_qualityRunning
                              ? () => unawaited(
                                  _startQuality(item['tag'] as String),
                                )
                              : null,
                        ),
                  ],
                ),
              if (showLogs && section != AndroidNativeSection.all)
                generateSection(
                  items: [
                    if (widget.home)
                      ListItem.open(
                        title: Text(l.startupEngine),
                        builder: (_) => const AndroidCoreView(readOnly: false),
                      ),
                    if (section == AndroidNativeSection.tools)
                      const SpeedTestSettingsItem(),
                    ListItem.open(
                      title: Text(l.trafficUsage),
                      builder: (_) => const UsageView(),
                    ),
                    ListItem(
                      title: const Text('刷新节点、流量和日志'),
                      onTap: enabled ? () => unawaited(_refresh()) : null,
                    ),
                  ],
                ),
              if (widget.home && section == AndroidNativeSection.tools)
                const AppAppearanceSettingsSection(),
              if (showLogs && running && snapshot != null)
                generateSection(
                  title: '运行日志',
                  items: [
                    ListItem(
                      title: Text(_showLogs ? '收起日志' : '查看最近日志'),
                      onTap: () => setState(() => _showLogs = !_showLogs),
                    ),
                    if (_showLogs)
                      ListItem(
                        title: SelectableText(
                          logs.isEmpty ? '暂无日志' : logs.join('\n'),
                        ),
                      ),
                  ],
                  footer: '仅显示最近 40 条原生日志，未写入额外日志文件。',
                ),
            ],
          );
        },
      ),
    );
  }
}
