import 'dart:io';

import 'package:fl_clash/core/desktop/persistent_edge_proxy.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Registry implements EdgeProxyRegistry {
  String? policy;
  String? startup;
  bool interrupted = false;
  bool conflict = false;

  @override
  Future<EdgeProxySnapshot> read() async => EdgeProxySnapshot(
    userPolicy: policy,
    startup: startup,
    conflict: conflict,
  );
  @override
  Future<void> setPolicy(String value) async {
    if (interrupted) throw const FileSystemException('fixture interruption');
    policy = value;
  }

  @override
  Future<void> setStartup(String value) async {
    startup = value;
  }

  @override
  Future<void> removePolicy(String expected) async {
    if (expected == policy) policy = null;
  }

  @override
  Future<void> removeStartup(String expected) async {
    if (expected == startup) startup = null;
  }
}

void main() {
  late Directory temp;
  late File journal;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('edge-proxy-test');
    journal = File.fromUri(temp.uri.resolve('edge-proxy.json'));
  });
  tearDown(() => temp.delete(recursive: true));

  test('recovers an interrupted apply across instances', () async {
    final registry = _Registry()..interrupted = true;
    final first = PersistentEdgeProxy(registry, () async => journal);
    await expectLater(
      first.enable(17891, 'fixture command'),
      throwsA(isA<FileSystemException>()),
    );
    final reopened = PersistentEdgeProxy(registry, () async => journal);
    expect(await reopened.status(), EdgeProxyStatus.pending);
    registry.interrupted = false;
    await reopened.enable(17891, 'fixture command');
    expect(await reopened.status(), EdgeProxyStatus.on);
    await reopened.disable();
    expect(await reopened.status(), EdgeProxyStatus.off);
  });

  test(
    'refuses managed or preexisting values without claiming ownership',
    () async {
      final registry = _Registry()..policy = PersistentEdgeProxy.policy(17891);
      final controller = PersistentEdgeProxy(registry, () async => journal);
      await expectLater(
        controller.enable(17891, 'fixture command'),
        throwsStateError,
      );
      expect(await journal.exists(), false);
      expect(registry.policy, PersistentEdgeProxy.policy(17891));
      expect(registry.startup, isNull);
      registry.policy = null;
      registry.conflict = true;
      await expectLater(
        controller.enable(17891, 'fixture command'),
        throwsStateError,
      );
    },
  );

  test(
    'rollback preserves an externally replaced policy and removes only its logon value',
    () async {
      final registry = _Registry();
      final controller = PersistentEdgeProxy(registry, () async => journal);
      await controller.enable(17891, 'fixture command');
      registry.policy = 'org policy';
      expect(await controller.status(), EdgeProxyStatus.ownedConflict);
      await controller.disable();
      expect(registry.policy, 'org policy');
      expect(registry.startup, isNull);
      expect(await controller.status(), EdgeProxyStatus.conflict);
    },
  );

  test(
    'real Windows registry apply/read/rollback touches only test keys',
    () async {
      final key =
          r'Software\FlClashTests\' +
          temp.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final registry = WindowsEdgeProxyRegistry(
        policyKey: '$key\\Policy',
        startupKey: '$key\\Run',
      );
      addTearDown(() async {
        await Process.run('reg.exe', ['delete', 'HKCU\\$key', '/f']);
      });
      final controller = PersistentEdgeProxy(registry, () async => journal);
      expect(await controller.status(), EdgeProxyStatus.off);
      await controller.enable(17891, 'probe 路径 漢字');
      final state = await registry.read();
      expect(state.userPolicy, contains('http://127.0.0.1:17891'));
      expect(state.startup, 'probe 路径 漢字');
      expect(await controller.status(), EdgeProxyStatus.on);
      await controller.disable();
      expect(await controller.status(), EdgeProxyStatus.off);
    },
    skip: !Platform.isWindows,
  );
}
