import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/core/start_policy.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/concord_features.dart';
import 'package:fl_clash/views/config/concord_dashboard.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/config/dns.dart';
import 'package:fl_clash/views/config/filters.dart';
import 'package:fl_clash/views/config/icon_sets.dart';
import 'package:fl_clash/views/config/mitm.dart';
import 'package:fl_clash/views/config/native_core.dart';
import 'package:fl_clash/views/config/android_core.dart';
import 'package:fl_clash/views/config/mitm_modules.dart';
import 'package:fl_clash/views/config/network.dart';
import 'package:fl_clash/views/config/providers.dart';
import 'package:fl_clash/views/config/scripts.dart';
import 'package:fl_clash/views/profiles/custom/custom_proxies.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'rules.dart';

class AdvancedConfigView extends ConsumerWidget {
  const AdvancedConfigView({
    super.key,
    this.isAndroid,
    this.customOnly = false,
  });

  final bool customOnly;

  final bool? isAndroid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final isAndroid = this.isAndroid ?? system.isAndroid;
    final items = [
      ListItem.open(
        title: Text(appLocalizations.addedRules),
        leading: const GlyphIcon(AppGlyphs.rules),
        widget: const AddedRulesView(),
      ),
      ListItem.open(
        title: Text(appLocalizations.script),
        leading: const GlyphIcon(AppGlyphs.code),
        widget: const ScriptsView(),
      ),
    ];
    final customItems = [
      ListItem.open(
        title: Text(appLocalizations.proxies),
        leading: const GlyphIcon(AppGlyphs.proxies),
        widget: const CustomProxiesView(),
      ),
      ListItem.open(
        title: Text(appLocalizations.ruleProviders),
        leading: const GlyphIcon(AppGlyphs.resources),
        widget: const ClashProvidersView(),
      ),
      ListItem.open(
        title: Text(appLocalizations.filters),
        leading: const GlyphIcon(AppGlyphs.filter),
        widget: const FiltersView(),
      ),
      ListItem.open(
        title: Text(appLocalizations.iconSets),
        leading: const GlyphIcon(AppGlyphs.photos),
        widget: const IconSetsView(),
      ),
    ];
    return Scaffold(
      title: appLocalizations.advancedConfig,
      isLoading: ref.watch(loadingProvider(LoadingTag.mitm)),
      body: ListView(
        padding: context.listInsets.page().copyWith(
          top: context.sectionsTopPadding,
          bottom: 16 + context.bottomInset,
        ),
        children: [
          if (!customOnly) const CoreSettingsSection(),
          generateSection(items: items),
          generateSection(
            last: customOnly,
            title: appLocalizations.customResources,
            items: customItems,
          ),
          if (!customOnly) ConcordMitmSection(isAndroid: isAndroid, last: true),
        ],
      ),
    );
  }
}

class CoreSettingsSection extends StatelessWidget {
  const CoreSettingsSection({
    super.key,
    this.access,
    this.canonicalProfilesAvailable = false,
  });

  final bool canonicalProfilesAvailable;

  final Widget? access;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return generateSection(
      title: appLocalizations.coreGroup,
      items: [
        if (system.isDesktop || system.isAndroid)
          ListItem.open(
            title: Text(appLocalizations.startupEngine),
            subtitle: ValueListenableBuilder(
              valueListenable: preferences.startupCore,
              builder: (_, core, _) => Text(core.label(appLocalizations)),
            ),
            leading: const GlyphIcon(AppGlyphs.cpu),
            builder: (_) => _coreView(
              canonicalProfilesAvailable: canonicalProfilesAvailable,
            ),
          ),
        ListItem.open(
          title: Text(appLocalizations.network),
          leading: const GlyphIcon(AppGlyphs.key),
          widget: BaseScaffold(
            title: appLocalizations.network,
            body: const NetworkListView(),
          ),
        ),
        ListItem.open(
          title: const Text('DNS'),
          leading: const GlyphIcon(AppGlyphs.dns),
          widget: const GlobalDnsSettingsView(),
        ),

        ?access,
        TailnetEntry(canonicalProfilesAvailable: canonicalProfilesAvailable),
      ],
    );
  }
}

class ConcordMitmSection extends ConsumerWidget {
  const ConcordMitmSection({
    super.key,
    required this.isAndroid,
    this.last = false,
    this.canonicalProfilesAvailable = false,
  });

