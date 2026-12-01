import 'dart:async';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/route_state.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod/riverpod.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

const _answer = OutboundIpResult(
  url: 'https://www.cloudflare.com/cdn-cgi/trace',
  body: 'ip=2.2.2.2\nloc=US\n',
  chains: ['HK-01'],
  coreEpoch: 1,
  routeVersion: 1,
);

void main() {
  setUpAll(() => registerFallbackValue(const OutboundIpParams(timeout: 0)));

  late _MockCore core;

  setUp(() => core = _MockCore());

  ProviderContainer build({bool proxied = true}) {
    final container = ProviderContainer(
      overrides: [
        routeTrackerProvider.overrideWithBuild(
          (_, _) => RouteState(
            coreEpoch: 1,
            routeVersion: 1,
            hostEpoch: 1,
            proxied: proxied,
            synced: true,
            live: true,
          ),
        ),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
    addTearDown(container.dispose);
    container.listen(outboundIpProbeProvider, (_, _) {});
    return container;
  }

  Future<OutboundIpParams> asked() async {
    await pumpEventQueue();
    return verify(() => core.outboundIp(captureAny())).captured.single
        as OutboundIpParams;
  }

  test(
    'asks the Core for the address the current route exits through',
    () async {
      when(() => core.outboundIp(any())).thenAnswer((_) async => _answer);
      final container = build();

      container.read(outboundIpProbeProvider.notifier).watch(routedOutbound);

      final params = await asked();
      expect(params.proxyName, isEmpty);
      expect(params.urls, ipInfoSources.keys.toList());
      final entry = container
          .read(outboundIpProbeProvider)
          .entryOf(routedOutbound);
      expect(entry.phase, ProbePhase.fresh);
      expect(entry.value?.ip, '2.2.2.2');
    },
  );

  test('pins the direct outbound while the proxy is off', () async {
    when(() => core.outboundIp(any())).thenAnswer((_) async => _answer);
    final container = build(proxied: false);

    container.read(outboundIpProbeProvider.notifier).watch(routedOutbound);

    expect((await asked()).proxyName, directOutbound);
  });

  test('looks a node up through itself', () async {
    when(() => core.outboundIp(any())).thenAnswer((_) async => _answer);
    final container = build();

    container.read(outboundIpProbeProvider.notifier).watch('HK-01');

    expect((await asked()).proxyName, 'HK-01');
    expect(
      container.read(outboundIpProbeProvider).valueOf('HK-01')?.countryCode,
      'US',
    );
  });

  test('the routed answer fills in the node it left through', () async {
    when(() => core.outboundIp(any())).thenAnswer(
      (_) async => const OutboundIpResult(
        url: 'https://www.cloudflare.com/cdn-cgi/trace',
        body: 'ip=2.2.2.2\nloc=US\n',
        chains: ['HK-01', 'Balance', 'Proxy'],
        coreEpoch: 1,
        routeVersion: 1,
        hits: [RouteHit(host: 'www.cloudflare.com:443', exit: 'Balance')],
        nodeHits: [
          RouteHit(
            host: 'www.cloudflare.com:443',
            proxy: 'HK-01',
            exit: 'HK-01',
          ),
        ],
      ),
    );
    final container = build();
    final probe = container.read(outboundIpProbeProvider.notifier);

    probe.watch(routedOutbound);
    await pumpEventQueue();
    probe.watch('HK-01');
    await pumpEventQueue();

    verify(() => core.outboundIp(any())).called(1);
    final entry = container.read(outboundIpProbeProvider).entryOf('HK-01');
    expect(entry.phase, ProbePhase.fresh);
    expect(entry.value?.ip, '2.2.2.2');
    expect(entry.stamp?.hits, const [
      RouteHit(host: 'www.cloudflare.com:443', proxy: 'HK-01', exit: 'HK-01'),
    ]);
  });

  test('a persistent Core error stops after one automatic retry', () async {
    when(() => core.outboundIp(any())).thenAnswer(
      (_) async => const OutboundIpResult(
        error: 'timeout',
        coreEpoch: 1,
        routeVersion: 1,
      ),
    );
    final container = build();
    final probe = container.read(outboundIpProbeProvider.notifier);

    probe.watch(routedOutbound);
    await pumpEventQueue();

    expect(
      container.read(outboundIpProbeProvider).entryOf(routedOutbound).phase,
      ProbePhase.failed,
    );
    verify(() => core.outboundIp(any())).called(2);

    probe.refresh([routedOutbound]);
    await pumpEventQueue();

    verify(() => core.outboundIp(any())).called(2);
  });

  test(
    'a transient failure recovers on the same route without a tap',
    () async {
      var calls = 0;
      when(() => core.outboundIp(any())).thenAnswer((_) async {
        if (++calls == 1) {
          return const OutboundIpResult(
            error: 'timeout',
            coreEpoch: 1,
            routeVersion: 1,
          );
        }
        return _answer;
      });
      final container = build();
      container.read(outboundIpProbeProvider.notifier).watch(routedOutbound);
      await pumpEventQueue();

      expect(calls, 2);
      final params = verify(
        () => core.outboundIp(captureAny()),
      ).captured.cast<OutboundIpParams>();
      expect(params.first.timeout, outboundIpTimeoutDuration.inMilliseconds);
      expect(params.last.timeout, inInclusiveRange(1000, params.first.timeout));
      final entry = container
          .read(outboundIpProbeProvider)
          .entryOf(routedOutbound);
      expect(entry.phase, ProbePhase.fresh);
      expect(entry.value?.ip, '2.2.2.2');
    },
  );

  testWidgets('a stalled Core reply does not hold the dashboard open', (
    tester,
  ) async {
    final reply = Completer<OutboundIpResult>();
    when(() => core.outboundIp(any())).thenAnswer((_) => reply.future);
    final container = build();
    container.read(outboundIpProbeProvider.notifier).watch(routedOutbound);
    ProbePhase phase() =>
        container.read(outboundIpProbeProvider).entryOf(routedOutbound).phase;

    await tester.pump();
    expect(phase(), ProbePhase.probing);
    await tester.pump(outboundIpTimeoutDuration);
    expect(phase(), ProbePhase.probing);
    await tester.pump(const Duration(seconds: 1));
    expect(phase(), ProbePhase.failed);

    reply.complete(_answer);
    await tester.pump();
    expect(phase(), ProbePhase.failed);
    verify(() => core.outboundIp(any())).called(1);
  });

  test('a named node failure does not trigger dashboard retry', () async {
    when(() => core.outboundIp(any())).thenAnswer(
      (_) async => const OutboundIpResult(
        error: 'timeout',
        coreEpoch: 1,
        routeVersion: 1,
      ),
    );
    final container = build();
    container.read(outboundIpProbeProvider.notifier).watch('HK-01');
    await pumpEventQueue();

    verify(() => core.outboundIp(any())).called(1);
    expect(
      container.read(outboundIpProbeProvider).entryOf('HK-01').phase,
      ProbePhase.failed,
    );
  });

  test('a transport timeout also gets one automatic retry', () async {
    var calls = 0;
    when(() => core.outboundIp(any())).thenAnswer((_) async {
      if (++calls == 1) throw TimeoutException('no answer');
      return _answer;
    });
    final container = build();
    container.read(outboundIpProbeProvider.notifier).watch(routedOutbound);
    await pumpEventQueue();

    expect(calls, 2);
    expect(
      container.read(outboundIpProbeProvider).valueOf(routedOutbound)?.ip,
      '2.2.2.2',
    );
  });
}
