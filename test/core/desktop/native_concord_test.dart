import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/core/clash_native_file.dart';
import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/core/desktop/native_installer.dart';
import 'package:fl_clash/core/desktop/native_proxy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _LoopbackHttpOverrides extends HttpOverrides {}

void main() {
  test('bundled Concord lookup matches platform staging', () {
    for (final abi in [Abi.macosArm64, Abi.macosX64]) {
      expect(bundledConcordPath('MacOS', abi), p.join('MacOS', 'ConcordCore'));
    }
    expect(
      bundledConcordPath('bin', Abi.windowsX64),
      p.join('bin', 'concord', 'concord.exe'),
    );
    expect(
      bundledConcordPath('bin', Abi.linuxX64),
      p.join('bin', 'concord', 'concord'),
    );
  });

  const kind = NativeCoreKind.concord;
  late Directory home;
  setUp(() async {
    home = await Directory.systemTemp.createTemp('concord test ');
  });
  tearDown(() => home.delete(recursive: true));

  test('Concord standalone check and run have different home arguments', () {
    final file = p.join(home.path, 'subscription.yaml');
    expect(kind.checkArguments(file), ['-t', '-c', file]);
    expect(kind.runArguments(file), ['run', '-c', file, '-d', home.path]);
  });

  test(
    'Concord release maps build metadata to verified raw executables',
    () async {
      final bytes = utf8.encode('test executable');
      const name = 'concord-v0.1.0.3-x86_64-pc-windows-msvc.exe';
      final installer = NativeCoreInstaller(
        supportRoot: home.path,
        abi: Abi.windowsX64,
        fetchRelease: (url) async {
          expect(
            url.toString(),
            'https://api.github.com/repos/concord-net/concord/releases/latest',
          );
          return {
            'tag_name': 'v0.1.0+3',
            'assets': [
              {
                'name': name,
                'digest': 'sha256:${sha256.convert(bytes)}',
                'size': bytes.length,
              },
            ],
          };
        },
        fetchArchive: (url, file) async {
          expect(
            url.toString(),
            'https://github.com/concord-net/concord/releases/download/v0.1.0%2B3/$name',
          );
          await file.writeAsBytes(bytes);
        },
      );
      final install = await installer.installLatest(kind);
      expect(await File(install.executable).readAsBytes(), bytes);
      expect(await installer.installedExecutable(kind), install.executable);
      expect(p.basename(install.executable), 'concord.exe');
      expect(
        nativeReleaseAssetName(kind, 'v0.1.0.3', Abi.linuxArm64),
        'concord-v0.1.0.3-aarch64-unknown-linux-gnu',
      );
      expect(
        nativeReleaseAssetName(kind, 'v0.1.0.3', Abi.macosX64),
        'concord-v0.1.0.3-x86_64-apple-darwin',
      );
    },
  );

  test(
    'Concord gets one loopback proxy without the parent control ports',
    () async {
      final file = await createConcordCandidate(
        '''
proxies: []
rules: ['MATCH,DIRECT']
allow-lan: true
external-controller: 0.0.0.0:9090
secret: not-copied
listeners: [{type: mixed, port: 1234}]
tun: {enable: true}
mesh: {tailscale: {enable: true}}
mitm: {enable: true}
dns: {enable: true, listen: '0.0.0.0:53'}
''',
        home,
        17890,
      );
      final data = jsonDecode(await file.readAsString()) as Map;
      for (final key in [
        'mesh',
        'mitm',
        'tun',
        'listeners',
        'external-controller',
        'secret',
      ]) {
        expect(data.containsKey(key), isFalse);
      }
      expect(data['dns'], {'enable': true});
      final spec = NativeCoreSpec(
        kind: kind,
        executable: 'concord',
        configPath: file.path,
      );
      expect((await detectNativeHttpEndpoint(spec))?.port, 17890);
      data['allow-lan'] = true;
      await file.writeAsString(jsonEncode(data));
      expect(await detectNativeHttpEndpoint(spec), isNull);
    },
  );

  test(
    'explicit mesh ignores subscription credentials and control server',
    () async {
      final file = await createConcordCandidate(
        'proxies: []\nmesh: {tailscale: {auth-key: secret, control-url: http://localhost, accept-routes: true}}',
        home,
        17890,
        tailscale: true,
      );
      expect(jsonDecode(await file.readAsString())['mesh'], {
        'tailscale': {
          'enable': true,
          'ephemeral': false,
          'accept-routes': false,
          'exit-node-allow-lan-access': false,
        },
      });
    },
  );

  test(
    'Concord metadata and opt-ins come from the app, not the subscription',
    () async {
      const yaml =
          'proxies: []\nmitm: {enable: true}\nflclash-profile: 2\nmesh: {tailscale: {enable: true}}';
      final ordinary = await createConcordCandidate(yaml, home, 17890);
      final plain = jsonDecode(await ordinary.readAsString()) as Map;
      for (final key in ['mitm', 'flclash-profile', 'mesh']) {
        expect(plain.containsKey(key), isFalse);
      }
      final file = await createConcordCandidate(
        yaml,
        home,
        17890,
        androidSelection: const {},
        profileId: 12,
        includeMitm: true,
      );
      final selected = jsonDecode(await file.readAsString()) as Map;
      expect(selected['mitm'], {'enable': true});
      expect(selected['flclash-profile'], 12);
      expect(selected.containsKey('mesh'), isFalse);
    },
  );

  final cli = Platform.environment['FLCLASH_TEST_CONCORD'];
  if (cli != null) {
    test(
      'official Concord checks the candidate and forwards local HTTP',
      () async {
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        target.listen((request) {
          request.response.write('concord-loopback-ok');
          request.response.close();
        });
        final runtime = NativeCoreRuntime();
        // Another suite in the same bundle can install Flutter's fake HTTP
        // client. Only this loopback proxy request needs a native client.
        TestWidgetsFlutterBinding.ensureInitialized();
        final proxy = HttpOverrides.runWithHttpOverrides(
          () => HttpClient(),
          _LoopbackHttpOverrides(),
        );
        try {
          final lease = await ServerSocket.bind(
            InternetAddress.loopbackIPv4,
            0,
          );
          final port = lease.port;
          await lease.close();
          final file = await createConcordCandidate(
            "proxies: []\nproxy-groups: [{name: Choice, type: select, proxies: [DIRECT, REJECT]}]\nrules: ['MATCH,Choice']\n",
            home,
            port,
          );
          final persistent = await Directory('${home.path}/session').create();
          final spec = NativeCoreSpec(
            kind: kind,
            concordHome: persistent.path,
            executable: cli,
            configPath: file.path,
          );
          await runtime.start(spec);
          final api = runtime.concord!.api;
          expect((await api.capabilities()).implementation, isNotEmpty);
          expect((await api.general()).general.mixedPort, port);
          expect((await api.engineStatus()).state.name, 'running');
          expect((await api.stats()).rss, greaterThanOrEqualTo(0));
          expect(
            (await api
                    .watchTraffic(intervalMs: 1000)
                    .first
                    .timeout(const Duration(seconds: 5)))
                .totalUp,
            greaterThanOrEqualTo(0),
          );
          final session = runtime.concord!;
          final db = UsageDatabase(NativeDatabase.memory());
          usageDatabase = db;
          final usage = session.usage;
          addTearDown(db.close);
          addTearDown(() async {
            if (!usage.closed) await usage.close();
          });
          final opened = Completer<String>();
          session.requests.listen(
            connections: (items, _, _) {
              if (!opened.isCompleted && items.isNotEmpty) {
                opened.complete(items.first.id);
              }
            },
            dns: (_, _) {},
            failed: (feed) => fail('Concord $feed watch failed'),
          );
          await usage.start();
          expect(await session.connections(), isEmpty);
          await api.selectProxy('Choice', 'REJECT');
          expect(
            (await session.groups()).firstWhere((g) => g.name == 'Choice').now,
            'REJECT',
          );
          await api.selectProxy('Choice', 'DIRECT');
          final logs = <String>[];
          runtime.logs.listen(logs.add);
          proxy.findProxy = (_) => 'PROXY 127.0.0.1:$port';
          proxy.connectionTimeout = const Duration(seconds: 1);
          for (var i = 0; i < 60; i++) {
            if (!runtime.isRunning) fail('Concord exited: $logs');
            try {
              final request = await proxy.get('127.0.0.1', target.port, '/');
              final response = await request.close().timeout(
                const Duration(seconds: 3),
              );
              expect(response.statusCode, HttpStatus.ok);
              expect(
                await utf8.decoder
                    .bind(response)
                    .join()
                    .timeout(const Duration(seconds: 4)),
                'concord-loopback-ok',
              );
              expect(
                await opened.future.timeout(const Duration(seconds: 5)),
                startsWith('concord:'),
              );
              await usage.close();
              expect(await db.recorded(), isTrue);
              return;
            } on SocketException {
              await Future<void>.delayed(const Duration(milliseconds: 100));
            }
          }
          fail('Concord did not listen: $logs');
        } finally {
          proxy.close(force: true);
          await runtime.close();
          await target.close(force: true);
        }
      },
    );
  }
}
