import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/core/android_concord_profile.dart';
import 'package:fl_clash/core/android_core_insight.dart';
import 'package:fl_clash/core/android_native_status.dart';
import 'package:test/test.dart';

void main() {
  const ready = <String, Object?>{
    'sdk': 29,
    'engine': 'idle',
    'state': 'STOPPED',
    'nativeOwner': false,
    'mihomoSuspended': false,
    'concordAdmission': 'ready',
  };

  AndroidCoreActions actions(
    Map<String, Object?> source, {
    bool stale = false,
  }) => AndroidCoreActions(
    AndroidNativeStatus.fromMap(source),
    refreshFailed: stale,
  );

  test('Concord capability is independent of sing-box packaging', () {
    final enabled = actions(ready);
    expect(enabled.canPrepareConcord, isTrue);
    expect(enabled.canPrepareNative, isFalse);
    expect(enabled.canControlMihomo, isTrue);
    expect(enabled.nativeRunning, isFalse);
    final both = actions({
      ...ready,
      'available': true,
      'engine': 'mihomo',
      'state': 'STARTED',
    });
    expect(both.canPrepareConcord, isTrue);
    expect(both.canPrepareNative, isTrue);
  });

  test('old bridge, stale reads and unmet admission never enable Concord', () {
    for (final status in [
      {...ready, 'sdk': 28},
      {...ready, 'nativeOwner': true},
      {...ready, 'mihomoSuspended': true},
      {...ready, 'state': 'STOPPING'},
      {...ready, 'state': 'STARTING'},
      {...ready, 'state': 'STARTED'},
      {...ready, 'engine': 'unknown'},
      {...ready, 'engine': 'sing-box', 'state': 'STARTED'},
      for (final code in [
        null,
        'notReady',
        'vpnDisabled',
        'incompatible',
        'unavailable',
        'test',
        true,
      ])
        {...ready, 'concordAdmission': code},
      {...ready}..remove('engine'),
      {...ready}..remove('state'),
    ]) {
      expect(
        actions(status).canPrepareConcord,
        isFalse,
        reason: status.toString(),
      );
    }
    expect(actions(ready, stale: true).canPrepareConcord, isFalse);
  });

  test('only confirmed Concord owner has switch and stop controls', () {
    final map = {
      ...ready,
      'state': 'STARTED',
      'engine': 'concord',
      'nativeOwner': true,
      'mihomoSuspended': true,
    };
    final current = actions(map);
    expect(current.nativeRunning, isTrue);
    expect(current.concordRunning, isTrue);
    expect(current.canStopNative, isTrue);
    expect(current.canControlMihomo, isFalse);
    expect(current.canPrepareConcord, isFalse);
    expect(current.canPrepareNative, isFalse);
    final display = AndroidCoreInsight.fromStatus(
      current.native,
      hasProfile: true,
    );
    expect(display.engine, 'Concord');
    expect(display.suggestion, contains('不代表'));
    final unconfirmed = actions({...map, 'nativeOwner': false});
    expect(unconfirmed.native!.ownsRuntime, isTrue);
    expect(unconfirmed.concordRunning, isFalse);
    expect(unconfirmed.canControlMihomo, isFalse);
    expect(actions(map, stale: true).canStopNative, isFalse);
  });

  test('a failed cleanup offers stop but never a competing start', () {
    final pending = actions({
      ...ready,
      'nativeOwner': true,
      'state': 'STOPPING',
    });
    expect(pending.canStopNative, isTrue);
    expect(pending.canPrepareNative, isFalse);
    expect(pending.canPrepareConcord, isFalse);
    expect(pending.canControlMihomo, isFalse);
  });

  group('one-use private YAML staging', () {
    late Directory cache;
    late int calls;
    setUp(() async {
      cache = await Directory.systemTemp.createTemp('fic-concord-test-');
      calls = 0;
    });
    tearDown(() async {
      final leftovers = await cache.list().toList();
      await cache.delete(recursive: true);
      expect(leftovers, isEmpty);
    });

    Future<int> stage(Stream<List<int>> bytes, {bool reject = false}) =>
        withConcordProfile(
          cache: cache,
          bytes: bytes,
          onCleanupFailure: () => fail('staging cleanup failed'),
          submit: (path) async {
            calls++;
            final file = File(path);
            expect(file.parent.parent.path, cache.path);
            expect(
              file.parent.path.split(Platform.pathSeparator).last,
              startsWith('concord-ui-'),
            );
            expect(file.uri.pathSegments.last, 'config.yaml');
            if (reject) throw StateError('rejected');
            return file.length();
          },
        );

    test('writes every chunk and removes the copy after use', () async {
      expect(
        await stage(
          Stream.fromIterable([
            [1],
            [2, 3],
          ]),
        ),
        3,
      );
      expect(calls, 1);
    });

    test('accepts exactly 16 MiB', () async {
      expect(
        await stage(Stream.value(Uint8List(maxConcordProfileBytes))),
        maxConcordProfileBytes,
      );
      expect(calls, 1);
    });

    test('rejects empty and overflowing streams before submission', () async {
      await expectLater(stage(const Stream.empty()), throwsFormatException);
      await expectLater(
        stage(
          Stream.fromIterable([
            Uint8List(maxConcordProfileBytes),
            [0],
          ]),
        ),
        throwsFormatException,
      );
      expect(calls, 0);
    });

    test(
      'removes the copy after read failures and rejected commands',
      () async {
        await expectLater(
          stage(Stream.error(StateError('read failed'))),
          throwsStateError,
        );
        expect(calls, 0);
        await expectLater(
          stage(Stream.value([0]), reject: true),
          throwsStateError,
        );
        expect(calls, 1);
      },
    );
  });
}
