import 'package:fl_clash/features/usage/tracker_usage.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'recent_usage.dart';

class RecentUsageRoute extends ConsumerWidget {
  const RecentUsageRoute({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lineage = ref.watch(requestsProvider.select((log) => log.lineage));
    return RecentUsageView(
      // Don't expose stale labels or search terms after the feed is reset.
      key: ObjectKey(lineage),
      read: () {
        final log = ref.read(requestsProvider);
        return (
          snapshot: recentTrackerUsage(log.list),
          capacity: recentUsageLimit,
          today: DateTime.now(),
        );
      },
    );
  }
}
