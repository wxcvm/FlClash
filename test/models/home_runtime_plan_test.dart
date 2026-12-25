import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/home_runtime_plan.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:flutter_test/flutter_test.dart';

AndroidNativeStatus _status(
  String engine,
  String state, {
  int id = 0,
  bool nativeOwner = false,
}) => AndroidNativeStatus.fromMap({
  'engine': engine,
  'state': state,
  'startedAt': id,
  'nativeOwner': nativeOwner,
});

void main() {
  test('Android owner transitions never fall back to another live source', () {
    final states = [
      (
        _status('mihomo', 'STARTED'),
        false,
        HomeRuntimePhase.running,
        HomeRuntimeOwner.mihomo,
      ),
      (_status('concord', 'STARTING'), false, HomeRuntimePhase.changing, null),
      (
        _status('concord', 'STARTED', id: 42),
        false,
        HomeRuntimePhase.running,
        HomeRuntimeOwner.concord,
      ),
      (
        _status('concord', 'STARTED', id: 42),
        true,
        HomeRuntimePhase.unavailable,
        null,
      ),
      (
        _status('concord', 'STOPPING', id: 42),
        false,
        HomeRuntimePhase.changing,
        null,
      ),
      (
        _status('idle', 'STOPPED', nativeOwner: true),
        false,
        HomeRuntimePhase.unavailable,
        null,
      ),
      (
        _status('sing-box', 'STARTED', id: 43),
        false,
        HomeRuntimePhase.running,
        HomeRuntimeOwner.singBox,
      ),
      (_status('idle', 'STOPPED'), false, HomeRuntimePhase.stopped, null),
    ];
    for (final (status, failed, phase, owner) in states) {
      final plan = HomeRuntimePlan.android(status, unavailable: failed);
      expect(plan.phase, phase);
      expect(plan.owner, owner);
      final destinations = [
        for (final item in navigation.getItems(
          hasProxies: phase == HomeRuntimePhase.running,
        ))
          if (item.modes.contains(NavigationItemMode.mobile)) item,
      ];
      expect(destinations.map((item) => item.label), [
        PageLabel.dashboard,
        PageLabel.proxies,
        PageLabel.profiles,
        PageLabel.tools,
      ]);
      expect(
        shownPageLabelOf(PageLabel.proxies, destinations),
        PageLabel.proxies,
      );
      expect(plan.dataFor(PageLabel.profiles), HomePageData.local);
      expect(plan.dataFor(PageLabel.tools), HomePageData.local);
      expect(plan.dataFor(PageLabel.resources), HomePageData.local);
      if (phase != HomeRuntimePhase.running) {
        expect(plan.dataFor(PageLabel.dashboard), HomePageData.statusOnly);
        expect(plan.dataFor(PageLabel.proxies), HomePageData.unavailable);
        expect(plan.dataFor(PageLabel.requests), HomePageData.unavailable);
      }
      if (owner == HomeRuntimeOwner.singBox) {
        expect(plan.dataFor(PageLabel.requests), HomePageData.unavailable);
      }
      if (owner == HomeRuntimeOwner.concord) {
        expect(plan.generation, 42);
        expect(plan.dataFor(PageLabel.requests), HomePageData.owner);
      }
    }
  });

  test(
    'desktop engines with unknown connection capabilities do not borrow Mihomo data',
    () {
      for (final kind in NativeCoreKind.values) {
        final plan = HomeRuntimePlan.desktop(
          native: kind,
          nativeRunning: true,
          mihomoRunning: false,
          changing: false,
          recoveryPending: false,
        );
        expect(plan.phase, HomeRuntimePhase.running);
        expect(plan.owner, isNot(HomeRuntimeOwner.mihomo));
        final unknown =
            kind == NativeCoreKind.xray || kind == NativeCoreKind.hysteria2;
        if (unknown) {
          expect(plan.dataFor(PageLabel.dashboard), HomePageData.statusOnly);
          expect(plan.dataFor(PageLabel.proxies), HomePageData.unavailable);
        }
        if (kind != NativeCoreKind.concord) {
          expect(plan.dataFor(PageLabel.requests), HomePageData.unavailable);
        }
      }
      final conflict = HomeRuntimePlan.desktop(
        native: NativeCoreKind.concord,
        nativeRunning: true,
        mihomoRunning: true,
        changing: false,
        recoveryPending: false,
      );
      expect(conflict.owner, isNull);
      expect(conflict.dataFor(PageLabel.proxies), HomePageData.unavailable);
    },
  );
}
