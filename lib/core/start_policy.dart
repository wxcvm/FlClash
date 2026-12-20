import 'package:fl_clash/common/preferences.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';

extension StartupName on StartupCore {
  String label(AppLocalizations l) => switch (this) {
    StartupCore.automatic => l.smartEngine,
    StartupCore.concord => 'Concord',
    StartupCore.mihomo => 'Mihomo',
    StartupCore.singBox => 'sing-box',
  };
}

enum CoreConstraint {
  tun,
  pac,
  auth,
  listeners,
  vpn,
  mode,
  missing,
  concordOnly,
  rejected;

  String describe(AppLocalizations l) => switch (this) {
    tun => l.tun,
    pac => 'PAC',
    auth => l.engineAuth,
    listeners => l.engineListeners,
    vpn => l.engineVpn,
    mode => l.outboundMode,
    missing => l.engineMissing,
    concordOnly => l.engineConcordOnly,
    rejected => l.engineRejected,
  };
}

typedef StartPlan = ({StartupCore? target, CoreConstraint? reason});

StartPlan planStart(
  StartupCore choice,
  PatchClashConfig config,
  NetworkProps network, {
  required bool desktop,
  bool available = true,
  bool vpnEnabled = true,
  bool tailnet = false,
}) {
  final automatic = choice == StartupCore.automatic;
  final target = automatic ? StartupCore.concord : choice;
  if (target == StartupCore.mihomo) return (target: target, reason: null);
  final concordOnly = tailnet || config.mitm.enable;
  final sing = target == StartupCore.singBox;
  final reason = switch (true) {
    _ when !available => CoreConstraint.missing,
    _ when !desktop && !vpnEnabled => CoreConstraint.vpn,
    _ when sing && concordOnly => CoreConstraint.concordOnly,
    _ when network.authentication.enable => CoreConstraint.auth,
    _ when desktop && network.pacMode => CoreConstraint.pac,
    _ when desktop && !sing && config.tun.enable => CoreConstraint.tun,
    _ when sing && config.mode != Mode.rule => CoreConstraint.mode,
    _
        when config.allowLan ||
            config.socksPort != 0 ||
            config.port != 0 ||
            config.redirPort != 0 ||
            config.tproxyPort != 0 ||
            (desktop && config.mixedPort <= 0 && !config.tun.enable) =>
      CoreConstraint.listeners,
    _ => null,
  };
  if (reason == null) return (target: target, reason: null);
  return (
    target: automatic && !concordOnly ? StartupCore.mihomo : null,
    reason: reason,
  );
}
