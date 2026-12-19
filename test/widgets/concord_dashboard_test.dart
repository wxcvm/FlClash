import 'dart:async';

import 'package:fl_clash/core/api/core_api.dart';
import 'package:fl_clash/core/desktop/concord_usage.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/views/config/concord_usage_view.dart';
import 'package:fl_clash/core/api/dto.dart';
import 'package:fl_clash/views/config/concord_dashboard.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

class _Api extends Fake implements CoreApi {
  final traffic = StreamController<TrafficSample>.broadcast();
  final network = StreamController<MeshStatus>.broadcast();
  String? exitNode;

  Future<void> dispose() async {
    await traffic.close();
    await network.close();
  }

  @override
  Stream<TrafficSample> watchTraffic({
    int? intervalMs,
    bool onlyProxy = false,
    bool changesOnly = false,
  }) => traffic.stream;
  @override
  Stream<MeshStatus> watchTailnet() => network.stream;
  @override
  Future<CoreStats> stats({StatsView? view}) async =>
      const CoreStats(rss: 2048);
  @override
  Future<JsonMap?> mitmCertificate() async => null;
  @override
  Future<JsonMap> mitmModuleStatus() async => {};
  @override
  Future<void> setExitNode(String address) async {
    exitNode = address;
  }
}

class _Db extends Fake implements UsageDatabase {
  @override
  Future<Map<int, UsageSum>> days(int from, int to) async => {
    from: const UsageSum(proxyUp: 9, directDown: 25),
  };
  @override
  Future<List<UsageRank>> ranking(
    UsageDimension dimension,
    int from,
    int to, {
    UsageItem? within,
    List<String> terms = const [],
    int? limit,
  }) async => [(name: dimension.name, up: 9, down: 25)];
}

void main() {
  testWidgets(
    'history displays totals and switches dimensions without recording',
    (tester) async {
      final api = _Api();
      addTearDown(api.dispose);
      final recorder = ConcordUsage(api, _Db());
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          child: ConcordUsageView(recorder: recorder),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('代理 9 B'), findsOneWidget);
      expect(find.text('app'), findsOneWidget);
      final change = find.textContaining('按应用排名');
      await tester.ensureVisible(change);
      await tester.pumpAndSettle();
      await tester.tap(change);
      await tester.pumpAndSettle();
      expect(find.text('domain'), findsOneWidget);
      expect(recorder.active, isFalse);
    },
  );
  test('login links must use the Tailscale HTTPS origin', () {
    expect(tailnetLoginUri('https://login.tailscale.com/a/token'), isNotNull);
    for (final url in [
      'http://login.tailscale.com/',
      'https://login.tailscale.com.evil/',
      'https://evil@login.tailscale.com/',
      'https://login.tailscale.com:8080/',
      'file:///tmp/a',
    ]) {
      expect(tailnetLoginUri(url), isNull);
    }
  });
  for (final enabled in [false, true]) {
    testWidgets('dashboard tracks streams and mesh opt-in: $enabled', (
      tester,
    ) async {
      final api = _Api();
      addTearDown(api.dispose);
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          child: ConcordDashboard(api: api, tailscale: enabled),
        ),
      );
      api.traffic.add(
        const TrafficSample(up: 1, down: 2, totalUp: 3, totalDown: 4),
      );
      if (enabled) {
        api.network.add(
          const MeshStatus(
            state: MeshState.running,
            peers: [
              MeshPeer(
                id: 'peer',
                name: 'office',
                online: true,
                exitOption: true,
                addrs: ['100.65.0.1'],
              ),
            ],
          ),
        );
      }
      await tester.pumpAndSettle();
      expect(find.textContaining('累计下载 4 B'), findsOneWidget);
      expect(find.textContaining('驻留内存 2.0 KiB'), findsOneWidget);
      expect(api.network.hasListener, enabled);
      if (enabled) {
        final item = find.text('使用 office 作为出口');
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
        expect(api.exitNode, '100.65.0.1');
      }
      await tester.pumpWidget(const SizedBox.shrink());
      expect(api.traffic.hasListener, isFalse);
      expect(api.network.hasListener, isFalse);
    });
  }
}
