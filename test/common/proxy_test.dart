import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/proxy.dart';
import 'package:fl_clash/models/models.dart' show ProxyState;
import 'package:flutter_test/flutter_test.dart';
import 'package:proxy/proxy.dart';

class _FakeProxy implements Proxy {
  final List<String> calls = [];
  Future<bool>? held;
  Error? failure;

  Future<bool> _call(String name) async {
    calls.add(name);
    final error = failure;
    failure = null;
    if (error != null) {
      throw error;
    }
    final result = held ?? Future.value(true);
    held = null;
    return result;
  }

  @override
  Future<bool> startProxy(int port, [List<String> bypassDomain = const []]) {
    return _call('start $port');
  }

  @override
  Future<bool> stopProxy() => _call('stop');
}

ProxyState _state({required bool isStart}) {
  return ProxyState(
    isStart: isStart,
    systemProxy: true,
    bassDomain: const [],
    port: 7890,
  );
}

void main() {
  test('managed Codex configuration creates only a missing file', () async {
    final dir = await Directory.systemTemp.createTemp('codex-proxy-test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}${Platform.pathSeparator}.env');
    expect(await createManagedCodexProxyConfig(file, 7890), isTrue);
    expect(await managedCodexProxyPort(file), 7890);
    expect(
      await inspectCodexProxyConfig(file, 7890),
      CodexProxyConfigState.matching,
    );
    expect(await createManagedCodexProxyConfig(file, 8080), isFalse);
    expect(await file.readAsString(), managedCodexProxyDotEnv(7890));
    await file.writeAsString('OTHER_SETTING=example\n');
    expect(await managedCodexProxyPort(file), isNull);
    expect(await createManagedCodexProxyConfig(file, 7890), isFalse);
    expect(await file.readAsString(), 'OTHER_SETTING=example\n');
  });

  test('Codex config inspection leaves existing contents untouched', () async {
    final dir = await Directory.systemTemp.createTemp('codex-proxy-test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}${Platform.pathSeparator}.env');
    expect(
      await inspectCodexProxyConfig(file, 7890),
      CodexProxyConfigState.missing,
    );
    await file.writeAsString(codexProxyDotEnv(7890).replaceAll('\n', '\r\n'));
    expect(
      await inspectCodexProxyConfig(file, 7890),
      CodexProxyConfigState.matching,
    );
    expect(
      await inspectCodexProxyConfig(file, 8080),
      CodexProxyConfigState.existing,
    );
    const original = 'OTHER_SETTING=example\n';
    await file.writeAsString(original);
    expect(
      await inspectCodexProxyConfig(file, 7890),
      CodexProxyConfigState.existing,
    );
    expect(await file.readAsString(), original);
  });

  test('Codex config inspection does not read oversized files', () async {
    final dir = await Directory.systemTemp.createTemp('codex-proxy-test');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}${Platform.pathSeparator}.env');
    await file.writeAsBytes(List<int>.filled(65537, 65));
    expect(
      await inspectCodexProxyConfig(file, 7890),
      CodexProxyConfigState.unavailable,
    );
  });

  test('Codex proxy probe rejects invalid ports', () async {
    await expectLater(probeCodexProxy(0), throwsRangeError);
  });

  test('Codex dotenv preview uses the selected local HTTP port', () {
    expect(
      codexProxyDotEnv(8088),
      'HTTP_PROXY=http://127.0.0.1:8088\n'
      'HTTPS_PROXY=http://127.0.0.1:8088\n',
    );
  });

  test('Codex dotenv preview rejects invalid ports', () {
    expect(() => codexProxyDotEnv(0), throwsRangeError);
    expect(() => codexProxyDotEnv(65536), throwsRangeError);
  });

  test('PowerShell proxy command sets HTTP, HTTPS and ALL proxy variables', () {
    expect(
      proxyEnvCommand(7890, isWindows: true),
      "\$env:HTTP_PROXY = 'http://127.0.0.1:7890'; "
      "\$env:HTTPS_PROXY = 'http://127.0.0.1:7890'; "
      "\$env:ALL_PROXY = 'http://127.0.0.1:7890'",
    );
  });

  test('POSIX proxy command replaces both uppercase and lowercase values', () {
    expect(
      proxyEnvCommand(7890, isWindows: false),
      "export http_proxy='http://127.0.0.1:7890' "
      "https_proxy='http://127.0.0.1:7890' "
      "all_proxy='http://127.0.0.1:7890' "
      "HTTP_PROXY='http://127.0.0.1:7890' "
      "HTTPS_PROXY='http://127.0.0.1:7890' "
      "ALL_PROXY='http://127.0.0.1:7890'",
    );
  });

  test('applies changes in the order they come', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    unawaited(queue.apply(_state(isStart: true)));
    await queue.apply(_state(isStart: false));

    expect(proxy.calls, ['start 7890', 'stop']);
  });

  test('close stops last and drops the starts queued before it', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);
    final inFlight = Completer<bool>();
    proxy.held = inFlight.future;

    unawaited(queue.apply(_state(isStart: true)));
    await pumpEventQueue();
    unawaited(queue.apply(_state(isStart: true)));
    final closed = queue.close();
    await pumpEventQueue();
    expect(proxy.calls, ['start 7890']);

    inFlight.complete(true);
    await closed;
    await queue.apply(_state(isStart: true));

    expect(proxy.calls, ['start 7890', 'stop']);
  });

  test('a failing call does not stall the queue', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);
    proxy.failure = StateError('channel gone');

    await queue.apply(_state(isStart: true));
    await queue.apply(_state(isStart: false));

    expect(proxy.calls, ['start 7890', 'stop']);
  });

  test('failed Mihomo start rolls back immediately', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);
    proxy.held = Future.value(false);

    await queue.apply(_state(isStart: true));
    expect(proxy.calls, ['start 7890', 'stop']);

    await queue.apply(_state(isStart: true));
    await queue.apply(_state(isStart: false));
    expect(proxy.calls, ['start 7890', 'stop', 'start 7890', 'stop']);
  });

  test('leaves a proxy it never set alone', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    await queue.apply(_state(isStart: false));
    await queue.close();

    expect(proxy.calls, isEmpty);
  });

  test(
    'native owner keeps Mihomo watcher updates from overriding its port',
    () async {
      final proxy = _FakeProxy();
      final queue = SystemProxyQueue(proxy);

      await queue.apply(_state(isStart: true));
      expect(await queue.activateNative(8090, const []), isTrue);
      expect(queue.nativeHttpPort, 8090);
      await queue.apply(_state(isStart: false));
      await queue.apply(_state(isStart: true));
      await queue.releaseNative();
      expect(queue.nativeHttpPort, isNull);
      await queue.apply(_state(isStart: true));

      expect(proxy.calls, ['start 7890', 'start 8090', 'stop', 'start 7890']);
    },
  );

  test(
    'failed native proxy activation returns false and restores ownership',
    () async {
      final proxy = _FakeProxy();
      final queue = SystemProxyQueue(proxy);
      proxy.held = Future.value(false);

      expect(await queue.activateNative(8090, const []), isFalse);
      expect(queue.nativeHttpPort, isNull);
      await queue.apply(_state(isStart: true));
      expect(proxy.calls, ['start 8090', 'stop', 'start 7890']);
    },
  );

  test('native HTTP port is exposed only after activation succeeds', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);
    final inFlight = Completer<bool>();
    proxy.held = inFlight.future;

    final activation = queue.activateNative(8090, const []);
    await pumpEventQueue();
    expect(queue.nativeHttpPort, isNull);
    inFlight.complete(true);
    expect(await activation, isTrue);
    expect(queue.nativeHttpPort, 8090);
  });

  test('native activation exception releases ownership', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);
    proxy.failure = StateError('channel gone');

    expect(await queue.activateNative(8090, const []), isFalse);
    await queue.apply(_state(isStart: true));
    await queue.apply(_state(isStart: false));

    expect(proxy.calls, ['start 8090', 'stop', 'start 7890', 'stop']);
  });

  test('explicit Mihomo release reports failure and can be retried', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);
    await queue.apply(_state(isStart: true));
    proxy.held = Future.value(false);
    await expectLater(queue.releaseMihomo(), throwsStateError);
    await queue.releaseMihomo();
    expect(proxy.calls, ['start 7890', 'stop', 'stop']);
  });

  test('failed native release retains ownership and can be retried', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);
    expect(await queue.activateNative(8090, const []), isTrue);
    proxy.held = Future.value(false);
    await expectLater(queue.releaseNative(), throwsStateError);
    expect(queue.nativeHttpPort, isNull);
    await queue.apply(_state(isStart: true));
    expect(proxy.calls, ['start 8090', 'stop']);
    await queue.releaseNative();
    await queue.apply(_state(isStart: true));
    expect(proxy.calls, ['start 8090', 'stop', 'stop', 'start 7890']);
  });

  test('native release exception does not lose ownership', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);
    expect(await queue.activateNative(8090, const []), isTrue);
    proxy.failure = StateError('channel gone');
    await expectLater(queue.releaseNative(), throwsStateError);
    await queue.releaseNative();
    expect(proxy.calls, ['start 8090', 'stop', 'stop']);
  });

  test('closing the queue stops the native proxy owner', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    expect(await queue.activateNative(8090, const []), isTrue);
    await queue.close();
    expect(queue.nativeHttpPort, isNull);
    expect(proxy.calls, ['start 8090', 'stop']);
  });

  test('tries a failed stop again on close', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    await queue.apply(_state(isStart: true));
    proxy.held = Future.value(false);
    await queue.apply(_state(isStart: false));
    await queue.close();
    await queue.close();

    expect(proxy.calls, ['start 7890', 'stop', 'stop']);
  });
}
