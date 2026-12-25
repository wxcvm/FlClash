import 'dart:async';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/core/start_policy.dart';
import 'package:fl_clash/common/preferences.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod/riverpod.dart';

class MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

const runningVersion = '0.8.96';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockCoreHandlerInterface core;

  setUpAll(() {
    core = MockCoreHandlerInterface();
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: runningVersion,
      buildNumber: '1',
    );
  });

  setUp(() => reset(core));

  ProviderContainer buildContainer([CommonAction? action]) {
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        if (action != null) commonActionProvider.overrideWith(() => action),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('Concord quick start', () {
    const config = PatchClashConfig();
    const network = NetworkProps();
    bool supportsConcordQuickStart(
      PatchClashConfig cfg,
      NetworkProps net, {
      required bool desktop,
    }) =>
        planStart(StartupCore.automatic, cfg, net, desktop: desktop).target ==
        StartupCore.concord;
    test('keeps custom listeners, authentication and PAC on Mihomo', () {
      expect(supportsConcordQuickStart(config, network, desktop: true), isTrue);
      for (final patch in [
        config.copyWith(allowLan: true),
        config.copyWith(port: 8080),
        config.copyWith(socksPort: 1080),
        config.copyWith(redirPort: 1234),
        config.copyWith(tproxyPort: 1234),
        config.copyWith(mixedPort: 0),
      ]) {
        expect(
          supportsConcordQuickStart(patch, network, desktop: true),
          isFalse,
        );
      }
      for (final setting in [
        network.copyWith(pacMode: true),
        network.copyWith(
          authentication: network.authentication.copyWith(enable: true),
        ),
      ]) {
        expect(
          supportsConcordQuickStart(config, setting, desktop: true),
          isFalse,
        );
      }
    });
    test(
      'fixed cores never silently fall back and auto preserves required features',
      () {
        for (final mode in Mode.values) {
          final cfg = config.copyWith(mode: mode);
          expect(
            supportsConcordQuickStart(cfg, network, desktop: false),
            isTrue,
          );
        }
        final mitm = config.copyWith(mitm: config.mitm.copyWith(enable: true));
        expect(
          planStart(StartupCore.automatic, mitm, network, desktop: true).target,
          StartupCore.concord,
        );
        expect(
          planStart(
            StartupCore.concord,
            config,
            network,
            desktop: true,
            available: false,
          ).target,
          isNull,
        );
        expect(
          planStart(
            StartupCore.automatic,
            config,
            network,
            desktop: false,
            available: false,
          ).target,
          StartupCore.mihomo,
        );
        expect(
          planStart(
            StartupCore.automatic,
            config,
            network,
            desktop: false,
            tailnet: true,
            available: false,
          ).target,
          isNull,
        );
        expect(
          planStart(
            StartupCore.automatic,
            config,
            network,
            desktop: false,
            vpnEnabled: false,
          ).reason,
          CoreConstraint.vpn,
        );
        expect(
          planStart(StartupCore.singBox, mitm, network, desktop: false).target,
          isNull,
        );
      },
    );
    test('desktop TUN requires Mihomo but Android uses the VPN service', () {
      final tun = config.copyWith(tun: config.tun.copyWith(enable: true));
      expect(supportsConcordQuickStart(tun, network, desktop: true), isFalse);
      expect(supportsConcordQuickStart(tun, network, desktop: false), isTrue);
    });
  });

  group('CommonAction.updateMode', () {
    test('advances through every mode and wraps back to the first', () {
      final container = buildContainer();
      final action = container.read(commonActionProvider.notifier);
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.values.first));

      final seen = <Mode>[container.read(patchClashConfigProvider).mode];
      for (var i = 0; i < Mode.values.length; i++) {
        action.updateMode();
        seen.add(container.read(patchClashConfigProvider).mode);
      }

      expect(seen.sublist(0, Mode.values.length), Mode.values);
      expect(seen.last, Mode.values.first, reason: 'wraps after the last mode');
    });
  });

  group('CommonAction.updateSpeedStatistics', () {
    test('toggles the tray title flag both ways', () {
      final container = buildContainer();
      final action = container.read(commonActionProvider.notifier);
      final initial = container.read(appSettingProvider).showTrayTitle;

      action.updateSpeedStatistics();
      expect(container.read(appSettingProvider).showTrayTitle, !initial);

      action.updateSpeedStatistics();
      expect(container.read(appSettingProvider).showTrayTitle, initial);
    });
  });

  group('CommonAction.updateTraffic', () {
    test('records the sampled traffic and the running total', () async {
      final container = buildContainer();
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(onlyStatisticsProxy: true));
      when(
        () => core.getTraffic(true),
      ).thenAnswer((_) async => const Traffic(up: 10, down: 20));
      when(
        () => core.getTotalTraffic(true),
      ).thenAnswer((_) async => const Traffic(up: 100, down: 200));

      await container.read(commonActionProvider.notifier).updateTraffic();

      expect(container.read(trafficsProvider).list.last.up, 10);
      expect(container.read(trafficsProvider).list.last.down, 20);
      expect(
        container.read(totalTrafficProvider),
        const Traffic(up: 100, down: 200),
      );
      verify(() => core.getTraffic(true)).called(1);
      verify(() => core.getTotalTraffic(true)).called(1);
    });

    for (final change in ['stop', 'restart', 'suspend', 'preference']) {
      test('discards delayed live traffic across $change', () async {
        final container = buildContainer();
        final action = container.read(commonActionProvider.notifier);
        container.read(runTimeProvider.notifier).value = 1000;
        container.read(coreStatusProvider.notifier).value =
            CoreStatus.connected;
        container.read(excludeSSIDsProvider.notifier).value = ['parked'];
        container
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(onlyStatisticsProxy: false));
        final sampled = Completer<Traffic>();
        final total = Completer<Traffic>();
        when(() => core.getTraffic(false)).thenAnswer((_) => sampled.future);
        when(() => core.getTotalTraffic(false)).thenAnswer((_) => total.future);

        final pending = action.updateTraffic();
        switch (change) {
          case 'stop':
            container.read(runTimeProvider.notifier).value = null;
            await container.pump();
            container.read(runTimeProvider.notifier).value = 1000;
          case 'restart':
            container.read(coreStatusProvider.notifier).value =
                CoreStatus.connecting;
            await container.pump();
            container.read(coreStatusProvider.notifier).value =
                CoreStatus.connected;
          case 'suspend':
            container.read(currentSSIDProvider.notifier).value = 'parked';
            await container.pump();
            container.read(currentSSIDProvider.notifier).value = null;
          case 'preference':
            container
                .read(appSettingProvider.notifier)
                .update((state) => state.copyWith(onlyStatisticsProxy: true));
            await container.pump();
            container
                .read(appSettingProvider.notifier)
                .update((state) => state.copyWith(onlyStatisticsProxy: false));
        }
        await container.pump();
        container.read(trafficsProvider.notifier).clear();
        container.read(totalTrafficProvider.notifier).value = const Traffic();
        sampled.complete(const Traffic(up: 10, down: 20));
        total.complete(const Traffic(up: 100, down: 200));
        await pending;

        expect(container.read(trafficsProvider).list, isEmpty);
        expect(container.read(totalTrafficProvider), const Traffic());

        when(
          () => core.getTraffic(false),
        ).thenAnswer((_) async => const Traffic(up: 3, down: 4));
        when(
          () => core.getTotalTraffic(false),
        ).thenAnswer((_) async => const Traffic(up: 30, down: 40));
        await action.updateTraffic();
        expect(container.read(trafficsProvider).list, [
          const Traffic(up: 3, down: 4),
        ]);
        expect(
          container.read(totalTrafficProvider),
          const Traffic(up: 30, down: 40),
        );
      });
    }

    test('discards delayed live traffic across native handoff', () async {
      final action = _HandoffCommonAction();
      addTearDown(action.changes.close);
      final container = buildContainer(action);
      final stale = Completer<Traffic>();
      when(() => core.getTraffic(any())).thenAnswer((_) => stale.future);
      when(() => core.getTotalTraffic(any())).thenAnswer((_) => stale.future);

      final pending = container
          .read(commonActionProvider.notifier)
          .updateTraffic();
      expect(action.changes.hasListener, isTrue);
      action.setBusy(true);
      action.setBusy(false);
      stale.complete(const Traffic(up: 100, down: 200));
      await pending;

      expect(container.read(trafficsProvider).list, isEmpty);
      expect(container.read(totalTrafficProvider), const Traffic());
      expect(action.changes.hasListener, isFalse);
      when(
        () => core.getTraffic(any()),
      ).thenAnswer((_) async => const Traffic(up: 3, down: 4));
      when(
        () => core.getTotalTraffic(any()),
      ).thenAnswer((_) async => const Traffic(up: 30, down: 40));
      await action.updateTraffic();
      expect(
        container.read(totalTrafficProvider),
        const Traffic(up: 30, down: 40),
      );
      expect(action.changes.hasListener, isFalse);
    });

    test('elapsed time ticks do not invalidate a live sample', () async {
      final container = buildContainer();
      container.read(runTimeProvider.notifier).value = 1000;
      final delayed = Completer<Traffic>();
      when(() => core.getTraffic(any())).thenAnswer((_) => delayed.future);
      when(() => core.getTotalTraffic(any())).thenAnswer((_) => delayed.future);

      final pending = container
          .read(commonActionProvider.notifier)
          .updateTraffic();
      container.read(runTimeProvider.notifier).value = 2000;
      await container.pump();
      delayed.complete(const Traffic(up: 1, down: 2));
      await pending;

      expect(container.read(trafficsProvider).list, [
        const Traffic(up: 1, down: 2),
      ]);
      expect(
        container.read(totalTrafficProvider),
        const Traffic(up: 1, down: 2),
      );
    });

    test('cleans up in-flight display subscriptions on dispose', () async {
      final action = _HandoffCommonAction();
      addTearDown(action.changes.close);
      final container = ProviderContainer(
        overrides: [
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          commonActionProvider.overrideWith(() => action),
        ],
      );
      final delayed = Completer<Traffic>();
      when(() => core.getTraffic(any())).thenAnswer((_) => delayed.future);
      when(() => core.getTotalTraffic(any())).thenAnswer((_) => delayed.future);

      final pending = container
          .read(commonActionProvider.notifier)
          .updateTraffic();
      expect(action.changes.hasListener, isTrue);
      container.dispose();
      expect(action.changes.hasListener, isFalse);
      delayed.complete(const Traffic(up: 100, down: 200));
      await expectLater(pending, completes);
    });

    test('swallows a core failure and leaves the total untouched', () async {
      final container = buildContainer();
      final before = container.read(totalTrafficProvider);
      when(() => core.getTraffic(any())).thenThrow(StateError('core down'));

      await expectLater(
        container.read(commonActionProvider.notifier).updateTraffic(),
        completes,
      );
      expect(container.read(totalTrafficProvider), before);
    });

    test('does not record a total when only the total call fails', () async {
      final container = buildContainer();
      final before = container.read(totalTrafficProvider);
      when(
        () => core.getTraffic(any()),
      ).thenAnswer((_) async => const Traffic(up: 1, down: 2));
      when(() => core.getTotalTraffic(any())).thenThrow(StateError('boom'));

      await container.read(commonActionProvider.notifier).updateTraffic();

      expect(container.read(trafficsProvider).list.last.up, 1);
      expect(container.read(totalTrafficProvider), before);
    });

    test(
      'drops concurrent in-flight updates while one is in progress',
      () async {
        final container = buildContainer();
        final completer = Completer<Traffic>();
        when(() => core.getTraffic(any())).thenAnswer((_) => completer.future);
        when(
          () => core.getTotalTraffic(any()),
        ).thenAnswer((_) => completer.future);

        final first = container
            .read(commonActionProvider.notifier)
            .updateTraffic();
        final second = container
            .read(commonActionProvider.notifier)
            .updateTraffic();

        await expectLater(second, completes);
        completer.complete(const Traffic(up: 5, down: 10));
        await first;

        verify(() => core.getTraffic(any())).called(1);
        verify(() => core.getTotalTraffic(any())).called(1);
      },
    );
  });

  group('CommonAction.autoCheckUpdate', () {
    test('returns without a network call when the setting is off', () async {
      final container = buildContainer();
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(autoCheckUpdate: false));

      await expectLater(
        container.read(commonActionProvider.notifier).autoCheckUpdate(),
        completion(isFalse),
      );
    });
  });
}

class _HandoffCommonAction extends CommonAction {
  final changes = StreamController<bool>.broadcast();
  bool _busy = false;

  @override
  bool get trafficHandoffBusy => _busy;

  @override
  Stream<bool> get trafficHandoffChanges => changes.stream;

  void setBusy(bool value) {
    _busy = value;
    changes.add(value);
  }
}