  final bool isAndroid;
  final bool last;
  final bool canonicalProfilesAvailable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final concord = ref.watch(concordFeaturesProvider);
    final enabled = ref.watch(
      patchClashConfigProvider.select((cfg) => cfg.mitm.enable),
    );
    return generateSection(
      title: appLocalizations.mitm,
      footer: [
        appLocalizations.engineConcordOnly,
        appLocalizations.engineRestart,
        if (isAndroid) appLocalizations.mitmAndroidRootDesc,
      ].join(' '),
      last: last,
      items: [
        if (concord != null || enabled)
          const MitmEnableItem()
        else
          ListItem.open(
            title: Text(appLocalizations.httpsDecryption),
            subtitle: Text(appLocalizations.engineConnectFirst),
            leading: const GlyphIcon(AppGlyphs.lockOpen),
            builder: (_) => _coreView(
              canonicalProfilesAvailable: canonicalProfilesAvailable,
            ),
          ),
        const MitmModulesItem(),
        const MitmHostnameItem(),
        if (concord != null)
          ListItem.open(
            title: Text(appLocalizations.options),
            leading: const GlyphIcon(AppGlyphs.sliders),
            widget: MitmOptionsView(isAndroid: isAndroid),
          ),
      ],
    );
  }
}

Widget _coreView({required bool canonicalProfilesAvailable}) => system.isDesktop
    ? const NativeCoreView()
    : AndroidCoreView(
        readOnly: false,
        canonicalProfilesAvailable: canonicalProfilesAvailable,
      );

class TailnetEntry extends ConsumerWidget {
  const TailnetEntry({super.key, this.canonicalProfilesAvailable = false});

  final bool canonicalProfilesAvailable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.appLocalizations;
    final id = ref.watch(currentProfileProvider)?.id;
    final live = ref.watch(activeTailnetProfileProvider).value;
    return ValueListenableBuilder(
      valueListenable: preferences.tailnetProfiles,
      builder: (context, profiles, _) => ListItem.open(
        leading: const GlyphIcon(AppGlyphs.link),
        title: const Text('Tailscale'),
        subtitle: Text(
          live != null && live == id
              ? l.running
              : profiles.contains(id)
              ? l.engineRestart
              : l.engineConnectFirst,
        ),
        builder: (_) => _TailnetSettings(
          canonicalProfilesAvailable: canonicalProfilesAvailable,
        ),
      ),
    );
  }
}

class _TailnetSettings extends ConsumerStatefulWidget {
  const _TailnetSettings({required this.canonicalProfilesAvailable});

  final bool canonicalProfilesAvailable;

  @override
  ConsumerState<_TailnetSettings> createState() => _TailnetSettingsState();
}

class _TailnetSettingsState extends ConsumerState<_TailnetSettings> {
  bool _busy = false;

  Future<void> _change(int profile, bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await preferences.setTailnet(profile, enabled);
    } catch (_) {
      if (mounted) dialogs.showBanner(context.appLocalizations.engineRejected);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final profile = ref.watch(currentProfileProvider);
    final live = ref.watch(activeTailnetProfileProvider).value;
    final api = ref.watch(concordFeaturesProvider);
    return BaseScaffold(
      title: 'Tailscale',
      body: ListView(
        padding: context.listInsets.page().copyWith(
          top: context.sectionsTopPadding,
          bottom: 16 + context.bottomInset,
        ),
        children: [
          generateSection(
            footer: l.engineRestart,
            items: [
              ValueListenableBuilder(
                valueListenable: preferences.tailnetProfiles,
                builder: (_, ids, _) => ListItem.toggle(
                  title: Text(l.tailnetProfile),
                  subtitle: Text(profile?.realLabel ?? l.profiles),
                  value: ids.contains(profile?.id),
                  onChanged: profile == null || _busy
                      ? null
                      : (value) => _change(profile.id, value),
                ),
              ),
              if (live == null || live != profile?.id)
                ListItem.open(
                  title: Text(l.core),
                  subtitle: Text(l.engineConnectFirst),
                  builder: (_) => _coreView(
                    canonicalProfilesAvailable:
                        widget.canonicalProfilesAvailable,
                  ),
                ),
            ],
          ),
          if (api != null && live != null && live == profile?.id)
            TailnetPanel(key: ObjectKey(api), api: api),
        ],
      ),
    );
  }
}
