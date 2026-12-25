import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/core/android_concord.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/features.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/concord_features.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connection_poller.dart';
import 'http_capture.dart';
import 'requests_detail_pane.dart';
import 'topology.dart';

export 'requests_detail_pane.dart' show RequestsSegment;

/// Every connection of this run, open or closed, newest first, and in a
/// segment of their own the DNS queries. The log the Core's events keep is
/// shown as it changes; polling the open connections adds their speeds and
/// settles what the events missed.
class RequestsView extends ConsumerStatefulWidget {
  final ScrollController? scrollController;
  final RequestsSegment segment;
  final ConnectionStatus status;
  final bool initialTopology;
  final Future<List<TrackerInfo>> Function()? connectionsReader;
  final MitmQuery? httpQuery;
  final AndroidConcord? boundAndroid;

  const RequestsView({
    super.key,
    this.scrollController,
    this.segment = RequestsSegment.connections,
    this.status = ConnectionStatus.all,
    this.initialTopology = false,
    this.boundAndroid,
    @visibleForTesting this.connectionsReader,
    @visibleForTesting this.httpQuery,
  });

  @override
  ConsumerState<RequestsView> createState() => _RequestsViewState();
}

class _RequestsViewState extends ConsumerState<RequestsView>
    with
        WidgetsBindingObserver,
        ActivePollingMixin<RequestsView>,
        RouteMotionHoldMixin<RequestsView> {
  final _rows = ConnectionRows();
  var _query = '';
  var _rowsQuery = '';
  final _filters = connectionFilters();
  final _selected = ValueNotifier<String?>(null);
  late final _topology = ValueNotifier(widget.initialTopology);
  late var _segment = widget.segment;
  bool get _showsTopology =>
      _segment == RequestsSegment.connections && _topology.value;

  /// Each segment shown so far, kept as it was left while another shows.
  final _bodies = <RequestsSegment, Widget>{};
  final _kept = <RequestsSegment, Offstage>{};
  final _scrollControllers = <RequestsSegment, ScrollController>{};

  /// Hidden segments that missed a change, brought up to date when shown.
  final _behind = <RequestsSegment>{};
  final _dnsFeed = DnsQueryFeed();
  final _dnsFilters = dnsFilters();
  final _dnsSelected = ValueNotifier<DnsQuery?>(null);
  List<DnsQuery>? _dnsOffered;
  final _httpFeed = HttpRequestFeed();
  final _httpFilters = httpFilters();
  final _httpSelected = ValueNotifier<int?>(null);
  List<MitmExchangeSummary>? _httpOffered;
  var _httpRuns = 0;

  BuildContext? _sheet;

  /// Whether the detail stands beside the list rather than in a sheet.
  var _split = false;
  late final _menuActions = TrackerMenuActions(
    close: _closeConnection,
    onlyApp: _onlyApp,
    hideHost: _hideHost,
  );
  final _poller = ConnectionPoller();

  CoreController get _core => ref.read(coreHandlerProvider);

  bool _boundTracker(TrackerInfo tracker) {
    final bound = widget.boundAndroid;
    if (bound == null) return true;
    final session = bound.readySession;
    if (session == null) return false;
    return tracker.id.startsWith('concord:android:$session:');
  }

  bool _showsHttp(PatchClashConfig state) =>
      rsFeature && widget.boundAndroid == null && httpCapturing(state);
  bool _offersCapture(PatchClashConfig state) =>
      rsFeature && widget.boundAndroid == null && state.mitm.enable;

  /// The dashboard's sheet can show over this page, each refreshing its own.
  late final _refreshTag = (FunctionTag.requests, this);
  late final _dnsRefreshTag = (FunctionTag.dnsQueries, this);

  @override
  void initState() {
    super.initState();
    _rows
      ..addListener(_offerCounts)
      ..addListener(_dropGone);
    _dnsFeed.addListener(_offerDns);
    _httpFeed.addListener(_offerHttp);
    _follow();
    _filters
      ..status = widget.status
      ..addListener(_showWhere);
    if (widget.boundAndroid != null) _showWhere();
    if (_segment == RequestsSegment.http &&
        !_showsHttp(ref.read(patchClashConfigProvider))) {
      _segment = RequestsSegment.connections;
    }
    ref.listenManual(patchClashConfigProvider.select(_showsHttp), (_, shows) {
      if (!shows && _segment == RequestsSegment.http) {
        _setSegment(RequestsSegment.connections);
      }
    });
    ref.listenManual(requestsProvider.select((state) => state.revision), (
      _,
      _,
    ) {
      _dropGone();
      _scheduleRefresh();
    });
    ref.listenManual(patchClashConfigProvider.select(httpCapturing), (
      _,
      capturing,
    ) {
      if (!capturing) {
        _httpSelected.value = null;
        _httpFeed.hovered = false;
      }
    });
    ref.listenManual(coreStatusProvider, (previous, next) {
      if (previous == CoreStatus.connected && next != CoreStatus.connected) {
        _httpFeed.reset();
        _httpSelected.value = null;
      }
    });
    _setDnsQueries(ref.read(dnsQueriesProvider).list);
    ref.listenManual(dnsQueriesProvider.select((state) => state.revision), (
      _,
      _,
    ) {
      throttler.call(_dnsRefreshTag, () {
        if (!mounted) {
          return;
        }
        updateWhenRouteSettled(
          () => _setDnsQueries(ref.read(dnsQueriesProvider).list),
        );
      }, duration: renderThrottleDuration);
    });
  }

  void _followDns() {
    _dnsFeed.following = true;
    _setDnsQueries(ref.read(dnsQueriesProvider).list);
  }

  void _setDnsQueries(List<DnsQuery> dnsQueries) {
    if (_segment != RequestsSegment.dns) {
      _behind.add(RequestsSegment.dns);
      return;
    }
    _dnsFeed.offer(widget.boundAndroid == null ? dnsQueries : const []);
  }

  void _offerDns() {
    final shown = _dnsFeed.items;
    if (identical(shown, _dnsOffered)) {
      return;
    }
    _dnsOffered = shown;
    _dnsFilters.offer(shown);
    final selected = _dnsSelected.value;
    if (selected != null && !shown.any((query) => identical(query, selected))) {
      _dnsSelected.value = null;
    }
  }

  void _offerHttp() {
    final shown = _httpFeed.items;
    if (identical(shown, _httpOffered)) {
      return;
    }
    _httpOffered = shown;
    _httpFilters.offer(shown);
  }

  @override
  void dispose() {
    throttler.cancel(_refreshTag);
    throttler.cancel(_dnsRefreshTag);
    for (final controller in _scrollControllers.values) {
      if (controller != widget.scrollController) {
        controller.dispose();
      }
    }
    _rows.dispose();
    _filters.dispose();
    _selected.dispose();
    _topology.dispose();
    _dnsFeed.dispose();
    _dnsFilters.dispose();
    _dnsSelected.dispose();
    _httpFeed.dispose();
    _httpFilters.dispose();
    _httpSelected.dispose();
    super.dispose();
  }

  @override
  Duration get pollInterval => const Duration(seconds: 1);

  @override
  Future<void> poll(PollGuard isCurrent) async {
    await Future.wait([
      _readConnections(),
      if (_segment == RequestsSegment.http) _readHttp(),
    ]);
  }

  Future<void> _readHttp() async {
    // The isolated profile never inherits Mihomo HTTPS capture.
    if (widget.boundAndroid != null || nativeCoreRuntime.concord != null) {
      return;
    }
    final query =
        widget.httpQuery ??
        (ref.read(coreStatusProvider) == CoreStatus.connected
            ? _core.queryMitmExchanges
            : null);
    if (query == null || !httpCapturing(ref.read(patchClashConfigProvider))) {
      return;
    }
    try {
      await _httpFeed.read(query);
    } catch (error) {
      commonPrint.log(
        'queryMitmExchanges error: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
    if (!mounted) {
      return;
    }
    final restarted = _httpFeed.runs != _httpRuns;
    _httpRuns = _httpFeed.runs;
    final selected = _httpSelected.value;
    if (selected != null &&
        (restarted || !_httpFeed.items.any((item) => item.id == selected))) {
      _httpSelected.value = null;
    }
  }

  Future<void> _readConnections() {
    final bound = widget.boundAndroid;
    if (bound != null && bound.readySession == null) return Future.value();
    return _poller.read(
      ref,
      reader: bound?.connections ?? widget.connectionsReader,
      mounted: () => mounted && (bound == null || bound.readySession != null),
    );
  }

  void _scheduleRefresh() {
    throttler.call(_refreshTag, () {
      if (!mounted) {
        return;
      }
      updateWhenRouteSettled(() {
        if (_segment != RequestsSegment.connections) {
          _behind.add(RequestsSegment.connections);
          return;
        }
        _rows.update(ref.read(requestsProvider));
      });
    }, duration: renderThrottleDuration);
  }

  void _follow() => _rows.follow(ref.read(requestsProvider));

  void _offerCounts() {
    if (widget.boundAndroid == null) {
      _filters.offerCounts(_rows.counts, () => _rows.held);
      return;
    }
    final held = _rows.held.where(_boundTracker).toList();
    _filters.offerCounts({
      ConnectionStatus.all: held.length,
      ConnectionStatus.active: held.where((row) => row.isActive).length,
      ConnectionStatus.failed: held.where((row) => row.failure != null).length,
    }, () => held);
  }

  void _showWhere() {
    _rowsQuery = _query;
    final searched = trackerInfoQueryMatcher(_query);
    final filtered = _filters.shows;
    _rows.showWhere(
      widget.boundAndroid != null
          ? (trackerInfo) =>
                _boundTracker(trackerInfo) &&
                (searched == null || searched(trackerInfo)) &&
                (filtered == null || filtered(trackerInfo))
          : searched == null
          ? filtered
          : filtered == null
          ? searched
          : (trackerInfo) => searched(trackerInfo) && filtered(trackerInfo),
      repeatKeyOf: _filters.mergesRepeats ? trackerRepeatKeyOf : null,
    );
  }

  Future<void> _close(Future<void> Function() close) async {
    await globalState.safeRun(close, title: 'close connections');
    if (mounted) {
      await _readConnections();
    }
    if (mounted) {
      _scheduleRefresh();
    }
  }

  String get _detailTitle => _detailTitleOf(context);

  String _detailTitleOf(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return appLocalizations.details(appLocalizations.connection);
  }

  void _setSegment(RequestsSegment segment) {
    if (segment == _segment) {
      return;
    }
    setState(() => _segment = segment);
    _searchShown();
    final behind = _behind.remove(segment);
    switch (segment) {
      case RequestsSegment.connections when behind:
        _rows.catchUp(ref.read(requestsProvider));
      case RequestsSegment.dns when behind:
        _setDnsQueries(ref.read(dnsQueriesProvider).list);
      case RequestsSegment.http:
        unawaited(_readHttp());
      case RequestsSegment.connections || RequestsSegment.dns:
        break;
    }
  }

  void _openConnection(TrackerInfo trackerInfo) {
    _setSegment(RequestsSegment.connections);
    _setTopology(false);
    _selected.value = trackerInfo.id;
  }

  void _setTopology(bool shown) {
    if (_topology.value == shown) return;
    _selected.value = null;
    _closeSheet();
    setState(() => _topology.value = shown);
  }

  void _search(String query) {
    _query = query;
    _searchShown();
  }

  /// A hidden segment takes the search when shown.
  void _searchShown() {
    switch (_segment) {
      case RequestsSegment.connections:
        if (_rowsQuery != _query) {
          _showWhere();
        }
      case RequestsSegment.dns:
        _dnsFeed.search(_query);
      case RequestsSegment.http:
        _httpFeed.search(_query);
    }
  }

  void _selectDns(DnsQuery dnsQuery) {
    if (ViewScope.isMobileOf(context, listen: false)) {
      showDnsQueryDetail(context, dnsQuery);
      return;
    }
    _dnsSelected.value = _split && identical(_dnsSelected.value, dnsQuery)
        ? null
        : dnsQuery;
    _showSelected();
  }

  void _selectHttp(MitmExchangeSummary exchange) {
    if (ViewScope.isMobileOf(context, listen: false)) {
      showNestedSheet<void>(
        context,
        builder: (_) =>
            MitmExchangeView(id: exchange.id, showsConnection: true),
      );
      return;
    }
    _httpSelected.value = _split && _httpSelected.value == exchange.id
        ? null
        : exchange.id;
    _showSelected();
  }

  void _showSelected() {
    if (!_split && _sheet == null) {
      _openSheet();
    }
  }

  Future<void> _clearDnsCache() async {
    final appLocalizations = context.appLocalizations;
    var cleared = false;
    try {
      await (widget.boundAndroid?.clearDnsCache() ??
          ref.read(androidConcordProvider)?.clearDnsCache() ??
          nativeCoreRuntime.concord?.api.clearDnsCache() ??
          _core.clearDnsCache());
      cleared = true;
    } catch (error) {
      commonPrint.log(
        'clearDnsCache error: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
    if (!mounted) {
      return;
    }
    dialogs.showBanner(
      cleared
          ? appLocalizations.dnsCacheCleared
          : appLocalizations.clearDnsCacheFailed,
      level: cleared ? BannerLevel.success : BannerLevel.error,
    );
  }

  /// Beside the list, choosing the selected row again empties the pane.
  void _select(TrackerInfo trackerInfo) {
    if (_split && _selected.value == trackerInfo.id) {
      _selected.value = null;
      return;
    }
    _selected.value = trackerInfo.id;
    _showSelected();
  }

  /// The selection of the segment shown, which closing the sheet drops.
  Future<void> _openSheet() async {
    final segment = _segment;
    final dnsQuery = _dnsSelected.value;
    final httpId = _httpSelected.value;
    await showNestedSheet<void>(
      context,
      builder: (context) {
        _sheet = context;
        return switch (segment) {
          RequestsSegment.connections => TrackerMenuScope(
            actions: _menuActions,
            child: TrackerClock(
              child: TrackerInfoDetailSheet(
                selected: _selected,
                rows: _rows,
                title: _detailTitle,
              ),
            ),
          ),
          RequestsSegment.dns => DnsQueryDetailSheet(dnsQuery: dnsQuery!),
          RequestsSegment.http => MitmExchangeView(
            id: httpId!,
            showsConnection: true,
          ),
        };
      },
    );
    _sheet = null;
    if (mounted && !_split) {
      _dropSelectionsBut(null);
    }
  }

  void _dropSelectionsBut(RequestsSegment? kept) {
    if (kept != RequestsSegment.connections) {
      _selected.value = null;
    }
    if (kept != RequestsSegment.dns) {
      _dnsSelected.value = null;
    }
    if (kept != RequestsSegment.http) {
      _httpSelected.value = null;
    }
  }

  bool get _hasSelection => switch (_segment) {
    RequestsSegment.connections => _selected.value != null,
    RequestsSegment.dns => _dnsSelected.value != null,
    RequestsSegment.http => _httpSelected.value != null,
  };

  void _closeSheet() {
    final sheet = _sheet;
    if (sheet != null && sheet.mounted) {
      SheetProvider.of(sheet)?.nestedNavigatorPop?.call();
    }
  }

  /// A filtered-out connection stays selected, as the log or the rows still
  /// hold it.
  void _dropGone() {
    final id = _selected.value;
    if (id != null && _infoOf(id) == null) {
      _selected.value = null;
      _closeSheet();
    }
  }

  TrackerInfo? _infoOf(String id) =>
      ref.read(requestsProvider)[id] ?? _rows.heldInfoOf(id);

  void _onlyApp(TrackerInfo trackerInfo) {
    _filters.only(RecordFacetKind.app, trackerInfo.metadata.process);
  }

  void _hideHost(TrackerInfo trackerInfo) {
    final host = trackerInfo.metadata.host;
    _filters.addCondition(
      ConnectionCondition(
        ConnectionField.host,
        host.isNotEmpty ? host : trackerInfo.title,
        excludes: true,
      ),
    );
  }

  Future<void> _closeConnection(TrackerInfo trackerInfo) => _close(
    () =>
        widget.boundAndroid?.closeOne(trackerInfo.id) ??
        ref.read(androidConcordProvider)?.closeOne(trackerInfo.id) ??
        nativeCoreRuntime.closeTrackedConnection(
          trackerInfo.id,
          _core.closeConnection,
        ),
  );

  Future<void> _closeActiveConnections() async {
    final session = nativeCoreRuntime.concord;
    final bound = widget.boundAndroid;
    if (bound != null && bound.readySession == null) return;
    final android = bound ?? ref.read(androidConcordProvider);
    final lineage = ref.read(requestsProvider).lineage;
    final log = ref.read(requestsProvider);
    final count = bound == null
        ? log.activeCount
        : log.list.where((row) => row.isActive && _boundTracker(row)).length;
    if (count == 0) {
      return;
    }
    final appLocalizations = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      title: appLocalizations.closeActiveConnections,
      message: TextSpan(
        text: appLocalizations.closeActiveConnectionsTip(count),
      ),
      confirmText: appLocalizations.close,
      destructive: true,
    );
    if (confirmed == true &&
        mounted &&
        identical(session, nativeCoreRuntime.concord) &&
        (bound != null
            ? bound.readySession != null
            : identical(android, ref.read(androidConcordProvider))) &&
        identical(lineage, ref.read(requestsProvider).lineage)) {
      await _close(
        () =>
            android?.closeAll() ??
            session?.api.closeConnections() ??
            _core.closeConnections(),
      );
    }
  }

  List<PopupMenuItem> _buildMenuItems({
    required bool hasActive,
    required bool offersCapture,
  }) {
    final appLocalizations = context.appLocalizations;
    final section = offersCapture ? const PopupMenuSection() : null;
    return [
      if (offersCapture)
        ...httpCaptureMenuItems(
          ref,
          appLocalizations,
          mitm: ref.watch(
            patchClashConfigProvider.select((state) => state.mitm),
          ),
          isAndroid: system.isAndroid,
        ),
      ...switch (_segment) {
        RequestsSegment.connections => [
          PopupMenuItem(
            label: _showsTopology
                ? appLocalizations.connections
                : topologyTitle(context),
            section: section,
            onPressed: () => _setTopology(!_topology.value),
          ),
          PopupMenuItem(
            label: appLocalizations.closeActiveConnections,
            danger: true,
            section: section,
            onPressed: hasActive ? _closeActiveConnections : null,
          ),
        ],
        RequestsSegment.http => const <PopupMenuItem>[],
        RequestsSegment.dns => [
          PopupMenuItem(
            label: appLocalizations.clearDnsCache,
            section: section,
            onPressed: _clearDnsCache,
          ),
        ],
      },
    ];
  }

  @override
  Widget build(BuildContext context) {
    final hasActive = ref.watch(
      requestsProvider.select(
        (log) => widget.boundAndroid == null
            ? log.activeCount > 0
            : log.list.any((row) => row.isActive && _boundTracker(row)),
      ),
    );
    final showsHttp = ref.watch(patchClashConfigProvider.select(_showsHttp));
    final offersCapture = ref.watch(
      patchClashConfigProvider.select(_offersCapture),
    );
    final body = Stack(
      fit: StackFit.passthrough,
      children: [
        for (final segment in RequestsSegment.values)
          if (segment == _segment || _bodies.containsKey(segment))
            _keptSegment(segment),
      ],
    );
    final mobile = ViewScope.isMobileOf(context);
    return TrackerMenuScope(
      actions: _menuActions,
      child: TrackerClock(
        child: WidthBuilder(
          builder: (context, width) {
            final split = !mobile && !_showsTopology && width >= _splitMinWidth;
            if (split != _split) {
              _split = split;
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => _settleDetail(),
              );
            }
            return _buildPage(
              body,
              split: split,
              hasActive: hasActive,
              showsHttp: showsHttp,
              offersCapture: offersCapture,
            );
          },
        ),
      ),
    );
  }

  /// A hidden segment's list keeps its place and does no work: its clock
  /// stops and the changes it misses wait for it to show.
  Widget _keptSegment(RequestsSegment segment) {
    final shown = segment == _segment;
    if (_kept[segment] case final kept? when kept.offstage != shown) {
      return kept;
    }
    return _kept[segment] = Offstage(
      key: ValueKey(segment),
      offstage: !shown,
      child: ExcludeFocus(
        excluding: !shown,
        child: TickerMode(
          enabled: shown,
          child: _bodies[segment] ??= _buildSegment(segment),
        ),
      ),
    );
  }

  Widget _buildSegment(RequestsSegment segment) {
    final scrollController = _scrollControllers[segment] =
        segment == widget.segment
        ? widget.scrollController ?? sheetScrollController(context)
        : sheetScrollController(context);
    return switch (segment) {
      RequestsSegment.connections => TrackerClock(
        child: RecordFilterScope(
          onFilter: _filters.add,
          child: ValueListenableBuilder<bool>(
            valueListenable: _topology,
            builder: (context, topology, _) => topology
                ? ListenableBuilder(
                    listenable: Listenable.merge([_rows, _rows.traffic]),
                    builder: (context, _) => ConnectionTopology(
                      connections: _rows.shownActive,
                      controller: scrollController,
                      padding: EdgeInsets.only(
                        top: context.contentTopPadding,
                        bottom: 16 + context.bottomInset,
                      ),
                    ),
                  )
                : ListenableBuilder(
                    listenable: _rows,
                    builder: (context, _) =>
                        _buildBody(context, scrollController),
                  ),
          ),
        ),
      ),
      RequestsSegment.http => _buildHttp(scrollController),
      RequestsSegment.dns =>
        widget.boundAndroid != null
            ? NullStatus(
                label: context.appLocalizations.serviceUnavailable,
                illustration: NullStatusIllustration.data,
              )
            : DnsQueryList(
                feed: _dnsFeed,
                filters: _dnsFilters,
                scrollController: scrollController,
                selected: _dnsSelected,
                onSelect: _selectDns,
                onFollow: _followDns,
              ),
    };
  }

  /// The selection moves between the sheet and the pane as the page's width
  /// crosses where the pane fits.
  void _settleDetail() {
    if (!mounted) {
      return;
    }
    if (_split) {
      _closeSheet();
      return;
    }
    _dropSelectionsBut(_segment);
    if (_hasSelection && _sheet == null) {
      _openSheet();
    }
  }

  Widget _buildPage(
    Widget body, {
    required bool split,
    required bool hasActive,
    required bool showsHttp,
    required bool offersCapture,
  }) {
    final mobile = ViewScope.isMobileOf(context);
    final list = mobile
        ? body
        : TrackerSelection(selected: _selected, onSelect: _select, child: body);
    final header = _buildHeader(showsHttp: showsHttp);
    return Scaffold(
      title: PageLabel.requests.label,
      searchState: AppBarSearchState(onSearch: _search),
      header: split ? null : header,
      menuItems: _buildMenuItems(
        hasActive: hasActive,
        offersCapture: offersCapture,
      ),
      body: split ? _buildSplit(header, list) : list,
    );
  }

  /// The bar spans both panes; the list keeps its header to itself, and the
  /// pane beside it starts level with the header.
  Widget _buildSplit(Widget header, Widget list) {
    return Builder(
      builder: (context) {
        final barInset = MediaQuery.paddingOf(context).top;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: _listWidth,
              child: Padding(
                padding: EdgeInsets.only(top: barInset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    header,
                    Expanded(
                      child: MediaQuery.removePadding(
                        context: context,
                        removeTop: true,
                        child: FloatingBarScope(
                          inset: 0,
                          child: TopInsetScope(inset: 0, child: list),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: RequestsDetailPane(
                segment: _segment,
                selected: _selected,
                rows: _rows,
                dnsSelected: _dnsSelected,
                httpSelected: _httpSelected,
                detailTitle: _detailTitle,
                top: _headerTop,
                onOpenConnection: _openConnection,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHeader({required bool showsHttp}) {
    return Padding(
      padding: const EdgeInsets.only(top: _headerTop, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.listInsets.margin,
            ),
            child: SegmentedControl<RequestsSegment>(
              segments: [
                (
                  RequestsSegment.connections,
                  context.appLocalizations.connections,
                ),
                if (showsHttp) (RequestsSegment.http, 'HTTP'),
                (RequestsSegment.dns, 'DNS'),
              ],
              value: _segment,
              onChanged: _setSegment,
            ),
          ),
          switch (_segment) {
            RequestsSegment.connections => ConditionFilterRow(
              controller: _filters,
            ),
            RequestsSegment.http => ConditionFilterRow(
              controller: _httpFilters,
            ),
            RequestsSegment.dns =>
              widget.boundAndroid != null
                  ? const SizedBox.shrink()
                  : ConditionFilterRow(controller: _dnsFilters),
          },
        ],
      ),
    );
  }

  Widget _buildHttp(ScrollController scrollController) {
    return Consumer(
      builder: (context, ref, _) {
        final appLocalizations = context.appLocalizations;
        final hasModule = ref.watch(
          mitmModulesProvider.select(
            (state) => state.value?.any((module) => module.enabled) == true,
          ),
        );
        final noHost = ref.watch(
          patchClashConfigProvider.select(
            (state) => httpCaptureHasNoHost(state, hasModule),
          ),
        );
        return HttpRequestList(
          feed: _httpFeed,
          filters: _httpFilters,
          scrollController: scrollController,
          selected: _httpSelected,
          onSelect: _selectHttp,
          emptyDescription: noHost ? appLocalizations.httpCaptureNoHosts : null,
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, ScrollController scrollController) {
    final appLocalizations = context.appLocalizations;
    return TrackerRepeats(
      counts: _rows.repeats,
      child: RecordFeedView<String>(
        rows: _rows,
        isEmpty: _rows.shownCount == 0,
        isSearching:
            SearchQuery(_query).isNotEmpty || _filters.narrowsPastStatus,
        nullStatus: NullStatus(
          label: _filters.status.emptyLabel(appLocalizations),
          illustration: NullStatusIllustration.connections,
        ),
        controller: scrollController,
        timeAt: (fraction) => _rows.atFraction(fraction)?.start,
        following: _rows.following,
        onStopFollowing: () => _rows.following = false,
        onFollow: _follow,
        onHover: (hovered) => _rows.hovered = hovered,
        itemBuilder: trackerInfoRows(
          _rows,
          detailTitle: _detailTitleOf(context),
          onClose: _closeConnection,
        ),
        addAutomaticKeepAlives: false,
      ),
    );
  }
}

const _listWidth = 392.0;
const _headerTop = 4.0;
final _splitMinWidth = _listWidth + RequestsDetailPane.minWidth;
