import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/features/usage/usage_history.dart';
import 'package:fl_clash/features/usage/usage_history_file.dart';
import 'package:fl_clash/features/usage/usage_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DateTime now;

  setUp(() => now = DateTime(2026, 12, 14, 11));

  void delta(UsageHistory history, {int up = 2, bool onlyProxy = true}) {
    final previous = now;
    now = now.add(const Duration(seconds: 1));
    history.collect(
      now,
      since: previous,
      onlyProxy: onlyProxy,
      up: up,
      down: 0,
    );
  }

  test('default writes nothing; opt-in survives a fresh file owner', () async {
    final directory = await Directory.systemTemp.createTemp('fic-usage-');
    addTearDown(() async => directory.delete(recursive: true));
    final file = UsageHistoryFile(() async => directory.path);
    final first = UsageHistory(
      read: file.read,
      write: file.write,
      now: () => now,
    );
    await first.ready;
    expect(first.enabled, isFalse);
    delta(first);
    await first.flush();
    expect(await directory.list().isEmpty, isTrue);
    await first.setEnabled(true);
    delta(first);
    delta(first, onlyProxy: false, up: 0);
    await first.flush();
    first.dispose();

    final reopened = UsageHistory(
      read: file.read,
      write: file.write,
      now: () => now,
    );
    addTearDown(reopened.dispose);
    await reopened.ready;
    expect(reopened.enabled, isTrue);
    expect(reopened.days.map((row) => (row.onlyProxy, row.up)), [
      (false, 0),
      (true, 2),
    ]);
    expect(jsonDecode((await file.read())!).keys.toSet(), {
      'v',
      'enabled',
      'days',
    });
    expect(
      await directory
          .list(recursive: true)
          .where((e) => e.path.endsWith('.tmp'))
          .isEmpty,
      isTrue,
    );
    await reopened.setEnabled(false);
    delta(reopened);
    expect(reopened.days.last.up, 2);
    await reopened.clear();
    expect(reopened.days, isEmpty);
    expect(jsonDecode((await file.read())!)['days'], isEmpty);
  });

  test(
    'only accepted real session deltas reach a separately opted-in archive',
    () async {
      final history = UsageHistory(
        read: () async => null,
        write: (_) async {},
        now: () => now,
      );
      await history.ready;
      addTearDown(history.dispose);
      final session = UsageSession(
        onlyProxy: true,
        now: () => now,
        history: history,
      );
      addTearDown(session.dispose);
      void sample(int up, {bool proxy = true}) {
        now = now.add(const Duration(seconds: 1));
        final ticket = session.beginRead(available: true, onlyProxy: proxy);
        if (ticket != null) session.finishRead(ticket, up: up, down: 0);
      }

      session.setEnabled(true);
      sample(100);
      sample(120);
      expect(history.days, isEmpty);
      await history.setEnabled(true);
      sample(130);
      session.interrupt();
      sample(200);
      sample(207);
      expect(history.days.single.up, 17);
      session.setScope(false);
      sample(5000, proxy: false);
      session.setEnabled(false);
      sample(6000, proxy: false);
      expect(history.days.single.up, 17);
      session.setEnabled(true);
      sample(6000, proxy: false);
      sample(6010, proxy: false);
      expect(history.days.map((row) => (row.onlyProxy, row.up)), [
        (false, 10),
        (true, 17),
      ]);
      await history.clear();
      // A new accepted native interval can land after clearing; it must start
      // after the clear, not bridge from the older queue.
      sample(6012, proxy: false);
      expect(history.days.single.up, 2);
    },
  );

  test(
    'clear waits for an in-flight write and cannot resurrect old rows',
    () async {
      String? disk;
      Completer<void>? pending;
      final history = UsageHistory(
        read: () async => null,
        write: (value) async {
          if (pending case final gate?) await gate.future;
          disk = value;
        },
        now: () => now,
      );
      addTearDown(history.dispose);
      await history.ready;
      await history.setEnabled(true);
      delta(history, up: 9);
      pending = Completer<void>();
      final flush = history.flush();
      await Future<void>.delayed(Duration.zero);
      final clear = history.clear();
      delta(history, up: 50);
      pending!.complete();
      await flush;
      await clear;
      expect(history.days, isEmpty);
      expect(jsonDecode(disk!)['days'], isEmpty);
      history.collect(
        now,
        since: now.subtract(const Duration(seconds: 2)),
        onlyProxy: true,
        up: 9,
        down: 0,
      );
      expect(history.days, isEmpty);
    },
  );

  test(
    'expired rows are removed; unsafe and unknown snapshots fail closed',
    () async {
      String? disk =
          '{"v":1,"enabled":true,"days":[[20261013,true,5,0],[20261014,true,6,0],[20261214,false,0,0]]}';
      final history = UsageHistory(
        read: () async => disk,
        write: (s) async => disk = s,
        now: () => now,
      );
      addTearDown(history.dispose);
      await history.ready;
      expect(history.days.map((row) => row.up), [0, 6]);
      await history.flush();
      expect(disk, isNot(contains('20261013')));
      disk = '{"v":2,"enabled":true,"days":[]}';
      final unknown = UsageHistory(
        read: () async => disk,
        write: (s) async => disk = s,
        now: () => now,
      );
      addTearDown(unknown.dispose);
      await unknown.ready;
      expect(unknown.unreadable, isTrue);
      await unknown.setEnabled(true);
      expect(disk, contains('"v":2'));
      await unknown.clear();
      expect(unknown.unreadable, isFalse);
      expect(unknown.enabled, isFalse);
    },
  );

  test('failed opt-out pauses collection until a confirmed retry', () async {
    var fail = false;
    var writes = 0;
    final history = UsageHistory(
      read: () async => null,
      write: (_) async {
        if (fail) throw const FileSystemException('denied');
        writes++;
      },
      now: () => now,
    );
    addTearDown(history.dispose);
    await history.ready;
    await history.setEnabled(true);
    delta(history);
    // The last accepted interval is still awaiting its debounced save.
    fail = true;
    await history.setEnabled(false);
    expect(history.writeFailed, isTrue);
    delta(history, up: 99);
    expect(history.days.single.up, 2);
    fail = false;
    await history.flush();
    expect(writes, 1);
    await history.setEnabled(false);
    expect(writes, 2);
    expect(history.enabled, isFalse);
    expect(history.writeFailed, isFalse);
  });
  test(
    'a failed clear can be retried without silently disabling consent',
    () async {
      var fail = false;
      final history = UsageHistory(
        read: () async => null,
        write: (_) async {
          if (fail) throw const FileSystemException('denied');
        },
        now: () => now,
      );
      addTearDown(history.dispose);
      await history.ready;
      await history.setEnabled(true);
      delta(history);
      await history.flush();
      fail = true;
      await history.clear();
      expect(history.writeFailed, isTrue);
      expect(history.days.single.up, 2);
      delta(history, up: 99);
      fail = false;
      await history.clear();
      expect(history.days, isEmpty);
      expect(history.enabled, isTrue);
      delta(history);
      expect(history.days.single.up, 2);
    },
  );
}
