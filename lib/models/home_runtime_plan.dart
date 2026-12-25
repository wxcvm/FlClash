import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/plugins/service.dart';

enum HomeRuntimeOwner { mihomo, concord, singBox, xray, hysteria2 }

enum HomeRuntimePhase { stopped, changing, unavailable, running }

enum HomePageData { local, statusOnly, owner, unavailable }

class HomeRuntimePlan {
  const HomeRuntimePlan(this.phase, {this.owner, this.generation});

  factory HomeRuntimePlan.android(
    AndroidNativeStatus? status, {
    required bool unavailable,
  }) {
    if (unavailable || status == null) {
      return const HomeRuntimePlan(HomeRuntimePhase.unavailable);
    }
    if (status.state == 'STARTING' || status.state == 'STOPPING') {
      return const HomeRuntimePlan(HomeRuntimePhase.changing);
    }
    if (status.state == 'STOPPED' &&
        status.engine == 'idle' &&
        !status.ownsRuntime) {
      return const HomeRuntimePlan(HomeRuntimePhase.stopped);
    }
    if (status.state != 'STARTED') {
      return const HomeRuntimePlan(HomeRuntimePhase.unavailable);
    }
    final owner = switch (status.engine) {
      'mihomo' when !status.ownsRuntime => HomeRuntimeOwner.mihomo,
      'concord' when status.startedAt > 0 => HomeRuntimeOwner.concord,
      'sing-box' when status.startedAt > 0 => HomeRuntimeOwner.singBox,
      _ => null,
    };
    return owner == null
        ? const HomeRuntimePlan(HomeRuntimePhase.unavailable)
        : HomeRuntimePlan(
            HomeRuntimePhase.running,
            owner: owner,
            generation: status.startedAt,
          );
  }

  factory HomeRuntimePlan.desktop({
    required NativeCoreKind? native,
    required bool nativeRunning,
    required bool mihomoRunning,
    required bool changing,
    required bool recoveryPending,
  }) {
    if (changing) {
      return const HomeRuntimePlan(HomeRuntimePhase.changing);
    }
    if (recoveryPending ||
        nativeRunning && mihomoRunning ||
        nativeRunning != (native != null)) {
      return const HomeRuntimePlan(HomeRuntimePhase.unavailable);
    }
    final owner = switch (native) {
      NativeCoreKind.concord => HomeRuntimeOwner.concord,
      NativeCoreKind.singBox => HomeRuntimeOwner.singBox,
      NativeCoreKind.xray => HomeRuntimeOwner.xray,
      NativeCoreKind.hysteria2 => HomeRuntimeOwner.hysteria2,
      null => mihomoRunning ? HomeRuntimeOwner.mihomo : null,
    };
    return owner == null
        ? const HomeRuntimePlan(HomeRuntimePhase.stopped)
        : HomeRuntimePlan(HomeRuntimePhase.running, owner: owner);
  }

  final HomeRuntimePhase phase;
  final HomeRuntimeOwner? owner;
  final int? generation;

  HomePageData dataFor(PageLabel page) {
    if (page == PageLabel.profiles ||
        page == PageLabel.resources ||
        page == PageLabel.tools) {
      return HomePageData.local;
    }
    if (page == PageLabel.dashboard &&
        (phase != HomeRuntimePhase.running ||
            owner == HomeRuntimeOwner.xray ||
            owner == HomeRuntimeOwner.hysteria2)) {
      return HomePageData.statusOnly;
    }
    if (phase != HomeRuntimePhase.running || owner == null) {
      return HomePageData.unavailable;
    }
    return switch (page) {
      PageLabel.dashboard || PageLabel.proxies
          when owner == HomeRuntimeOwner.mihomo ||
              owner == HomeRuntimeOwner.concord ||
              owner == HomeRuntimeOwner.singBox =>
        HomePageData.owner,
      PageLabel.requests
          when owner == HomeRuntimeOwner.mihomo ||
              owner == HomeRuntimeOwner.concord =>
        HomePageData.owner,
      PageLabel.logs
          when owner == HomeRuntimeOwner.mihomo ||
              owner == HomeRuntimeOwner.singBox =>
        HomePageData.owner,
      _ => HomePageData.unavailable,
    };
  }
}
