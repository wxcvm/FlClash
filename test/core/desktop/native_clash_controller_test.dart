import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/core/connection_topology.dart';
import 'package:fl_clash/core/desktop/native_clash_controller.dart';
import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> controllerConfig(String address, String secret) => {
  'experimental': {
    'clash_api': {'external_controller': address, 'secret': secret},
  },
  'outbounds': [
    {'type': 'urltest', 'url': 'https://probe.example/generate_204'},
  ],
};

Map<String, dynamic> connection() => {
  'id': 'c1',
  'start': '2026-11-24T10:00:00Z',
  'metadata': {
    'network': 'tcp',
    'sourceIP': '172.19.0.1',
    'processPath': 'browser.exe',
    'host': 'example.test',
  },
  'chains': ['exit', 'selector'],
  'rule': 'final',
  'rulePayload': '',
  'upload': 10,
  'download': 20,
};

void main() {
  test('only explicitly authenticated IPv4 loopback is accepted', () {
    expect(
      NativeClashController.fromConfig(
        controllerConfig('127.0.0.1:9090', 'token'),
      ),
      isNotNull,
    );
    for (final address in [
      '0.0.0.0:9090',
      '192.168.1.2:9090',
      '127.0.0.1:0',
      '127.0.0.1:65536',
      'https://127.0.0.1:9090',
    ]) {
      expect(
        NativeClashController.fromConfig(controllerConfig(address, 'token')),
        isNull,
      );
    }
    expect(
      NativeClashController.fromConfig(controllerConfig('127.0.0.1:9090', '')),
      isNull,
    );
  });

  test(
    'fromSpec has no controller without authenticated loopback config',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'native-controller-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/config.json');
      await file.writeAsString(jsonEncode({'outbounds': []}));
      final spec = NativeCoreSpec(
        kind: NativeCoreKind.singBox,
        executable: 'unused',
        configPath: file.path,
      );

      expect(await NativeClashController.fromSpec(spec), isNull);
    },
  );

  test('native graph preserves reported exit-first chain and traffic', () {
    final rows = nativeClashConnections({
      'connections': [connection()],
    });
    final route = connectionRoutes(rows).single;
    expect(route.hops, ['selector', 'exit']);
    expect(route.source, 'browser.exe');
    expect(route.traffic, 30);
    expect(
      connectionRoutes(
        nativeClashConnections({
          'connections': [
            {...connection(), 'chains': null},
          ],
        }),
      ).single.hops,
      isEmpty,
    );
    expect(
      () => nativeClashConnections({'connections': 'invalid'}),
      throwsFormatException,
    );
  });

  test(
    'a stalled delay body times out and immediate retest can succeed',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final flushed = Completer<void>();
        var calls = 0;
        server.listen((request) async {
          request.response.bufferOutput = false;
          request.response.write('{"delay":');
          await request.response.flush();
          if (++calls == 1) {
            flushed.complete();
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 25));
          request.response.write('42}');
          await request.response.close();
        });
        final api = NativeClashController.fromConfig(
          controllerConfig('127.0.0.1:${server.port}', 'synthetic-only'),
        )!;
        final result = expectLater(
          api.testDelay('fixture', deadline: const Duration(milliseconds: 350)),
          throwsA(isA<TimeoutException>()),
        );
        await flushed.future;
        await result;
        expect(
          await api.testDelay('fixture', deadline: const Duration(seconds: 2)),
          42,
        );
        expect(calls, 2);
      }, _LoopbackHttpOverrides());
    },
  );

  test(
    'controller 429 status is reported before an unfinished error body',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          request.response.statusCode = HttpStatus.tooManyRequests;
          request.response.bufferOutput = false;
          request.response.write('unfinished');
          await request.response.flush();
        });
        final api = NativeClashController.fromConfig(
          controllerConfig('127.0.0.1:${server.port}', 'synthetic-only'),
        )!;
        await expectLater(
          api.testDelay('fixture', deadline: const Duration(seconds: 2)),
          throwsA(
            isA<HttpException>().having(
              (error) => error.message,
              'message',
              'Native delay HTTP 429',
            ),
          ),
        );
      }, _LoopbackHttpOverrides());
    },
  );

  test(
    'local API sends bearer credentials and reads actual selections',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final paths = <String>[];
        final methods = <String>[];
        final bodies = <String>[];
        final delayUrls = <String>[];
        server.listen((request) async {
          paths.add(request.uri.path);
          methods.add(request.method);
          if (request.headers.value(HttpHeaders.authorizationHeader) !=
              'Bearer test-secret') {
            request.response.statusCode = HttpStatus.unauthorized;
          } else if (request.uri.path == '/connections') {
            request.response.write(
              jsonEncode({
                'connections': [connection()],
              }),
            );
          } else if (request.uri.path == '/proxies' &&
              request.method == 'GET') {
            request.response.write(
              jsonEncode({
                'proxies': {
                  'GLOBAL': {
                    'all': ['selector'],
                    'now': 'selector',
                  },
                  'selector': {
                    'type': 'Selector',
                    'all': ['exit', 'backup'],
                    'now': 'exit',
                  },
                  'exit': {
                    'type': 'VLESS',
                    'history': [
                      {'delay': 88},
                    ],
                  },
                },
              }),
            );
          } else if (request.uri.path == '/proxies/exit/delay' &&
              request.method == 'GET') {
            delayUrls.add(request.uri.queryParameters['url'] ?? '');
            request.response.write(jsonEncode({'delay': 42}));
          } else if (request.uri.path == '/proxies/selector' &&
              request.method == 'PUT') {
            bodies.add(await utf8.decoder.bind(request).join());
            request.response.statusCode = HttpStatus.noContent;
          } else {
            request.response.statusCode = HttpStatus.notFound;
          }
          await request.response.close();
        });
        final api = NativeClashController.fromConfig(
          controllerConfig('127.0.0.1:${server.port}', 'test-secret'),
        )!;
        expect((await api.connections()).single.id, 'c1');
        final group = (await api.groups()).single;
        expect(group.members, ['exit', 'backup']);
        expect(group.selectedDelayMs, 88);
        await api.select('selector', 'backup');
        expect(await api.testDelay('exit'), 42);
        expect(delayUrls, ['https://probe.example/generate_204']);
        expect(paths, [
          '/connections',
          '/proxies',
          '/proxies',
          '/proxies/selector',
          '/proxies/exit/delay',
        ]);
        expect(methods, ['GET', 'GET', 'GET', 'PUT', 'GET']);
        expect(bodies, ['{"name":"backup"}']);
        await expectLater(
          api.select('selector', 'missing'),
          throwsA(isA<StateError>()),
        );
      }, _LoopbackHttpOverrides());
    },
  );
}

// Keep the real socket test isolated from widget-test HTTP overrides.
class _LoopbackHttpOverrides extends HttpOverrides {}
