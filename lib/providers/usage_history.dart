import 'dart:async';

import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/usage_history.dart';
import 'package:fl_clash/models/usage_period.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

UsageHistoryTotals historySumOf(Iterable<UsageHistoryTotals> sums) {
  return sums.fold(
    const UsageHistoryTotals(),
    (a, b) => UsageHistoryTotals(
      proxyUp: a.proxyUp + b.proxyUp,
      proxyDown: a.proxyDown + b.proxyDown,
      directUp: a.directUp + b.directUp,
      directDown: a.directDown + b.directDown,
      unclassifiedUp: a.unclassifiedUp + b.unclassifiedUp,
      unclassifiedDown: a.unclassifiedDown + b.unclassifiedDown,
    ),
  );
}

UsageSum classifiedUsage(UsageHistoryTotals history) => UsageSum(
  proxyUp: history.proxyUp,
  proxyDown: history.proxyDown,
  directUp: history.directUp,
  directDown: history.directDown,
);

Stream<T> _historyChanges<T>(Future<T> Function() read) {
  StreamSubscription<void>? updates;
  late final StreamController<void> changes;
  changes = StreamController<void>(
    onListen: () {
      updates = usageDatabase.tableUpdates().listen((_) => changes.add(null));
      changes.add(null);
    },
    onCancel: () {
      final cancelled = updates?.cancel();
      unawaited(changes.close());
      return cancelled;
    },
  );
  return changes.stream.asyncMap((_) => read());
}

final usageHistoryBarsProvider = StreamProvider.autoDispose
    .family<List<UsageHistoryTotals>, UsageRange>((ref, range) {
      return _historyChanges(() async {
        if (range.period == UsagePeriod.day) {
          final hours = await usageDatabase.historyHours(range.from);
          return [
            for (var hour = 0; hour < range.barCount; hour++)
              hours[hour] ?? const UsageHistoryTotals(),
          ];
        }
        final days = await usageDatabase.historyDays(range.from, range.to);
        return [
          for (var index = 0; index < range.barCount; index++)
            days[usageDay(range.dateOfBar(index))] ??
                const UsageHistoryTotals(),
        ];
      });
    });

final usageHistoryTotalProvider = StreamProvider.autoDispose
    .family<UsageHistoryTotals, (int, int)>((ref, range) {
      return _historyChanges(() async {
        final days = await usageDatabase.historyDays(range.$1, range.$2);
        return historySumOf(days.values);
      });
    });

final usageHistoryRecordedProvider = StreamProvider.autoDispose<bool>(
  (ref) => _historyChanges(usageDatabase.historyRecorded),
);
