import 'dart:async';

import 'package:fl_clash/core/android_core_insight.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/core/start_policy.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/config/android_core.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'card.dart';

class AndroidCoreStatusCard extends ConsumerWidget {
  const AndroidCoreStatusCard({
    super.key,
    this.canonicalProfilesAvailable = false,
  });

  final bool canonicalProfilesAvailable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runtime = Service();
    final l = context.appLocalizations;
    final message = ref.watch(commonActionProvider.notifier).startMessage;
    final hasProfile = ref.watch(
      currentProfileProvider.select((p) => p != null),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([
        preferences.startupCore,
        message,
        runtime.nativeStatus,
        runtime.nativeStatusUnavailable,
      ]),
      builder: (context, _) {
        final status = runtime.nativeStatus.value;
        final insight = AndroidCoreInsight.fromStatus(
          status,
          hasProfile: hasProfile,
          refreshFailed: runtime.nativeStatusUnavailable.value,
        );
        return DashboardCard(
          semanticLabel: '内核状态：${insight.engine} · ${insight.status}',
          onTap: () => unawaited(
            showSheet<void>(
              context: context,
              builder: (_) => AndroidCoreView(
                readOnly: false,
                canonicalProfilesAvailable: canonicalProfilesAvailable,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              const DashboardCardHeader(
                glyph: AppGlyphs.cpu,
                title: '内核管理',
                chevron: true,
              ),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    insight.engine,
                    style: AppTextStyle.title2.of(context, emphasized: true),
                  ),
                  Text(
                    insight.status,
                    style: AppTextStyle.subheadline
                        .of(context, emphasized: true)
                        .copyWith(
                          color:
                              status?.state == 'STARTED' &&
                                  !runtime.nativeStatusUnavailable.value
                              ? context.colorScheme.success
                              : context.colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
              Text(
                message.value.isNotEmpty
                    ? message.value
                    : !hasProfile || runtime.nativeStatusUnavailable.value
                    ? insight.suggestion
                    : l.engineNext(preferences.startupCore.value.label(l)),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        );
      },
    );
  }
}
