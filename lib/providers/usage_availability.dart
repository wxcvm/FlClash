import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/usage_recorder.dart';
import 'package:fl_clash/providers/native_core.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum UsageAvailability {
  available,
  disconnected,
  changing,
  unsupported,
  unknown,
}

typedef UsageRuntime = ({
  StartupCore selected,
  String? active,
  UsageAvailability availability,
});

UsageRuntime usageRuntime({
  required StartupCore selected,
  required String? active,
  required bool changing,
  required bool known,
  required bool recorderAvailable,
  bool? supportsRecording,
}) {
  final availability = switch (true) {
    _ when changing => UsageAvailability.changing,
    _ when !known => UsageAvailability.unknown,
    _ when active == null => UsageAvailability.disconnected,
    _ when !(supportsRecording ?? active == 'Concord') =>
      UsageAvailability.unsupported,
    _ when !recorderAvailable => UsageAvailability.unknown,
    _ => UsageAvailability.available,
  };
  return (selected: selected, active: active, availability: availability);
}

UsageRuntime desktopUsageRuntime({
  required StartupCore selected,
  required NativeCoreKind? externalCore,
  required bool switching,
  required bool recoveryPending,
  required bool mihomoRunning,
  required bool mihomoSuspended,
  required CoreStatus mihomoStatus,
  required bool recorderAvailable,
}) {
  final active = switch (externalCore) {
    NativeCoreKind.concord => 'Concord',
    NativeCoreKind.singBox => 'sing-box',
    NativeCoreKind.xray => 'Xray',
    NativeCoreKind.hysteria2 => 'Hysteria2',
    null =>
      mihomoRunning &&
              !mihomoSuspended &&
              mihomoStatus == CoreStatus.connected &&
              !switching &&
              !recoveryPending
          ? 'Mihomo'
          : null,
  };
  final pendingMihomo =
      externalCore == null && mihomoRunning && !mihomoSuspended;
  return usageRuntime(
    selected: selected,
    active: active,
    changing:
        switching ||
        (!recoveryPending &&
            pendingMihomo &&
            mihomoStatus == CoreStatus.connecting),
    known:
        !recoveryPending &&
        (!pendingMihomo || mihomoStatus != CoreStatus.disconnected),
    recorderAvailable: recorderAvailable,
  );
}

final usageRuntimeProvider = Provider<UsageRuntime>((ref) {
  final preference = preferences.startupCore;
  preference.addListener(ref.invalidateSelf);
  ref.onDispose(() => preference.removeListener(ref.invalidateSelf));
  final selected = preference.value;
  final recorder = ref.watch(usageRecorderProvider);
  final android = service;
  if (android != null) {
    final status = android.nativeStatus;
    final unavailable = android.nativeStatusUnavailable;
    status.addListener(ref.invalidateSelf);
    unavailable.addListener(ref.invalidateSelf);
    ref.onDispose(() {
      status.removeListener(ref.invalidateSelf);
      unavailable.removeListener(ref.invalidateSelf);
    });
    final current = status.value;
    final active = current?.state == 'STARTED'
        ? switch (current?.engine) {
            'concord' => 'Concord',
            'mihomo' => 'Mihomo',
            'sing-box' => 'sing-box',
            _ => null,
          }
        : null;
    return usageRuntime(
      selected: selected,
      active: active,
      changing:
          !unavailable.value &&
          (current?.state == 'STARTING' || current?.state == 'STOPPING'),
      known:
          !unavailable.value &&
          (active != null ||
              (current?.state == 'STOPPED' && current?.engine == 'idle')),
      recorderAvailable: recorder != null,
      supportsRecording:
          active == 'Concord' || active == 'Mihomo' || active == 'sing-box',
    );
  }
  final running = ref.watch(isStartProvider);
  final suspended = ref.watch(suspendProvider);
  final status = ref.watch(coreStatusProvider);
  final busy = nativeCoreHandoff.busyChanges.listen(
    (_) => ref.invalidateSelf(),
  );
  final exits = nativeCoreRuntime.exits.listen((_) => ref.invalidateSelf());
  ref.onDispose(busy.cancel);
  ref.onDispose(exits.cancel);
  return desktopUsageRuntime(
    selected: selected,
    externalCore: nativeCoreRuntime.activeKind,
    switching: nativeCoreHandoff.busy,
    recoveryPending: nativeCoreHandoff.recoveryPending,
    mihomoRunning: running,
    mihomoSuspended: suspended,
    mihomoStatus: status,
    recorderAvailable: recorder != null,
  );
});
