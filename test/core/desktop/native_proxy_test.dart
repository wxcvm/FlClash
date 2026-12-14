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

  group('Windows native TUN route evidence', () {
    const tun = NativeTunConfiguration(
      interfaceName: 'native',
      ipv4Addresses: ['172.19.0.1'],
      ipv6Addresses: ['fdfe:dcba:9876::1'],
    );
    const ipv6Only = NativeTunConfiguration(
      ipv6Addresses: ['fdfe:dcba:9876::1'],
    );
    Map<String, dynamic> row(int index, String prefix) => {
      'interface-index': index,
      'prefix': prefix,
    };
    Map<String, dynamic> sample(Object? routes) => {
      'state': 'observed',
      'interfaces': [
        <String, dynamic>{
          'index': 7,
          'name': 'native',
          'up': true,
          'addresses': ['172.19.0.1/30', 'fdfe:dcba:9876::1/126'],
        },
      ],
      'routes': routes,
    };
    final v4 = row(7, '172.19.0.0/30');
    final v6 = row(7, 'fdfe:dcba:9876::/126');

    test('accepts both families on the matching adapter', () {
      expect(windowsSnapshotHasNativeTun(sample([v6, v4]), tun), isTrue);
      expect(
        windowsSnapshotHasNativeTun(
          sample([row(7, '0.0.0.0/0'), row(7, '::/0')]),
          tun,
        ),
        isTrue,
      );
      expect(windowsSnapshotHasNativeTun(sample([v6]), ipv6Only), isTrue);
    });

    test('matches equivalent IPv6 forms without joining different zones', () {
      const expanded = NativeTunConfiguration(
        ipv6Addresses: ['FDFE:DCBA:9876:0:0:0:0:1'],
      );
      final data = sample([v6]);
      final item = (data['interfaces'] as List).single;
      expect(windowsSnapshotHasNativeTun(data, expanded), isTrue);
      item['addresses'] = ['FDFE:DCBA:9876:0:0:0:0:1/126'];
      expect(windowsSnapshotHasNativeTun(data, ipv6Only), isTrue);
      item['addresses'] = ['fdfe:dcba:9876::2/126'];
      expect(windowsSnapshotHasNativeTun(data, expanded), isFalse);
      item['addresses'] = ['fe80::1%2/64'];
      expect(
        windowsSnapshotHasNativeTun(
          data,
          const NativeTunConfiguration(ipv6Addresses: ['fe80::1%1']),
        ),
        isFalse,
      );
    });

    test('an up adapter with an empty route table is not ready', () {
      for (final routes in [[], null, 'unavailable']) {
        expect(windowsSnapshotHasNativeTun(sample(routes), tun), isFalse);
      }
    });

    test('does not borrow routes from another adapter', () {
      final foreign = [row(8, '0.0.0.0/0'), row(8, '::/0')];
      for (final routes in [
        foreign,
        [v4, ...foreign],
        [v6, ...foreign],
      ]) {
        expect(windowsSnapshotHasNativeTun(sample(routes), tun), isFalse);
      }
    });

    test('requires a route for each configured family', () {
      expect(windowsSnapshotHasNativeTun(sample([v4]), tun), isFalse);
      expect(windowsSnapshotHasNativeTun(sample([v6]), tun), isFalse);
      expect(windowsSnapshotHasNativeTun(sample([v4]), ipv6Only), isFalse);
    });

    test('ignores malformed or unowned route rows', () {
      for (final prefix in ['::', '::/129', 'x/0', '::/-1', '::/0/0']) {
        expect(
          windowsSnapshotHasNativeTun(sample([v4, row(7, prefix)]), tun),
          isFalse,
        );
      }
      for (final index in [null, -1, 0, '7', 7.0]) {
        final data = sample([v4, v6]);
        (data['interfaces'] as List).single['index'] = index;
        expect(windowsSnapshotHasNativeTun(data, tun), isFalse);
      }
    });

    test('waits for routes after the addresses become visible', () async {
      var calls = 0;
      final ready = await waitForWindowsNativeTun(
        tun,
        timeout: const Duration(seconds: 2),
        snapshot: () async => sample(++calls == 1 ? [v4] : [v4, v6]),
      );
      expect(ready, isTrue);
      expect(calls, 2);
    });

    test('a stale IPv6 snapshot can be followed by valid evidence', () async {
      var calls = 0;
      final ready = await waitForWindowsNativeTun(
        ipv6Only,
        timeout: const Duration(seconds: 2),
        snapshot: () async => ++calls == 1 ? {'state': 'stale'} : sample([v6]),
      );
      expect(ready, isTrue);
      expect(calls, 2);
    });

    test('inconclusive samples cannot erase an observed failure', () async {
      var calls = 0;
      final ready = await waitForWindowsNativeTun(
        ipv6Only,
        timeout: const Duration(milliseconds: 400),
        snapshot: () async => ++calls == 1
            ? {
                ...sample([v6]),
                'interfaces': [],
              }
            : {'state': 'inconclusive'},
      );
      expect(ready, isFalse);
      expect(calls, greaterThan(1));
    });

    test(
      'does not downgrade a full snapshot to address-only evidence',
      () async {
        var calls = 0;
        final ready = await waitForWindowsNativeTun(
          tun,
          timeout: const Duration(seconds: 2),
          snapshot: () async => switch (++calls) {
            1 => sample([]),
            2 => sample([])..remove('routes'),
            _ => sample([v4, v6]),
          },
        );
        expect(ready, isTrue);
        expect(calls, 3);
      },
    );

    test('IPv6-only unsupported snapshots remain unverifiable', () async {
      expect(
        await waitForWindowsNativeTun(
          ipv6Only,
          snapshot: () async => {'state': 'unsupported'},
        ),
        isNull,
      );
    });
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

  group('Windows static sing-box auto-route policy', () {
    Future<NativeTunConfiguration> parse({
      Object addresses = const ['172.19.0.1/30'],
      Object? include,
      Object? exclude,
      Object? dynamicSet,
    }) async {
      await file.writeAsString(
        jsonEncode({
          'inbounds': [
            {
              'type': 'tun',
              'auto_route': true,
              'address': addresses,
              'route_address': ?include,
              'route_exclude_address': ?exclude,
              'route_address_set': ?dynamicSet,
            },
          ],
        }),
      );
      return (await detectNativeTunConfiguration(
        NativeCoreSpec(
          kind: NativeCoreKind.singBox,
          executable: 'sing-box',
          configPath: file.path,
        ),
      ))!;
    }

    Map<String, dynamic> sample(List<String> prefixes) => {
      'state': 'observed',
      'interfaces': [
        {
          'index': 7,
          'up': true,
          'addresses': ['172.19.0.1/30', 'fdfe:dcba:9876::1/126'],
        },
      ],
      'routes': [
        for (final prefix in prefixes) {'interface-index': 7, 'prefix': prefix},
        {'interface-index': 11, 'prefix': '0.0.0.0/0'},
        {'interface-index': 11, 'prefix': '::/0'},
      ],
    };

    test('on-link and host routes alone cannot establish auto-route', () async {
      final tun = await parse();
      expect(
        windowsSnapshotHasNativeTun(
          sample(['172.19.0.0/30', '172.19.0.1/32', '224.0.0.0/4']),
          tun,
        ),
        isFalse,
      );
      expect(windowsSnapshotHasNativeTun(sample(['0.0.0.0/0']), tun), isTrue);
    });

    test(
      'adjacent split prefixes can cover a default in either order',
      () async {
        final tun = await parse();
        expect(
          windowsSnapshotHasNativeTun(
            sample(['128.0.0.0/1', '0.0.0.0/2', '64.0.0.0/2', '0.0.0.0/1']),
            tun,
          ),
          isTrue,
        );
        expect(
          windowsSnapshotHasNativeTun(
            sample(['0.0.0.0/1', '128.0.0.0/2']),
            tun,
          ),
          isFalse,
        );
      },
    );

    test(
      'single-address config and custom split policy accept only intended ranges',
      () async {
        final tun = await parse(
          addresses: '172.19.0.1/30',
          include: '198.51.100.0/24',
        );
        expect(
          windowsSnapshotHasNativeTun(
            sample(['198.51.100.128/25', '198.51.100.0/25']),
            tun,
          ),
          isTrue,
        );
        expect(
          windowsSnapshotHasNativeTun(sample(['192.0.2.0/24']), tun),
          isFalse,
        );
      },
    );

    test(
      'subtracts overlapping and repeated exclusions before comparison',
      () async {
        final tun = await parse(
          include: ['192.0.2.0/24', '192.0.2.64/26'],
          exclude: ['192.0.2.64/26', '192.0.2.96/27', '192.0.2.64/26'],
        );
        expect(
          windowsSnapshotHasNativeTun(
            sample(['192.0.2.128/25', '192.0.2.0/26']),
            tun,
          ),
          isTrue,
        );
        expect(
          windowsSnapshotHasNativeTun(
            sample(['192.0.2.64/26', '192.0.2.128/25']),
            tun,
          ),
          isFalse,
        );
      },
    );

    test(
      'an exclusion covering several targets is deducted from each',
      () async {
        final tun = await parse(
          include: ['10.1.0.0/16', '10.5.0.0/16', '203.0.113.1/32'],
          exclude: '10.0.0.0/8',
        );
        expect(
          windowsSnapshotHasNativeTun(sample(['203.0.113.1/32']), tun),
          isTrue,
        );
        expect(
          windowsSnapshotHasNativeTun(sample(['203.0.113.2/32']), tun),
          isFalse,
        );
      },
    );

    test(
      'an unexcluded single IPv6 host at the boundary must be present',
      () async {
        final tun = await parse(
          addresses: ['fdfe:dcba:9876::1/126'],
          include: 'ffff:ffff:ffff:ffff:ffff:ffff:ffff:fffc/126',
          exclude: ['ffff:ffff:ffff:ffff:ffff:ffff:ffff:fffc/127'],
        );
        expect(
          windowsSnapshotHasNativeTun(
            sample(['ffff:ffff:ffff:ffff:ffff:ffff:ffff:fffe/128']),
            tun,
          ),
          isFalse,
        );
        expect(
          windowsSnapshotHasNativeTun(
            sample(['ffff:ffff:ffff:ffff:ffff:ffff:ffff:fffe/127']),
            tun,
          ),
          isTrue,
        );
      },
    );

    test(
      'a dual-stack custom family leaves the other family at its default',
      () async {
        final tun = await parse(
          addresses: ['172.19.0.1/30', 'fdfe:dcba:9876::1/126'],
          include: '2001:db8::/32',
        );
        expect(
          windowsSnapshotHasNativeTun(
            sample(['172.19.0.0/30', '2001:db8::/32']),
            tun,
          ),
          isFalse,
        );
        expect(
          windowsSnapshotHasNativeTun(
            sample(['2001:db8::/32', '0.0.0.0/0']),
            tun,
          ),
          isTrue,
        );
      },
    );

    test('a fully excluded family requires no route', () async {
      final tun = await parse(
        addresses: ['172.19.0.1/30', 'fdfe:dcba:9876::1/126'],
        exclude: '::/0',
      );
      expect(windowsSnapshotHasNativeTun(sample(['0.0.0.0/0']), tun), isTrue);
      expect(windowsSnapshotHasNativeTun(sample(['::/0']), tun), isFalse);
    });

    test(
      'a deliberately empty policy never announces a verified route',
      () async {
        final tun = await parse(exclude: '0.0.0.0/0');
        expect(
          windowsSnapshotHasNativeTun(sample(['172.19.0.0/30']), tun),
          isNull,
        );
        expect(
          await waitForWindowsNativeTun(
            tun,
            snapshot: () async => sample(['172.19.0.0/30']),
            timeout: const Duration(milliseconds: 250),
          ),
          isNull,
        );
      },
    );

    test(
      'does not guess routes for dynamic rule sets or legacy snapshots',
      () async {
        final dynamic = await parse(dynamicSet: ['one']);
        expect(
          windowsSnapshotHasNativeTun(sample(['192.0.2.0/24']), dynamic),
          isTrue,
        );
        final legacy = sample([])..remove('routes');
        expect(windowsSnapshotHasNativeTun(legacy, await parse()), isTrue);
      },
    );

    test(
      'waits for the second split route before announcing the handoff',
      () async {
        final tun = await parse(include: ['192.0.2.0/24', '203.0.113.0/24']);
        var calls = 0;
        expect(
          await waitForWindowsNativeTun(
            tun,
            timeout: const Duration(seconds: 2),
            snapshot: () async =>
                sample(['192.0.2.0/24', if (++calls > 1) '203.0.113.0/24']),
          ),
          isTrue,
        );
        expect(calls, 2);
      },
    );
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
    'readiness requires a response from the proxy, not only its port',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <Uri>[];
      final target = Uri.parse('http://probe.invalid/generate_204');
      var status = HttpStatus.badGateway;
      server.listen((request) async {
        requests.add(request.uri);
        request.response.statusCode = status;
        await request.response.close();
      });
      final endpoint = NativeHttpEndpoint(server.port);
      Future<bool> ready() => waitForNativeHttpEndpoint(
        endpoint,
        timeout: const Duration(seconds: 1),
        probeUrl: target,
      );
      expect(await ready(), isFalse);
      status = HttpStatus.noContent;
      expect(await ready(), isTrue);
      expect(requests, [target, target]);
    }, _LoopbackHttpOverrides()),
  );

  for (final scenario in ['ready', 'unavailable', 'redirect', 'closed']) {
    test(
      'a dropped startup probe retries once: $scenario on retry',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final target = Uri.parse('http://localhost/generate_204');
        final requests = <Uri>[];
        server.listen((request) async {
          requests.add(request.uri);
          if (requests.length == 1 || scenario == 'closed') {
            final socket = await request.response.detachSocket(
              writeHeaders: false,
            );
            socket.destroy();
            return;
          }
          request.response.statusCode = switch (scenario) {
            'ready' => HttpStatus.noContent,
            'redirect' => HttpStatus.found,
            _ => HttpStatus.badGateway,
          };
          if (scenario == 'redirect') {
            request.response.headers.set(HttpHeaders.locationHeader, '/next');
          }
          await request.response.close();
        });
        expect(
          await waitForNativeHttpEndpoint(
            NativeHttpEndpoint(server.port),
            timeout: const Duration(seconds: 2),
            probeUrl: target,
          ),
          scenario == 'ready',
        );
        expect(requests, [target, target]);
      }, _LoopbackHttpOverrides()),
    );
  }
}

class _LoopbackHttpOverrides extends HttpOverrides {}
