import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/http.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

class _FakeCertificate implements X509Certificate {
  @override
  String get issuer => 'CN=Untrusted';

  @override
  String get subject => 'CN=example.com';

  @override
  DateTime get startValidity => DateTime(2026);

  @override
  DateTime get endValidity => DateTime(2027);

  @override
  Uint8List get der => Uint8List(0);

  @override
  String get pem => '';

  @override
  Uint8List get sha1 => Uint8List(0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer buildContainer({
    bool running = true,
    String? currentSsid,
    List<String> excludeSSIDs = const [],
    int mixedPort = 7890,
    bool checkCertificate = true,
  }) {
    final container = ProviderContainer(
      overrides: [excludeSSIDsProvider.overrideWithValue(excludeSSIDs)],
    );
    addTearDown(container.dispose);
    container.read(runTimeProvider.notifier).value = running ? 1 : null;
    container.read(currentSSIDProvider.notifier).value = currentSsid;
    container.read(patchClashConfigProvider.notifier).value =
        const PatchClashConfig().copyWith(mixedPort: mixedPort);
    container.read(appSettingProvider.notifier).value = const AppSettingProps()
        .copyWith(checkCertificate: checkCertificate);
    return container;
  }

  final remote = Uri.parse('https://example.com/path');

  test('loopback traffic always bypasses the proxy', () {
    final container = buildContainer();

    for (final host in [
      localhost,
      'localhost',
      '127.0.0.9',
      '[::1]',
      '[0:0:0:0:0:0:0:1]',
    ]) {
      expect(
        FlClashHttpOverrides.findProxyForReader(
          container.read,
          Uri.parse('http://$host:9090/ui'),
          nativeProxyState: () => fail('Local requests never read proxy state'),
        ),
        'DIRECT',
      );
    }
    for (final host in ['localhost.example', '[2001:db8::1]']) {
      expect(
        FlClashHttpOverrides.findProxyFor(
          container,
          Uri.parse('http://$host/'),
        ),
        'PROXY localhost:7890',
      );
    }
  });

  test('native desktop proxy wins even when the Mihomo runtime is stopped', () {
    final container = buildContainer(running: false);
    container.read(networkSettingProvider.notifier).value = const NetworkProps()
        .copyWith(
          authentication: const AuthenticationProps(
            enable: true,
            username: 'mihomo',
            password: 'pass',
          ),
        );
    var port = 18181;
    String proxy() => FlClashHttpOverrides.findProxyForReader(
      container.read,
      remote,
      nativeProxyState: () => (ownsConnection: true, port: port),
    );
    expect(proxy(), 'PROXY 127.0.0.1:18181');
    port = 18182;
    expect(proxy(), 'PROXY 127.0.0.1:18182');
  });

  test(
    'native handoff without a verified port never borrows the Mihomo port',
    () {
      final container = buildContainer();
      for (final port in <int?>[null, 0, -1, 65536]) {
        expect(
          FlClashHttpOverrides.findProxyForReader(
            container.read,
            remote,
            nativeProxyState: () => (ownsConnection: true, port: port),
          ),
          'DIRECT',
        );
      }
      expect(
        FlClashHttpOverrides.findProxyFor(container, remote),
        'PROXY localhost:7890',
      );
    },
  );

  test('suspension also bypasses a running native proxy', () {
    final container = buildContainer(
      currentSsid: 'Office Wi-Fi',
      excludeSSIDs: const ['Office Wi-Fi'],
    );
    expect(
      FlClashHttpOverrides.findProxyForReader(
        container.read,
        remote,
        nativeProxyState: () => (ownsConnection: true, port: 18181),
      ),
      'DIRECT',
    );
  });

  test('rejects invalid Mihomo ports even when runtime state is stale', () {
    for (final port in [-1, 0, 65536, 1, 65535]) {
      final container = ProviderContainer(
        overrides: [
          patchClashConfigProvider.overrideWithBuild(
            (_, _) => PatchClashConfig(mixedPort: port),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(runTimeProvider.notifier).value = 1;
      expect(
        FlClashHttpOverrides.findProxyFor(container, remote),
        port > 0 && port <= 65535 ? 'PROXY localhost:$port' : 'DIRECT',
      );
    }
  });

  test('routes through the mixed port while the core is running', () {
    final container = buildContainer(mixedPort: 7891);

    expect(
      FlClashHttpOverrides.findProxyFor(container, remote),
      'PROXY localhost:7891',
    );
  });

  test('carries credentials when local authentication is enabled', () {
    final container = buildContainer();
    container.read(networkSettingProvider.notifier).value = const NetworkProps()
        .copyWith(
          authentication: const AuthenticationProps(
            enable: true,
            username: 'user',
            password: 'pass',
          ),
        );

    expect(
      FlClashHttpOverrides.findProxyFor(container, remote),
      'PROXY user:pass@localhost:7890',
    );

    container.read(networkSettingProvider.notifier).value = const NetworkProps()
        .copyWith(
          authentication: const AuthenticationProps(
            enable: false,
            username: 'user',
          ),
        );
    expect(
      FlClashHttpOverrides.findProxyFor(container, remote),
      'PROXY localhost:7890',
    );
  });

  test('bypasses the proxy when the core is not running', () {
    final container = buildContainer(running: false);

    expect(FlClashHttpOverrides.findProxyFor(container, remote), 'DIRECT');
  });

  test('bypasses the proxy on an excluded SSID', () {
    final container = buildContainer(
      currentSsid: 'Office Wi-Fi',
      excludeSSIDs: const ['Office Wi-Fi'],
    );

    expect(FlClashHttpOverrides.findProxyFor(container, remote), 'DIRECT');
  });

  test('keeps proxying when the current SSID is not excluded', () {
    final container = buildContainer(
      currentSsid: 'Home Wi-Fi',
      excludeSSIDs: const ['Office Wi-Fi'],
    );

    expect(
      FlClashHttpOverrides.findProxyFor(container, remote),
      'PROXY localhost:7890',
    );
  });

  test('an untrusted certificate is rejected by default', () {
    final container = buildContainer();

    expect(
      FlClashHttpOverrides.allowBadCertificate(
        container,
        _FakeCertificate(),
        'example.com',
        443,
      ),
      isFalse,
    );
  });

  test('turning the check off accepts an untrusted certificate', () {
    final container = buildContainer(checkCertificate: false);

    expect(
      FlClashHttpOverrides.allowBadCertificate(
        container,
        _FakeCertificate(),
        'example.com',
        443,
      ),
      isTrue,
    );
  });
}
