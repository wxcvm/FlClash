import 'dart:async';

import 'package:fl_clash/core/android_core_insight.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/config/android_core.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'card.dart';

class AndroidCoreStatusCard extends ConsumerWidget {
  const AndroidCoreStatusCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runtime = Service();
    final hasProfile = ref.watch(currentProfileProvider) != null;
    return ListenableBuilder(
      listenable: Listenable.merge([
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
              builder: (_) => const AndroidCoreView(readOnly: false),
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
              Row(
                children: [
                  Expanded(child: Text(insight.engine)),
                  Text(insight.status),
                ],
              ),
              Text(
                insight.suggestion,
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
