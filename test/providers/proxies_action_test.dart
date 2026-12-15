import 'dart:async';

import 'package:drift/native.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/route_state.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/test_profiles.dart';

class MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

const _testUrl = 'http://delay.test';

Group _group(String name, List<Proxy> all) =>
    Group(type: GroupType.Selector, name: name, all: all);

const _proxy = Proxy(name: 'HK-01', type: 'ss');

Profile _selectedProfile(String proxyName) => Profile(
  id: 1,
  autoUpdateDuration: Duration.zero,
  selectedMap: {'Proxy': proxyName},
);

final _delayKey = delayTestKey(_testUrl, 'HK-01');

TestDelayParams _delayTest(String testUrl, [String? proxyName]) {
  var matcher = isA<TestDelayParams>().having(
    (params) => params.testUrl,
    'testUrl',
    testUrl,
  );
  if (proxyName != null) {
    matcher = matcher.having(
      (params) => params.proxyName,
      'proxyName',
      proxyName,
    );
  }
  return any(that: matcher);
}

ProviderContainer _delayContainer(ProviderContainer Function() build) {
  final container = build();
  container.read(patchClashConfigProvider.notifier).value =
      const PatchClashConfig(testUrl: _testUrl);
  return container;
}

ExternalProvider _provider(String name, {int count = 1}) => ExternalProvider(
  name: name,
  type: 'Proxy',
  count: count,
  vehicleType: 'HTTP',
  updateAt: DateTime.utc(2026),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockCoreHandlerInterface core;

  setUpAll(() async {
    registerFallbackValue(
      const ChangeProxyParams(groupName: 'G', proxyName: 'P'),
    );
    registerFallbackValue(
      const TestDelayParams(proxyName: 'P', testUrl: 'U', timeout: 0),
    );
    core = MockCoreHandlerInterface();
    loadAppLocalizations(const Locale('en'));
  });

  setUp(() => reset(core));

  ProviderContainer buildContainer({Profile? profile}) {
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        profilesProvider.overrideWith(() => TestProfiles([?profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile?.id),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  ProxiesAction actionOf(ProviderContainer container) =>
      container.read(proxiesActionProvider.notifier);

  ProviderContainer runningContainer() {
    final container = buildContainer();
    container.read(initProvider.notifier).value = true;
    container.read(runTimeProvider.notifier).value = 1;
    return container;
  }

  group('network change', () {
    test(
      'a new route version fences overlapping probes on the same host',
      () async {
        final pending = Completer<Delay>();
        var calls = 0;
        when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer((_) async {
          if (++calls == 1) return pending.future;
          return const Delay(name: 'HK-01', url: _testUrl, value: 19);
        });
        final container = _delayContainer(buildContainer);
        final route = container.read(routeTrackerProvider.notifier);
        route.applySnapshot(const RouteSnapshot(coreEpoch: 1, routeVersion: 1));
        final action = actionOf(container);
        final first = action.proxyDelayTest(_proxy);
        final joined = action.delayTest(const [_proxy]);
        expect(calls, 1);
        route.applySnapshot(const RouteSnapshot(coreEpoch: 1, routeVersion: 2));
        expect(container.read(pendingDelayTestsProvider), isEmpty);
        await action.proxyDelayTest(_proxy);
        pending.complete(const Delay(name: 'HK-01', url: _testUrl, value: 999));
        await Future.wait([first, joined]);
        expect(calls, 2);
        expect(container.read(delayDataSourceProvider)[_testUrl]?['HK-01'], 19);
        expect(container.read(pendingDelayTestsProvider), isEmpty);
      },
    );

    test('discards delay results from the previous path', () async {
      final release = Completer<Delay>();
      when(
        () => core.testDelay(_delayTest(_testUrl, 'HK-01')),
      ).thenAnswer((_) => release.future);
      final container = _delayContainer(buildContainer);
      final action = actionOf(container);
      final run = action.proxyDelayTest(_proxy);
      expect(container.read(pendingDelayTestsProvider), isNotEmpty);

      action.onAutoSpeedNetworkChange(false);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
      release.complete(const Delay(name: 'HK-01', url: _testUrl, value: 128));
      await run;

      expect(container.read(delayDataSourceProvider)[_testUrl]?['HK-01'], null);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('stops active download testing when the path changes', () async {
      final release = Completer<Map<String, dynamic>>();
      when(() => core.testSpeed('HK-01')).thenAnswer((_) => release.future);
      when(core.stopSpeedTests).thenAnswer((_) async {});
      when(core.stopDelayTests).thenAnswer((_) async {});
      final container = buildContainer();
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      final action = actionOf(container);
      final run = action.testProxyDownloadSpeed(_proxy);
      await Future<void>.delayed(Duration.zero);
      verify(() => core.testSpeed('HK-01')).called(1);

      action.onAutoSpeedNetworkChange(false);
      verify(core.stopSpeedTests).called(1);
      release.complete({'bytes-per-second': 1024});
      await run;
    });

    test('does not send a stop command without active downloads', () {
      final container = buildContainer();
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      actionOf(container).onAutoSpeedNetworkChange(true);
      verifyNever(core.stopSpeedTests);
    });
  });

  group('updateGroups', () {
    test(
      'refresh bursts keep one read in flight and publish only the latest',
      () async {
        final first = Completer<ProxiesData>();
        var reads = 0;
        ProxiesData data(String name) => ProxiesData(
          all: [name],
          proxies: {
            name: {'type': 'Selector', 'name': name, 'all': <String>[]},
          },
        );
        when(core.getProxies).thenAnswer((_) async {
          if (++reads == 1) return first.future;
          return data('new');
        });
        final container = buildContainer();
        final action = actionOf(container);
        final published = <String>[];
        container.listen(
          groupsProvider,
          (_, next) => published.addAll(next.map((g) => g.name)),
        );
        final requests = List.generate(30, (_) => action.updateGroups());
        expect(reads, 1);
        first.complete(data('old'));
        await Future.wait(requests);
        expect(reads, 2);
        expect(published, ['new']);
      },
    );

    test('publishes the groups derived from core proxy data', () async {
      when(core.getProxies).thenAnswer(
        (_) async => ProxiesData(
          all: const ['Proxy', 'Direct'],
          proxies: Map<String, dynamic>.from({
            'Proxy': Map<String, dynamic>.from({
              'name': 'Proxy',
              'type': 'Selector',
              'now': 'HK-01',
              'all': ['HK-01'],
            }),
            'Direct': Map<String, dynamic>.from({
              'name': 'Direct',
              'type': 'Direct',
            }),
            'HK-01': Map<String, dynamic>.from({'name': 'HK-01', 'type': 'ss'}),
          }),
        ),
      );
      final container = buildContainer();

      await actionOf(container).updateGroups();

      final groups = container.read(groupsProvider);
      expect(groups.map((group) => group.name), ['Proxy']);
      expect(groups.single.all.map((proxy) => proxy.name), ['HK-01']);
    });

    test(
      'publishes the groups once a retry succeeds after core throws',
      () async {
        var attempt = 0;
        when(core.getProxies).thenAnswer((_) async {
          attempt++;
          if (attempt == 1) {
            throw StateError('core down');
          }
          return ProxiesData(
            all: const ['Proxy', 'Direct'],
            proxies: Map<String, dynamic>.from({
              'Proxy': Map<String, dynamic>.from({
                'name': 'Proxy',
                'type': 'Selector',
                'now': 'HK-01',
                'all': ['HK-01'],
              }),
              'Direct': Map<String, dynamic>.from({
                'name': 'Direct',
                'type': 'Direct',
              }),
              'HK-01': Map<String, dynamic>.from({
                'name': 'HK-01',
                'type': 'ss',
              }),
            }),
          );
        });
        final container = buildContainer();

        await actionOf(container).updateGroups();

        final groups = container.read(groupsProvider);
        expect(groups.map((group) => group.name), ['Proxy']);
        verify(core.getProxies).called(2);
      },
    );

    test(
      'clears the groups once retry is exhausted after core throws',
      () async {
        when(core.getProxies).thenThrow(StateError('core down'));
        final container = buildContainer();
        container.read(groupsProvider.notifier).value = [
          _group('Stale', const []),
        ];

        await actionOf(container).updateGroups();

        expect(container.read(groupsProvider), isEmpty);
        verify(core.getProxies).called(3);
      },
    );

    test('a core status change alone does not clear the groups', () {
      final container = buildContainer();
      actionOf(container);
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      container.read(groupsProvider.notifier).value = [
        _group('Stale', const []),
      ];

      container.read(coreStatusProvider.notifier).value =
          CoreStatus.disconnected;

      expect(container.read(groupsProvider).map((group) => group.name), [
        'Stale',
      ]);
    });
  });

  group('changeProxy', () {
    setUp(() {
      when(
        () => core.changeProxy(any()),
      ).thenAnswer((_) async => const ChangeProxyResult(changed: true));
      when(core.closeConnections).thenAnswer((_) async => true);
      when(core.resetConnections).thenAnswer((_) async => true);
    });

    test('closes connections when enabled', () async {
      final container = runningContainer();
      container.read(appSettingProvider.notifier).value = const AppSettingProps(
        closeConnections: true,
      );

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      verify(
        () => core.changeProxy(
          const ChangeProxyParams(groupName: 'Proxy', proxyName: 'HK-01'),
        ),
      ).called(1);
      verify(core.closeConnections).called(1);
      verifyNever(core.resetConnections);
    });

    test('resets connections instead when the setting is off', () async {
      final container = buildContainer();
      container.read(appSettingProvider.notifier).value = const AppSettingProps(
        closeConnections: false,
      );

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      verify(core.resetConnections).called(1);
      verifyNever(core.closeConnections);
    });

    test('a failing connection reset does not fail the switch', () async {
      when(core.closeConnections).thenThrow(
        const CoreMethodException(
          code: 'transport_disconnected',
          message: 'Core RPC client is closed',
        ),
      );
      final container = buildContainer(profile: _selectedProfile('HK-00'));
      container.read(appSettingProvider.notifier).value = const AppSettingProps(
        closeConnections: true,
      );

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      verify(core.closeConnections).called(1);
      expect(container.read(currentProfileProvider)?.selectedMap, {
        'Proxy': 'HK-01',
      });
      expect(container.read(routeTrackerProvider).picks, 1);
    });

    test('skips the connection reset when the switch itself fails', () async {
      when(() => core.changeProxy(any())).thenThrow(StateError('core down'));
      final container = runningContainer();

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      verifyNever(core.closeConnections);
      verifyNever(core.resetConnections);
    });

    test(
      'skips the connection reset when the Core reports no change',
      () async {
        when(
          () => core.changeProxy(any()),
        ).thenAnswer((_) async => const ChangeProxyResult(changed: false));
        final container = runningContainer();

        await actionOf(
          container,
        ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

        verifyNever(core.closeConnections);
        verifyNever(core.resetConnections);
        expect(container.read(routeTrackerProvider).picks, 0);
      },
    );

    test('rolls the selection back when the Core answers a message', () async {
      when(() => core.changeProxy(any())).thenAnswer(
        (_) async => const ChangeProxyResult(message: 'proxy not exist'),
      );
      final container = buildContainer(profile: _selectedProfile('HK-00'));

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      verifyNever(core.closeConnections);
      expect(container.read(currentProfileProvider)?.selectedMap, {
        'Proxy': 'HK-00',
      });
    });

    test('commits the selection the Core accepted', () async {
      final container = buildContainer(profile: _selectedProfile('HK-00'));

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      expect(container.read(currentProfileProvider)?.selectedMap, {
        'Proxy': 'HK-01',
      });
    });

    test('rolls the selection back when the switch fails', () async {
      when(() => core.changeProxy(any())).thenThrow(StateError('core down'));
      final container = buildContainer(profile: _selectedProfile('HK-00'));

      await actionOf(
        container,
      ).changeProxy(groupName: 'Proxy', proxyName: 'HK-01');

      expect(container.read(currentProfileProvider)?.selectedMap, {
        'Proxy': 'HK-00',
      });
    });

    test(
      'rolls back to the last selection the Core applied, not the last tap',
      () async {
        when(() => core.changeProxy(any())).thenThrow(StateError('core down'));
        final container = buildContainer(profile: _selectedProfile('HK-00'));
        final action = actionOf(container);

        action.changeProxyDebounce('Proxy', 'HK-01');
        action.changeProxyDebounce('Proxy', 'HK-02');
        expect(container.read(currentProfileProvider)?.selectedMap, {
          'Proxy': 'HK-02',
        });

        await action.changeProxy(groupName: 'Proxy', proxyName: 'HK-02');

        expect(container.read(currentProfileProvider)?.selectedMap, {
          'Proxy': 'HK-00',
        });
        debouncer.cancel((FunctionTag.changeProxy, 'Proxy'));
      },
    );
  });

  group('proxyDelayTest', () {
    test('marks the node pending while it runs, then records it', () async {
      late ProviderContainer container;
      final observed = <bool>[];
      when(() => core.testDelay(_delayTest(_testUrl, 'HK-01'))).thenAnswer((
        _,
      ) async {
        observed.add(
          container.read(pendingDelayTestsProvider).containsKey(_delayKey),
        );
        return const Delay(name: 'HK-01', url: _testUrl, value: 128);
      });
      container = _delayContainer(buildContainer);

      await actionOf(container).proxyDelayTest(_proxy);

      expect(observed, [true]);
      expect(container.read(delayDataSourceProvider)[_testUrl]?['HK-01'], 128);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test(
      'a late result from a different test budget cannot overwrite a newer measurement',
      () async {
        final earlier = Completer<Delay>();
        final newer = Completer<Delay>();
        var calls = 0;
        when(
          () => core.testDelay(_delayTest(_testUrl, 'HK-01')),
        ).thenAnswer((_) => ++calls == 1 ? earlier.future : newer.future);
        final container = _delayContainer(buildContainer);
        final action = actionOf(container);

        final first = action.proxyDelayTest(_proxy);
        container
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(delayTestTimeout: 2000));
        final second = action.proxyDelayTest(_proxy);
        expect(calls, 2);

        newer.complete(const Delay(name: 'HK-01', url: _testUrl, value: 56));
        await second;
        earlier.complete(const Delay(name: 'HK-01', url: _testUrl, value: 900));
        await first;

        expect(container.read(delayDataSourceProvider)[_testUrl]?['HK-01'], 56);
        expect(container.read(pendingDelayTestsProvider), isEmpty);
      },
    );

    test('keeps the last measurement when the Core does not answer', () async {
      when(
        () => core.testDelay(_delayTest(_testUrl, 'HK-01')),
      ).thenThrow(TimeoutException('no answer'));
      final container = _delayContainer(buildContainer);
      container
          .read(delayDataSourceProvider.notifier)
          .setDelay(const Delay(name: 'HK-01', url: _testUrl, value: 42));

      await actionOf(container).proxyDelayTest(_proxy);

      expect(container.read(delayDataSourceProvider)[_testUrl]?['HK-01'], 42);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('falls back to untested when a throwing call had no value', () async {
      when(
        () => core.testDelay(_delayTest(_testUrl, 'HK-01')),
      ).thenThrow(StateError('channel is gone'));
      final container = _delayContainer(buildContainer);

      await actionOf(container).proxyDelayTest(_proxy);

      expect(container.read(delayDataSourceProvider)[_testUrl]?['HK-01'], null);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('does nothing when the resolved proxy name is empty', () async {
      final container = buildContainer();

      await actionOf(container).proxyDelayTest(const Proxy(name: '', type: ''));

      expect(container.read(delayDataSourceProvider), isEmpty);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
      verifyNever(() => core.testDelay(any()));
    });
  });

  group('delayTest', () {
    test('measures every proxy and bumps the sort counter', () async {
      when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer(
        (invocation) async => Delay(
          name:
              (invocation.positionalArguments[0] as TestDelayParams).proxyName,
          url: _testUrl,
          value: 10,
        ),
      );
      final container = _delayContainer(buildContainer);
      final before = container.read(sortNumProvider);

      await actionOf(
        container,
      ).delayTest(const [_proxy, Proxy(name: 'HK-02', type: 'ss')]);

      final delays = container.read(delayDataSourceProvider)[_testUrl];
      expect(delays?['HK-01'], 10);
      expect(delays?['HK-02'], 10);
      expect(container.read(sortNumProvider), before + 1);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test(
      'first recovered sample opens a bounded retry wave immediately',
      () async {
        final calls = <String, int>{};
        var active = 0;
        var peakRetry = 0;
        when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer((
          invocation,
        ) async {
          final name =
              (invocation.positionalArguments[0] as TestDelayParams).proxyName;
          final count = calls.update(
            name,
            (value) => value + 1,
            ifAbsent: () => 1,
          );
          if (count == 2) {
            active++;
            if (active > peakRetry) peakRetry = active;
            await Future<void>.delayed(Duration.zero);
            active--;
          }
          return Delay(name: name, url: _testUrl, value: count == 1 ? -1 : 42);
        });
        final container = _delayContainer(buildContainer);
        final proxies = List.generate(
          8,
          (index) => Proxy(name: 'HK-$index', type: 'ss'),
        );

        await actionOf(container).delayTest(proxies);

        expect(calls.values, everyElement(2));
        expect(peakRetry, 4);
        expect(
          container.read(delayDataSourceProvider)[_testUrl]!.values,
          everyElement(42),
        );
        expect(container.read(pendingDelayTestsProvider), isEmpty);
      },
    );

    test(
      'mixed batch retries only failed nodes when a sample recovers',
      () async {
        final calls = <String, int>{};
        when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer((
          invocation,
        ) async {
          final name =
              (invocation.positionalArguments[0] as TestDelayParams).proxyName;
          final count = calls.update(
            name,
            (value) => value + 1,
            ifAbsent: () => 1,
          );
          if (name == 'HK-7') throw TimeoutException('no answer');
          final healthy = name == 'HK-0' || name == 'HK-1';
          return Delay(
            name: name,
            url: _testUrl,
            value: healthy ? 10 : (count == 1 ? -2 : 42),
          );
        });
        final container = _delayContainer(buildContainer);
        await actionOf(container).delayTest(
          List.generate(8, (index) => Proxy(name: 'HK-$index', type: 'ss')),
        );

        expect(calls['HK-0'], 1);
        expect(calls['HK-1'], 1);
        expect(calls['HK-7'], 1);
        final delays = container.read(delayDataSourceProvider)[_testUrl]!;
        for (var i = 2; i < 7; i++) {
          expect(calls['HK-$i'], 2);
          expect(delays['HK-$i'], 42);
        }
        expect(delays['HK-0'], 10);
        expect(delays['HK-7'], isNull);
        expect(container.read(pendingDelayTestsProvider), isEmpty);
      },
    );

    test(
      'a slow protocol does not hide recovered nodes in a mixed batch',
      () async {
        final calls = <String, int>{};
        when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer((
          invocation,
        ) async {
          final name =
              (invocation.positionalArguments[0] as TestDelayParams).proxyName;
          final count = calls.update(
            name,
            (value) => value + 1,
            ifAbsent: () => 1,
          );
          return Delay(
            name: name,
            url: _testUrl,
            value: switch (name) {
              'already up' => 10,
              'recovered sample' ||
              'recovered in the wave' when count > 1 => 42,
              _ => delayTimedOutValue,
            },
          );
        });
        final container = _delayContainer(buildContainer);
        await actionOf(container).delayTest(const [
          Proxy(name: 'already up', type: 'vless'),
          Proxy(name: 'still down 1', type: 'vless'),
          Proxy(name: 'still down 2', type: 'vless'),
          Proxy(name: 'still down 3', type: 'vless'),
          Proxy(name: 'recovered sample', type: 'hysteria2'),
          Proxy(name: 'recovered in the wave', type: 'hysteria2'),
        ]);

        expect(calls['already up'], 1);
        expect(calls['recovered sample'], 2);
        expect(calls['recovered in the wave'], 2);
        final delays = container.read(delayDataSourceProvider)[_testUrl]!;
        expect(delays['still down 1'], delayTimedOutValue);
        expect(delays['recovered sample'], 42);
        expect(delays['recovered in the wave'], 42);
        expect(container.read(pendingDelayTestsProvider), isEmpty);
      },
    );

    test('mixed batches retry every failed node exactly once', () async {
      final calls = <String, int>{};
      when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer((
        invocation,
      ) async {
        final name =
            (invocation.positionalArguments[0] as TestDelayParams).proxyName;
        calls.update(name, (value) => value + 1, ifAbsent: () => 1);
        return Delay(
          name: name,
          url: _testUrl,
          value: name == 'HK-0' ? 10 : -2,
        );
      });
      final container = _delayContainer(buildContainer);
      await actionOf(container).delayTest(
        List.generate(8, (index) => Proxy(name: 'HK-$index', type: 'ss')),
      );
      expect(calls.values.where((count) => count == 2), hasLength(7));
      expect(calls['HK-0'], 1);
      expect(container.read(delayDataSourceProvider)[_testUrl]?['HK-7'], -2);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('a repeated timeout stops serial retry sampling', () async {
      var calls = 0;
      when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer((
        invocation,
      ) async {
        calls++;
        final name =
            (invocation.positionalArguments[0] as TestDelayParams).proxyName;
        return Delay(name: name, url: _testUrl, value: -1);
      });
      final container = _delayContainer(buildContainer);
      await actionOf(container).delayTest(
        List.generate(8, (index) => Proxy(name: 'HK-$index', type: 'ss')),
      );
      expect(calls, 9);
      expect(
        container.read(delayDataSourceProvider)[_testUrl]!.values,
        everyElement(-1),
      );
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('an all-red batch samples another protocol after a timeout', () async {
      final calls = <String, int>{};
      when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer((
        invocation,
      ) async {
        final name =
            (invocation.positionalArguments[0] as TestDelayParams).proxyName;
        final count = calls.update(
          name,
          (value) => value + 1,
          ifAbsent: () => 1,
        );
        return Delay(
          name: name,
          url: _testUrl,
          value: name == 'UDP node' && count > 1 ? 28 : delayTimedOutValue,
        );
      });
      final container = _delayContainer(buildContainer);
      await actionOf(container).delayTest(const [
        Proxy(name: 'TCP node', type: 'ss'),
        Proxy(name: 'UDP node', type: 'hysteria2'),
      ]);
      expect(calls, {'TCP node': 2, 'UDP node': 2});
      expect(
        container.read(delayDataSourceProvider)[_testUrl]?['UDP node'],
        28,
      );
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    for (final recover in [true, false]) {
      test(
        recover
            ? 'late recovery retries nodes skipped by the serial timeout gate'
            : 'without recovery the serial timeout gate still skips those nodes',
        () async {
          final calls = <String, int>{};
          when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer((
            invocation,
          ) async {
            final name = (invocation.positionalArguments[0] as TestDelayParams)
                .proxyName;
            final count = calls.update(
              name,
              (value) => value + 1,
              ifAbsent: () => 1,
            );
            return Delay(
              name: name,
              url: _testUrl,
              value: switch (name) {
                'TCP skipped' when count > 1 => 35,
                'UDP late' when recover && count > 1 => 28,
                'UDP sample' || 'UDP late' => -2,
                _ => delayTimedOutValue,
              },
            );
          });
          final container = _delayContainer(buildContainer);
          await actionOf(container).delayTest(const [
            Proxy(name: 'TCP sample', type: 'ss'),
            Proxy(name: 'TCP skipped', type: 'ss'),
            Proxy(name: 'UDP sample', type: 'hysteria2'),
            Proxy(name: 'UDP late', type: 'hysteria2'),
          ]);

          expect(calls, {
            'TCP sample': 2,
            'TCP skipped': recover ? 2 : 1,
            'UDP sample': 2,
            'UDP late': 2,
          });
          final delays = container.read(delayDataSourceProvider)[_testUrl]!;
          expect(delays['TCP skipped'], recover ? 35 : delayTimedOutValue);
          expect(delays['UDP late'], recover ? 28 : -2);
          expect(container.read(pendingDelayTestsProvider), isEmpty);
        },
      );
    }

    test('network change during all-red retry drops stale results', () async {
      final retry = Completer<Delay>();
      final entered = Completer<void>();
      var calls = 0;
      when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer((
        invocation,
      ) async {
        final name =
            (invocation.positionalArguments[0] as TestDelayParams).proxyName;
        if (++calls == 3) {
          entered.complete();
          return retry.future;
        }
        return Delay(name: name, url: _testUrl, value: -1);
      });
      final container = _delayContainer(buildContainer);
      final action = actionOf(container);
      final run = action.delayTest(const [
        _proxy,
        Proxy(name: 'HK-02', type: 'ss'),
      ]);
      await entered.future;
      action.onAutoSpeedNetworkChange(false);
      retry.complete(const Delay(name: 'HK-01', url: _testUrl, value: 42));
      await run;
      expect(calls, 3);
      expect(container.read(delayDataSourceProvider)[_testUrl]?['HK-01'], -1);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('lands a run of quick results in batches, not one per node', () async {
      when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer(
        (invocation) async => Delay(
          name:
              (invocation.positionalArguments[0] as TestDelayParams).proxyName,
          url: _testUrl,
          value: 10,
        ),
      );
      final container = _delayContainer(buildContainer);
      var delayChanges = 0;
      var pendingChanges = 0;
      container.listen(delayDataSourceProvider, (_, _) => delayChanges++);
      container.listen(pendingDelayTestsProvider, (_, _) => pendingChanges++);
      final proxies = List.generate(
        1000,
        (index) => Proxy(name: 'HK-$index', type: 'ss'),
      );

      await actionOf(container).delayTest(proxies);

      expect(
        container.read(delayDataSourceProvider)[_testUrl],
        hasLength(1000),
      );
      expect(container.read(pendingDelayTestsProvider), isEmpty);
      expect(delayChanges, 1);
      expect(pendingChanges, lessThanOrEqualTo(2));
    });

    test(
      'marks only nodes the pool runs as running, the rest queued',
      () async {
        final answers = <String, Completer<Delay>>{};
        when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer(
          (invocation) => answers
              .putIfAbsent(
                (invocation.positionalArguments[0] as TestDelayParams)
                    .proxyName,
                Completer<Delay>.new,
              )
              .future,
        );
        final container = _delayContainer(buildContainer);
        final proxies = List.generate(
          maxConcurrentDelayTests + 1,
          (index) => Proxy(name: 'HK-$index', type: 'ss'),
        );
        DelayTestPhase? phaseOf(int index) => container.read(
          pendingDelayTestsProvider,
        )[delayTestKey(_testUrl, 'HK-$index')];

        final run = actionOf(container).delayTest(proxies);

        expect(phaseOf(0), DelayTestPhase.running);
        expect(phaseOf(maxConcurrentDelayTests - 1), DelayTestPhase.running);
        expect(phaseOf(maxConcurrentDelayTests), DelayTestPhase.queued);

        answers['HK-0']!.completeError(TimeoutException('no answer'));
        await Future<void>.delayed(renderThrottleDuration * 2);

        expect(phaseOf(0), isNull);
        expect(phaseOf(maxConcurrentDelayTests), DelayTestPhase.running);

        for (final answer in answers.values) {
          if (!answer.isCompleted) {
            answer.completeError(TimeoutException('no answer'));
          }
        }
        await run;

        expect(container.read(pendingDelayTestsProvider), isEmpty);
      },
    );

    test('probes a node that appears twice only once', () async {
      when(() => core.testDelay(_delayTest(_testUrl, 'HK-01'))).thenAnswer(
        (_) async => const Delay(name: 'HK-01', url: _testUrl, value: 10),
      );
      final container = _delayContainer(buildContainer);

      await actionOf(container).delayTest(const [_proxy, _proxy]);

      verify(() => core.testDelay(_delayTest(_testUrl, 'HK-01'))).called(1);
    });

    test(
      'overlapping page and single-node tests share only the in-flight request',
      () async {
        final firstAnswer = Completer<Delay>();
        var calls = 0;
        when(() => core.testDelay(_delayTest(_testUrl, 'HK-01'))).thenAnswer((
          _,
        ) {
          calls++;
          return calls == 1
              ? firstAnswer.future
              : Future.value(
                  const Delay(name: 'HK-01', url: _testUrl, value: -1),
                );
        });
        final container = _delayContainer(buildContainer);
        final action = actionOf(container);
        final bulk = action.delayTest(const [_proxy]);
        final single = action.proxyDelayTest(_proxy);
        expect(calls, 1);
        firstAnswer.complete(
          const Delay(name: 'HK-01', url: _testUrl, value: 10),
        );
        await Future.wait([bulk, single]);
        expect(container.read(pendingDelayTestsProvider), isEmpty);
        expect(container.read(delayDataSourceProvider)[_testUrl]?['HK-01'], 10);

        await action.proxyDelayTest(_proxy);
        expect(calls, 2);
        expect(container.read(delayDataSourceProvider)[_testUrl]?['HK-01'], -1);
      },
    );

    test('passes the delay test timeout setting to the core', () async {
      when(() => core.testDelay(_delayTest(_testUrl, 'HK-01'))).thenAnswer(
        (_) async => const Delay(name: 'HK-01', url: _testUrl, value: 10),
      );
      final container = _delayContainer(buildContainer);
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(delayTestTimeout: 2000));

      await actionOf(container).delayTest(const [_proxy]);

      verify(
        () => core.testDelay(
          const TestDelayParams(
            proxyName: 'HK-01',
            testUrl: _testUrl,
            timeout: 2000,
          ),
        ),
      ).called(1);
    });

    test('testing groups probes a shared node once per test URL', () async {
      const otherUrl = 'http://other.test';
      when(() => core.testDelay(any())).thenAnswer(
        (invocation) async => Delay(
          url: (invocation.positionalArguments[0] as TestDelayParams).testUrl,
          name:
              (invocation.positionalArguments[0] as TestDelayParams).proxyName,
          value: 10,
        ),
      );
      final container = _delayContainer(buildContainer);
      final before = container.read(sortNumProvider);

      await actionOf(container).delayTestGroups([
        _group('A', const [_proxy]),
        _group('B', const [_proxy, Proxy(name: 'HK-02', type: 'ss')]),
        const Group(
          type: GroupType.URLTest,
          name: 'C',
          testUrl: otherUrl,
          all: [_proxy],
        ),
      ]);

      verify(() => core.testDelay(_delayTest(_testUrl, 'HK-01'))).called(1);
      verify(() => core.testDelay(_delayTest(_testUrl, 'HK-02'))).called(1);
      verify(() => core.testDelay(_delayTest(otherUrl, 'HK-01'))).called(1);
      expect(container.read(sortNumProvider), before + 1);
    });

    test(
      'testing a page group probes the nodes the timeout filter hides',
      () async {
        when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer(
          (invocation) async => Delay(
            name: (invocation.positionalArguments[0] as TestDelayParams)
                .proxyName,
            url: _testUrl,
            value: 10,
          ),
        );
        final container = _delayContainer(buildContainer);
        container
            .read(groupsProvider.notifier)
            .update(
              (_) => [
                _group('Proxy', const [
                  _proxy,
                  Proxy(name: 'HK-02', type: 'ss'),
                  Proxy(name: 'JP-01', type: 'ss'),
                ]),
              ],
            );
        container
            .read(delayDataSourceProvider.notifier)
            .setDelay(const Delay(url: _testUrl, name: 'HK-02', value: -1));
        container
            .read(proxiesStyleSettingProvider.notifier)
            .update((state) => state.copyWith(hideTimeoutProxies: true));
        container.read(queryProvider(QueryTag.proxies).notifier).value = 'HK';

        await actionOf(container).delayTestPageGroup('Proxy');

        verify(() => core.testDelay(_delayTest(_testUrl, 'HK-01'))).called(1);
        verify(() => core.testDelay(_delayTest(_testUrl, 'HK-02'))).called(1);
        verifyNever(() => core.testDelay(_delayTest(_testUrl, 'JP-01')));
      },
    );

    test(
      'a group tested away from the proxies page ignores its search',
      () async {
        when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer(
          (invocation) async => Delay(
            name: (invocation.positionalArguments[0] as TestDelayParams)
                .proxyName,
            url: _testUrl,
            value: 10,
          ),
        );
        final container = _delayContainer(buildContainer);
        container
            .read(groupsProvider.notifier)
            .update(
              (_) => [
                _group('Proxy', const [
                  _proxy,
                  Proxy(name: 'JP-01', type: 'ss'),
                ]),
              ],
            );
        container.listen(queryProvider(QueryTag.proxies), (_, _) {});
        container.read(queryProvider(QueryTag.proxies).notifier).value = 'HK';

        await actionOf(
          container,
        ).delayTestPageGroup('Proxy', matchSearch: false);

        verify(() => core.testDelay(_delayTest(_testUrl, 'HK-01'))).called(1);
        verify(() => core.testDelay(_delayTest(_testUrl, 'JP-01'))).called(1);
      },
    );

    test('a page group holds its testing mark until the run settles', () async {
      final release = Completer<Delay>();
      when(
        () => core.testDelay(_delayTest(_testUrl, 'HK-01')),
      ).thenAnswer((_) => release.future);
      final container = _delayContainer(buildContainer);
      container
          .read(groupsProvider.notifier)
          .update(
            (_) => [
              _group('Proxy', const [_proxy]),
            ],
          );

      final run = actionOf(container).delayTestPageGroup('Proxy');
      await actionOf(container).delayTestPageGroup('Proxy');

      expect(container.read(delayTestingGroupsProvider), {'Proxy'});
      release.completeError(
        const CoreMethodException(code: 'internal_error', message: 'boom'),
      );
      await run;

      verify(() => core.testDelay(_delayTest(_testUrl, 'HK-01'))).called(1);
      expect(container.read(delayTestingGroupsProvider), isEmpty);
    });

    test('stops the run once the transport is gone', () async {
      var calls = 0;
      when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer((_) async {
        calls++;
        throw const CoreMethodException(
          code: 'transport_disconnected',
          message: 'the Core is gone',
        );
      });
      final container = _delayContainer(buildContainer);
      final proxies = List.generate(
        maxConcurrentDelayTests * 3,
        (index) => Proxy(name: 'HK-$index', type: 'ss'),
      );

      await actionOf(container).delayTest(proxies);

      expect(calls, lessThanOrEqualTo(maxConcurrentDelayTests));
      expect(calls, lessThan(proxies.length));
      expect(container.read(delayDataSourceProvider), isEmpty);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('a proxy that answers nothing leaves the rest of the run', () async {
      var calls = 0;
      when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer((
        invocation,
      ) async {
        calls++;
        final name =
            (invocation.positionalArguments[0] as TestDelayParams).proxyName;
        if (name == 'HK-1') {
          throw TimeoutException('no answer');
        }
        return Delay(name: name, url: _testUrl, value: 10);
      });
      final container = _delayContainer(buildContainer);
      final proxies = List.generate(
        8,
        (index) => Proxy(name: 'HK-$index', type: 'ss'),
      );

      await actionOf(container).delayTest(proxies);

      expect(calls, proxies.length);
      final delays = container.read(delayDataSourceProvider)[_testUrl];
      expect(delays?.length, proxies.length - 1);
      expect(delays?['HK-1'], isNull);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('a proxy that fails leaves the rest of the run', () async {
      var calls = 0;
      when(() => core.testDelay(_delayTest(_testUrl))).thenAnswer((
        invocation,
      ) async {
        calls++;
        final name =
            (invocation.positionalArguments[0] as TestDelayParams).proxyName;
        if (name == 'HK-1') {
          throw const CoreMethodException(
            code: 'internal_error',
            message: 'internal panic',
          );
        }
        return Delay(name: name, url: _testUrl, value: 10);
      });
      final container = _delayContainer(buildContainer);
      final proxies = List.generate(
        8,
        (index) => Proxy(name: 'HK-$index', type: 'ss'),
      );

      await actionOf(container).delayTest(proxies);

      expect(calls, proxies.length);
      final delays = container.read(delayDataSourceProvider)[_testUrl];
      expect(delays?.length, proxies.length - 1);
      expect(delays?['HK-1'], isNull);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });

    test('drops every spinner when the Core goes away mid-run', () async {
      final release = Completer<Delay>();
      when(
        () => core.testDelay(_delayTest(_testUrl)),
      ).thenAnswer((_) => release.future);
      final container = _delayContainer(buildContainer);
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;

      final run = actionOf(
        container,
      ).delayTest(const [_proxy, Proxy(name: 'HK-02', type: 'ss')]);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(pendingDelayTestsProvider), isNotEmpty);

      container.read(coreStatusProvider.notifier).value =
          CoreStatus.disconnected;
      expect(container.read(pendingDelayTestsProvider), isEmpty);

      release.complete(const Delay(name: 'HK-01', url: _testUrl, value: 10));
      await run;

      expect(container.read(delayDataSourceProvider), isEmpty);
      expect(container.read(pendingDelayTestsProvider), isEmpty);
    });
  });

  group('updateProvider', () {
    test(
      'stores the refreshed provider and clears the updating flag',
      () async {
        final refreshed = _provider('geo', count: 5);
        final release = Completer<void>();
        when(
          () => core.updateExternalProvider('geo'),
        ).thenAnswer((_) => release.future);
        when(
          () => core.getExternalProvider('geo'),
        ).thenAnswer((_) async => refreshed);
        final container = buildContainer();
        container.read(providersProvider.notifier).value = [_provider('geo')];

        final update = actionOf(
          container,
        ).updateProvider(_provider('geo'), showLoading: true);

        expect(container.read(isUpdatingProvider('provider_geo')), isTrue);

        release.complete();
        await update;

        expect(container.read(providersProvider), [refreshed]);
        expect(container.read(isUpdatingProvider('provider_geo')), isFalse);
      },
    );

    testWidgets('the stale sweep does not interrupt the provider update', (
      tester,
    ) async {
      final refreshed = _provider('geo', count: 8);
      final release = Completer<void>();
      when(
        () => core.updateExternalProvider('geo'),
      ).thenAnswer((_) => release.future);
      when(
        () => core.getExternalProvider('geo'),
      ).thenAnswer((_) async => refreshed);
      final container = buildContainer();
      container.read(updatingActionProvider.notifier);
      container.read(providersProvider.notifier).value = [_provider('geo')];

      final update = actionOf(
        container,
      ).updateProvider(_provider('geo'), showLoading: true);

      await tester.pump(updatingStaleTimeout + updatingSweepInterval);

      expect(container.read(isUpdatingProvider('provider_geo')), isFalse);

      release.complete();

      await update;
      expect(container.read(providersProvider), [refreshed]);

      await tester.pump(Duration.zero);
    });

    testWidgets('a core disconnect clears the provider updating state', (
      tester,
    ) async {
      final release = Completer<void>();
      when(
        () => core.updateExternalProvider('geo'),
      ).thenAnswer((_) => release.future);
      when(
        () => core.getExternalProvider('geo'),
      ).thenAnswer((_) async => _provider('geo'));
      final container = buildContainer();
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;

      final update = actionOf(
        container,
      ).updateProvider(_provider('geo'), showLoading: true);

      expect(container.read(isUpdatingProvider('provider_geo')), isTrue);

      container.read(coreStatusProvider.notifier).value =
          CoreStatus.disconnected;
      await tester.pump();

      expect(container.read(isUpdatingProvider('provider_geo')), isFalse);

      release.complete();
      await update;
      await tester.pump(Duration.zero);
    });

    test('surfaces the core error without storing a provider', () async {
      when(() => core.updateExternalProvider('geo')).thenThrow(
        const CoreMethodException(code: 'core_error', message: 'update failed'),
      );
      final container = buildContainer();

      await expectLater(
        actionOf(container).updateProvider(_provider('geo'), showLoading: true),
        throwsA(isA<CoreMethodException>()),
      );

      expect(container.read(providersProvider), isEmpty);
      expect(container.read(isUpdatingProvider('provider_geo')), isFalse);
      verifyNever(() => core.getExternalProvider(any()));
    });

    test('clears the updating flag when core throws', () async {
      when(
        () => core.updateExternalProvider('geo'),
      ).thenThrow(StateError('boom'));
      final container = buildContainer();

      await expectLater(
        actionOf(container).updateProvider(_provider('geo'), showLoading: true),
        throwsStateError,
      );

      expect(container.read(isUpdatingProvider('provider_geo')), isFalse);
    });
  });

  group('sideLoadExternalProvider', () {
    test('stores the provider after a successful side load', () async {
      final refreshed = _provider('rules', count: 3);
      final release = Completer<void>();
      when(
        () => core.sideLoadExternalProvider(
          providerName: 'rules',
          data: 'payload',
        ),
      ).thenAnswer((_) => release.future);
      when(
        () => core.getExternalProvider('rules'),
      ).thenAnswer((_) async => refreshed);
      final container = buildContainer();
      container.read(providersProvider.notifier).value = [_provider('rules')];

      final sideLoad = actionOf(container).sideLoadExternalProvider(
        _provider('rules'),
        'payload',
        showLoading: true,
      );

      expect(container.read(isUpdatingProvider('provider_rules')), isTrue);

      release.complete();
      await sideLoad;

      expect(container.read(providersProvider), [refreshed]);
      expect(container.read(isUpdatingProvider('provider_rules')), isFalse);
    });

    test('surfaces the core error and skips the refresh', () async {
      when(
        () => core.sideLoadExternalProvider(providerName: 'rules', data: 'bad'),
      ).thenThrow(
        const CoreMethodException(
          code: 'core_error',
          message: 'invalid payload',
        ),
      );
      final container = buildContainer();

      await expectLater(
        actionOf(container).sideLoadExternalProvider(_provider('rules'), 'bad'),
        throwsA(isA<CoreMethodException>()),
      );
      verifyNever(() => core.getExternalProvider(any()));
    });
  });

  group('addToLocalProxies', () {
    const hongKong = CustomProxy(
      id: 5,
      definition: {'name': 'HK', 'type': 'ss', 'server': 'hk.example.com'},
    );

    late db.Database testDatabase;

    setUp(() async {
      testDatabase = db.Database(NativeDatabase.memory());
      db.database = testDatabase;
      await testDatabase.customProxies.put(hongKong.toCompanion('a0'));
    });

    tearDown(() => testDatabase.close());

    test(
      'adds the running proxy after the app proxies, without its dialer',
      () async {
        when(() => core.getProxyDefinition('SG')).thenAnswer(
          (_) async => {
            'name': 'SG',
            'type': 'ss',
            'server': 'sg.example.com',
            'dialer-proxy': 'Relay',
          },
        );

        await actionOf(buildContainer()).addToLocalProxies('SG');

        final proxies = await testDatabase.customProxiesDao.query().get();
        expect([for (final proxy in proxies) proxy.name], ['HK', 'SG']);
        expect(proxies.last.definition, {
          'name': 'SG',
          'type': 'ss',
          'server': 'sg.example.com',
        });
      },
    );

    test('adds nothing for a proxy an app proxy already holds', () async {
      when(
        () => core.getProxyDefinition('Hong Kong'),
      ).thenAnswer((_) async => {...hongKong.definition, 'name': 'Hong Kong'});

      await actionOf(buildContainer()).addToLocalProxies('Hong Kong');

      expect(await testDatabase.customProxiesDao.query().get(), [
        hongKong.copyWith(order: 'a0'),
      ]);
    });

    test('names a proxy the running config does not define', () async {
      when(() => core.getProxyDefinition('Gone')).thenAnswer((_) async => null);

      await expectLater(
        actionOf(buildContainer()).addToLocalProxies('Gone'),
        throwsA(
          isA<MessageException>().having(
            (error) => error.message,
            'message',
            currentAppLocalizations.customIssueMissingProxies('Gone'),
          ),
        ),
      );
    });
  });

  group('current profile mutations', () {
    test('updateCurrentGroupName writes the new group onto the profile', () {
      final profile = Profile.normal(label: 'p');
      final container = buildContainer(profile: profile);

      actionOf(container).updateCurrentGroupName('Proxy');

      expect(container.read(profilesProvider).single.currentGroupName, 'Proxy');
    });

    test('updateCurrentGroupName is a no-op for the same group', () {
      final profile = Profile.normal(
        label: 'p',
      ).copyWith(currentGroupName: 'Proxy');
      final container = buildContainer(profile: profile);

      actionOf(container).updateCurrentGroupName('Proxy');

      expect(container.read(profilesProvider).single, same(profile));
    });

    test('updateCurrentUnfoldSet is a no-op without a current profile', () {
      final container = buildContainer();

      expect(
        () => actionOf(container).updateCurrentUnfoldSet({'Proxy'}),
        returnsNormally,
      );
      expect(container.read(profilesProvider), isEmpty);
    });

    test('updateCurrentUnfoldSet stores the set on the current profile', () {
      final profile = Profile.normal(label: 'p');
      final container = buildContainer(profile: profile);

      actionOf(container).updateCurrentUnfoldSet({'Proxy', 'Auto'});

      expect(container.read(profilesProvider).single.unfoldSet, {
        'Proxy',
        'Auto',
      });
    });
  });
}
