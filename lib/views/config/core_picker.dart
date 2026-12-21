import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/start_policy.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class CorePicker extends ConsumerWidget {
  const CorePicker({
    super.key,
    required this.active,
    required this.enabled,
    required this.perform,
    required this.onMihomo,
    required this.onStop,
    this.android,
    this.onCheck,
  });

  final StartupCore? active;
  final AndroidNativeStatus? android;
  final bool enabled;
  final void Function(Future<String> Function()) perform;
  final Future<String> Function() onMihomo;
  final Future<String> Function() onStop;
  final Future<String> Function(bool)? onCheck;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.appLocalizations;
    final config = ref.watch(patchClashConfigProvider);
    final network = ref.watch(networkSettingProvider);
    final vpn = ref.watch(vpnSettingProvider);
    final profile = ref.watch(currentProfileProvider);
    final action = ref.watch(commonActionProvider.notifier);
    final preference = preferences.startupCore;
    final mobile = onCheck != null;
    final independent =
        active == StartupCore.singBox || active == StartupCore.concord;
    return ListenableBuilder(
      listenable: Listenable.merge([
        preference,
        preferences.tailnetProfiles,
        action.startMessage,
      ]),
      builder: (context, _) {
        final choice = preference.value;
        final available =
            !mobile ||
            (choice == StartupCore.singBox
                ? android?.available == true
                : android?.concordAvailable == true);
        final plan = planStart(
          choice,
          config,
          network,
          desktop: !mobile,
          available: available,
          vpnEnabled: vpn.enable,
          tailnet: preferences.tailnetProfiles.value.contains(profile?.id),
        );
        final next = plan.target;
        final reason = plan.reason?.describe(l);
        final change = next != null && active != next;
        final direct = !independent || next == StartupCore.mihomo;
        final canStart = enabled && profile != null && direct;
        final footer = [
          if (reason != null && (!mobile || android != null))
            next == null
                ? l.engineBlocked(reason)
                : "${l.engineNext('Mihomo')} · $reason"
          else if (next != null && active != next && !direct)
            l.engineStopFirst
          else if (choice == StartupCore.automatic &&
              next != null &&
              active != next)
            l.engineNext(next.label(l)),
          if (action.startMessage.value.isNotEmpty) action.startMessage.value,
        ];
        return generateSection(
          footer: footer.isEmpty ? null : footer.join('\n'),
          items: [
            IgnorePointer(
              ignoring: !enabled,
              child: ListItem<StartupCore>.options(
                title: Text(l.startupEngine),
                options: StartupCore.values,
                value: choice,
                textBuilder: (core) => core.label(l),
                onChanged: (value) {
                  if (!enabled || value == choice) return;
                  perform(() async {
                    await preferences.setStartupCore(value);
                    action.startMessage.value = '';
                    return '';
                  });
                },
              ),
            ),
            if (change && direct)
              ListItem(
                leading: const GlyphIcon(AppGlyphs.bolt),
                title: Text(
                  active == null
                      ? l.engineUse(next.label(l))
                      : l.engineSwitch(next.label(l)),
                ),
                onTap: !canStart
                    ? null
                    : () => perform(
                        next == StartupCore.mihomo
                            ? onMihomo
                            : () => action.startPreferred(switchNow: true),
                      ),
              ),
            if (active != null || android?.ownsRuntime == true)
              ListItem(
                leading: GlyphIcon(AppGlyphs.playPause(1)),
                title: Text(l.engineDisconnect),
                onTap: enabled ? () => perform(onStop) : null,
              ),
            if (onCheck != null &&
                !independent &&
                next != null &&
                next != StartupCore.mihomo)
              ListItem(
                leading: const GlyphIcon(AppGlyphs.checkCircle),
                title: Text(l.enginePreflight),
                onTap: !canStart
                    ? null
                    : () =>
                          perform(() => onCheck!(next == StartupCore.concord)),
              ),
          ],
        );
      },
    );
  }
}
