import 'dart:async';

import 'package:fl_clash/core/api/core_api.dart';
import 'package:fl_clash/core/api/dto.dart';
import 'package:fl_clash/core/desktop/concord_requests.dart';
import 'package:flutter_test/flutter_test.dart';

class _Api extends Fake implements CoreApi {
  final updates = StreamController<ConnectionUpdate>.broadcast(sync: true);
  final queries =
      StreamController<({List<DnsEntry> entries, int dropped})>.broadcast(
        sync: true,
      );
  final closed = <int>[];

  @override
  Stream<ConnectionUpdate> watchConnections({
    int? maxBatchMs,
    bool counters = true,
  }) => updates.stream;
  @override
  Stream<({List<DnsEntry> entries, int dropped})> watchDns() => queries.stream;
  @override
  Future<void> closeConnections({List<int>? ids}) async => closed.addAll(ids!);

  Future<void> dispose() async {
    await updates.close();
    await queries.close();
  }
}

void main() {
  test(
    'streams connections, traffic and DNS and rejects stale connection IDs',
    () async {
      final api = _Api();
      addTearDown(api.dispose);
      final reset = ConnectionsReset(
        ConnectionSnapshot([
          ConnectionInfo.fromJson({
            'id': 7,
            'start': 1000,
            'network': 'tcp',
            'sourceIp': '127.0.0.1',
            'sourcePort': 1234,
            'destinationPort': 443,
            'host': 'example.org',
            'inboundType': 'mixed',
            'chains': ['DIRECT'],
            'providerChains': <String>[],
            'rule': 'Match',
            'rulePayload': '',
            'upload': 0,
            'download': 0,
          }),
        ]),
      );
      final history = <String>[];
      final feed = ConcordRequests(api);
      feed.listen(
        connections: (opened, counters, closed) {
          history.addAll(opened.map((t) => t.id));
          history.addAll(counters.keys);
          history.addAll(closed);
        },
        dns: (items, dropped) {
          expect(items.single.domain, 'example.org');
          expect(dropped, 2);
        },
        failed: fail,
      );
      api.updates.add(reset);
      final id = feed.active.single.id;
      api.updates.add(
        const ConnectionsChanged(
          ConnectionDelta(
            counters: [ConnectionCounter(id: 7, upload: 33, download: 50)],
          ),
        ),
      );
      expect(feed.active.single.download, 50);
      api.queries.add((
        entries: const [
          DnsEntry(
            domain: 'example.org',
            type: 'A',
            initiator: '',
            upstream: 'local',
            cached: false,
            answers: [],
            rcode: '',
            error: '',
            delay: 1,
            time: 1000,
          ),
        ],
        dropped: 2,
      ));
      await feed.closeOne(id);
      api.updates.add(const ConnectionsChanged(ConnectionDelta(closed: [7])));
      expect(history, [id, id, id]);
      expect(feed.count, 0);
      await feed.dispose();
      expect(api.queries.hasListener, isFalse);
      expect(api.updates.hasListener, isFalse);
      final next = ConcordRequests(api);
      next.listen(connections: (_, _, _) {}, dns: (_, _) {}, failed: fail);
      api.updates.add(reset);
      await next.closeOne(id);
      await next.closeOne('7');
      expect(api.closed, [7]);
      await next.closeOne(next.active.single.id);
      expect(api.closed, [7, 7]);
      await next.dispose();
    },
  );
  test(
    'current DNS completion reports interruption once without closing connections',
    () async {
      final api = _Api();
      final feed = ConcordRequests(api);
      final failures = <String>[];
      feed.listen(
        connections: (_, _, _) {},
        dns: (_, _) {},
        failed: failures.add,
      );
      api.updates.add(const ConnectionsReset(ConnectionSnapshot([])));
      expect(feed.ready, isTrue);
      await api.queries.close();
      expect(failures, ['dns']);
      expect(feed.ready, isTrue);
      api.updates.addError(StateError('connection lost'));
      await api.updates.close();
      expect(failures, ['dns', 'connections']);
      expect(feed.ready, isFalse);
      await feed.dispose();
    },
  );

  test('relisten and dispose retire old feed callbacks', () async {
    final api = _Api();
    final feed = ConcordRequests(api);
    final failures = <String>[];
    final first = <int>[];
    final second = <int>[];
    feed.listen(
      connections: (_, _, _) => first.add(1),
      dns: (_, _) => first.add(2),
      failed: failures.add,
    );
    api.updates.add(const ConnectionsReset(ConnectionSnapshot([])));
    expect(feed.ready, isTrue);
    feed.listen(
      connections: (_, _, _) => second.add(1),
      dns: (_, _) => second.add(2),
      failed: failures.add,
    );
    expect(feed.ready, isFalse);
    api.updates.add(const ConnectionsReset(ConnectionSnapshot([])));
    api.queries.add((entries: [], dropped: 0));
    expect(first, [1]);
    expect(second, [1, 2]);
    expect(feed.ready, isTrue);
    await feed.dispose();
    await api.dispose();
    expect(failures, isEmpty);
    expect(feed.ready, isFalse);
  });
}
