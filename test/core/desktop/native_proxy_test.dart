import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/core/desktop/native_proxy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('native dual-stack evidence uses its own addresses and interface', () {
    const tun = NativeTunConfiguration(
      interfaceName: 'native',
      ipv4Addresses: ['192.0.2.1'],
      ipv6Addresses: ['fd12::1'],
    );
    final snapshot = <String, dynamic>{
      'state': 'observed',
      'interfaces': [
        {
          'name': 'native',
          'up': true,
          'addresses': ['192.0.2.1/30', 'fd12::1/64'],
        },
      ],
    };
    expect(windowsSnapshotHasNativeTun(snapshot, tun), isTrue);
    (snapshot['interfaces'] as List).single['name'] = 'Mihomo';
    expect(windowsSnapshotHasNativeTun(snapshot, tun), isFalse);
    snapshot['state'] = 'stale';
    expect(windowsSnapshotHasNativeTun(snapshot, tun), isNull);
  });
  late Directory temp;
  late File file;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('native proxy ');
    file = File(p.join(temp.path, 'config.json'));
  });

  tearDown(() async => temp.delete(recursive: true));

  Future<NativeHttpEndpoint?> resolve(
    NativeCoreKind kind,
    List<Object?> inbounds,
  ) async {
    await file.writeAsString(jsonEncode({'inbounds': inbounds}));
    return detectNativeHttpEndpoint(
      NativeCoreSpec(
        kind: kind,
        executable: kind.executableName,
        configPath: file.path,
      ),
    );
  }

  test('sing-box mixed and HTTP inbounds support system HTTP proxy', () async {
    for (final type in ['mixed', 'http']) {
      final endpoint = await resolve(NativeCoreKind.singBox, [
        {'type': type, 'listen': '127.0.0.1', 'listen_port': 7890},
      ]);
      expect(endpoint?.port, 7890);
    }
  });

  test('Hysteria YAML HTTP listener supports native proxy takeover', () async {
    final spec = NativeCoreSpec(
      kind: NativeCoreKind.hysteria2,
      executable: 'hysteria',
      configPath: file.path,
    );
    await file.writeAsString(
      'server: example.org:443\nhttp:\n  listen: 127.0.0.1:8080\n',
    );
    expect((await detectNativeHttpEndpoint(spec))?.port, 8080);

    await file.writeAsString(
      'server: example.org:443\nhttp:\n'
      '  listen: 127.0.0.1:8080\n  username: person\n',
    );
    expect(await detectNativeHttpEndpoint(spec), isNull);

    await file.writeAsString(
      'server: example.org:443\nhttp:\n  listen: 0.0.0.0:8080\n',
    );
    expect(await detectNativeHttpEndpoint(spec), isNull);

    await file.writeAsString('not: [');
    expect(await detectNativeHttpEndpoint(spec), isNull);
  });

  test('Xray HTTP inbound supports system HTTP proxy', () async {
    final endpoint = await resolve(NativeCoreKind.xray, [
      {'protocol': 'http', 'listen': '127.0.0.1', 'port': 10809},
    ]);
    expect(endpoint?.port, 10809);
  });

  test(
    'does not treat SOCKS, wildcard or authenticated listeners as HTTP',
    () async {
      expect(
        await resolve(NativeCoreKind.singBox, [
          {'type': 'socks', 'listen': '127.0.0.1', 'listen_port': 7890},
        ]),
        isNull,
      );
      expect(
        await resolve(NativeCoreKind.singBox, [
          {'type': 'mixed', 'listen': '0.0.0.0', 'listen_port': 7890},
        ]),
        isNull,
      );
      expect(
        await resolve(NativeCoreKind.singBox, [
          {
            'type': 'http',
            'listen': '127.0.0.1',
            'listen_port': 7890,
            'users': [
              {'username': 'user', 'password': 'secret'},
            ],
          },
        ]),
        isNull,
      );
      expect(
        await resolve(NativeCoreKind.xray, [
          {
            'protocol': 'http',
            'listen': '127.0.0.1',
            'port': 10809,
            'settings': {
              'accounts': [
                {'user': 'u', 'pass': 'p'},
              ],
            },
          },
        ]),
        isNull,
      );
    },
  );

  test('ambiguous and invalid listener ports are not auto-selected', () async {
    expect(
      await resolve(NativeCoreKind.singBox, [
        {'type': 'mixed', 'listen': '127.0.0.1', 'listen_port': 7890},
        {'type': 'http', 'listen': '127.0.0.1', 'listen_port': 7891},
      ]),
      isNull,
    );
    for (final port in [-1, 0, 65536, '7890']) {
      expect(
        await resolve(NativeCoreKind.xray, [
          {'protocol': 'http', 'listen': '127.0.0.1', 'port': port},
        ]),
        isNull,
      );
    }
  });

  test(
    'sing-box auto-route TUN is detected independently of HTTP inbounds',
    () async {
      await file.writeAsString(
        jsonEncode({
          'inbounds': [
            {
              'type': 'tun',
              'interface_name': 'sing-tun',
              'address': ['172.18.0.1/30'],
              'auto_route': true,
              'dns_mode': 'native',
            },
          ],
        }),
      );
      final spec = NativeCoreSpec(
        kind: NativeCoreKind.singBox,
        executable: 'sing-box',
        configPath: file.path,
      );
      final tun = await detectNativeTunConfiguration(spec);
      expect(tun?.interfaceName, 'sing-tun');
      expect(tun?.dnsMode, 'native');
      expect(await detectNativeHttpEndpoint(spec), isNull);
      expect(
        await detectNativeTunConfiguration(
          NativeCoreSpec(
            kind: NativeCoreKind.xray,
            executable: 'xray',
            configPath: file.path,
          ),
        ),
        isNull,
      );
    },
  );

  test('TUN without auto_route does not claim system routing', () async {
    await file.writeAsString(
      jsonEncode({
        'inbounds': [
          {'type': 'tun', 'auto_route': false},
        ],
      }),
    );
    expect(
      await detectNativeTunConfiguration(
        NativeCoreSpec(
          kind: NativeCoreKind.singBox,
          executable: 'sing-box',
          configPath: file.path,
        ),
      ),
      isNull,
    );
  });

  test('multiple auto-route TUN inbounds are not silently selected', () async {
    await file.writeAsString(
      jsonEncode({
        'inbounds': [
          {'type': 'tun', 'auto_route': true},
          {'type': 'tun', 'auto_route': true},
        ],
      }),
    );
    expect(
      await detectNativeTunConfiguration(
        NativeCoreSpec(
          kind: NativeCoreKind.singBox,
          executable: 'sing-box',
          configPath: file.path,
        ),
      ),
      isNull,
    );
  });

  test('invalid JSON has no detected HTTP inbound', () async {
    await file.writeAsString('not json');
    expect(
      await detectNativeHttpEndpoint(
        NativeCoreSpec(
          kind: NativeCoreKind.singBox,
          executable: 'sing-box',
          configPath: file.path,
        ),
      ),
      isNull,
    );
  });

  test('preflight detects an occupied loopback HTTP port', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final endpoint = NativeHttpEndpoint(server.port);
    try {
      expect(await isNativeHttpPortAvailable(endpoint), isFalse);
    } finally {
      await server.close();
    }
    expect(await isNativeHttpPortAvailable(endpoint), isTrue);
  });

  test(
    'readiness with a stalled response is still bound by the original deadline',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final release = Completer<void>();
      var requests = 0;
      addTearDown(() async {
        release.complete();
        await server.close(force: true);
      });
      server.listen((request) async {
        requests++;
        await release.future;
      });
      final endpoint = NativeHttpEndpoint(server.port);
      expect(
        await waitForNativeHttpEndpoint(
          endpoint,
          timeout: const Duration(milliseconds: 250),
          probeUrl: Uri.parse('http://probe.invalid/generate_204'),
        ).timeout(const Duration(seconds: 3)),
        isFalse,
      );
      expect(requests, 1);
    }, _LoopbackHttpOverrides()),
  );

  test(
    'readiness requires a response from the proxy, not only its port',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <Uri>[];
      final target = Uri.parse('http://probe.invalid/generate_204');
      var status = HttpStatus.badGateway;
      server.listen((request) async {
        requests.add(request.uri);
        request.response.statusCode = requests.length == 1
            ? HttpStatus.badGateway
            : status;
        await request.response.close();
      });
      final endpoint = NativeHttpEndpoint(server.port);
      Future<bool> ready() => waitForNativeHttpEndpoint(
        endpoint,
        timeout: const Duration(seconds: 1),
        probeUrl: target,
      );
      expect(await ready(), isFalse);
      expect(requests.length, greaterThan(1));
      expect(requests, everyElement(target));
      requests.clear();
      status = HttpStatus.noContent;
      expect(await ready(), isTrue);
      expect(requests, [target, target]);
    }, _LoopbackHttpOverrides()),
  );
}

class _LoopbackHttpOverrides extends HttpOverrides {}
