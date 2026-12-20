import 'dart:async';

import 'package:fl_clash/models/models.dart';

import '../api/connection_book.dart';
import '../api/core_api.dart';
import '../api/mapping.dart';

/// Scope numeric RPC ids to the child that issued them. A stale menu must
/// never close a different connection after a restart or engine switch.
class ConcordRequests {
  ConcordRequests(this.api);
  final CoreApi api;
  static int _generation = 0;
  late final String _prefix = 'concord:${++_generation}:';
  final _book = ConnectionBook();
  StreamSubscription<ConnectionUpdate>? _connections;
  StreamSubscription<dynamic>? _dns;
  bool _closed = false;
  bool _ready = false;

  int get count => _book.count;
  bool get ready => _ready && !_closed;
  String _id(Object raw) => '$_prefix$raw';
  TrackerInfo _scoped(TrackerInfo info) => info.copyWith(id: _id(info.id));
  List<TrackerInfo> get active =>
      _book.read().trackers.map(_scoped).toList(growable: false);

  void listen({
    required void Function(
      List<TrackerInfo>,
      Map<String, RequestTraffic>,
      List<String>,
    )
    connections,
    required void Function(List<DnsQuery>, int) dns,
    required void Function(String) failed,
  }) {
    if (_closed) throw StateError('Request feed closed');
    // A new manager can attach to an existing child after a UI restart.
    unawaited(_connections?.cancel());
    unawaited(_dns?.cancel());
    _ready = false;
    _book.clear();
    _connections = api
        .watchConnections(maxBatchMs: 250, counters: true)
        .listen(
          (event) {
            if (_closed) return;
            final change = _book.apply(event);
            _ready = true;
            connections(change.opened.map(_scoped).toList(growable: false), {
              for (final entry in change.counters.entries)
                _id(entry.key): entry.value,
            }, change.closed.map(_id).toList(growable: false));
          },
          onError: (Object _) {
            if (!_closed) failed('connections');
          },
          onDone: () {
            _ready = false;
            if (!_closed) failed('connections');
          },
        );
    _dns = api.watchDns().listen(
      (batch) {
        if (!_closed) {
          dns(
            batch.entries.map(dnsQueryOf).toList(growable: false),
            batch.dropped,
          );
        }
      },
      onError: (Object _) {
        if (!_closed) failed('dns');
      },
    );
  }

  Future<void> closeOne(String id) async {
    if (!ready || !id.startsWith(_prefix)) return;
    final raw = int.tryParse(id.substring(_prefix.length));
    if (raw == null) return;
    await api.closeConnections(ids: [raw]);
  }

  Future<void> dispose() async {
    _closed = true;
    _book.clear();
    await Future.wait([
      if (_connections != null) _connections!.cancel(),
      if (_dns != null) _dns!.cancel(),
    ]);
  }
}
