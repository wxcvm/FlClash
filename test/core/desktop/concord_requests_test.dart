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
}
