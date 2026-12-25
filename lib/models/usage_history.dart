typedef UsageHistoryReceipt = ({String engine, String epoch, int sequence});

typedef UsageUnclassifiedEntry = ({
  UsageHistoryReceipt receipt,
  int up,
  int down,
});

class UsageHistoryTotals {
  const UsageHistoryTotals({
    this.proxyUp = 0,
    this.proxyDown = 0,
    this.directUp = 0,
    this.directDown = 0,
    this.unclassifiedUp = 0,
    this.unclassifiedDown = 0,
  });

  final int proxyUp;
  final int proxyDown;
  final int directUp;
  final int directDown;
  final int unclassifiedUp;
  final int unclassifiedDown;

  int get proxy => proxyUp + proxyDown;
  int get direct => directUp + directDown;
  int get unclassified => unclassifiedUp + unclassifiedDown;
  int get classifiedTotal => proxy + direct;
  int get up => proxyUp + directUp + unclassifiedUp;
  int get down => proxyDown + directDown + unclassifiedDown;
  int get total => up + down;

  int? get proxyPercent => unclassified != 0 || total == 0
      ? null
      : (proxy * 200 + total) ~/ (total * 2);

  UsageHistoryTotals addUnclassified({required int up, required int down}) {
    if (up < 0 || down < 0) throw ArgumentError('Negative traffic');
    return UsageHistoryTotals(
      proxyUp: proxyUp,
      proxyDown: proxyDown,
      directUp: directUp,
      directDown: directDown,
      unclassifiedUp: unclassifiedUp + up,
      unclassifiedDown: unclassifiedDown + down,
    );
  }
}

class UsageHistoryAccumulator {
  UsageHistoryAccumulator(UsageHistoryTotals classified) : _totals = classified;

  final _entries = <UsageHistoryReceipt, UsageUnclassifiedEntry>{};
  UsageHistoryTotals _totals;
  UsageHistoryTotals get totals => _totals;

  bool add(UsageUnclassifiedEntry entry) {
    final receipt = entry.receipt;
    if (receipt.engine.isEmpty ||
        receipt.epoch.isEmpty ||
        receipt.sequence < 0) {
      throw ArgumentError('Invalid traffic receipt');
    }
    if (entry.up < 0 || entry.down < 0) throw ArgumentError('Negative traffic');
    final previous = _entries[receipt];
    if (previous != null) {
      if (previous != entry) throw StateError('Conflicting traffic receipt');
      return false;
    }
    _totals = _totals.addUnclassified(up: entry.up, down: entry.down);
    _entries[receipt] = entry;
    return true;
  }
}
