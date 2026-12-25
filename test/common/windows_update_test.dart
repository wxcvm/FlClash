import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/windows_update.dart';
import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('refuses staging when configuration persistence fails', () async {
    var calls = 0;
    await expectLater(
      WindowsUpdateTransaction.prepare(
        installer: 'unused-installer.exe',
        installerSha256: '',
        installDir: 'unused-install-dir',
        dataDir: 'unused-data-dir',
        running: false,
        tun: false,
        systemProxy: false,
        nativeCore: null,
        saveConfig: () async {
          calls++;
          return false;
        },
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'Failed to save configuration before update',
        ),
      ),
    );
    expect(calls, 1);
  });

  test(
    'update resume restores native profile and state without including them in receipts',
    () async {
      final directory = await Directory.systemTemp.createTemp('native-resume-');
      addTearDown(() => directory.delete(recursive: true));
      const spec = NativeCoreSpec(
        kind: NativeCoreKind.concord,
        executable: 'concord.exe',
        configPath: 'profiles/session.yaml',
        profileId: 42,
        selection: {'代理': '东京 VPN', 'Fallback': 'node-a'},
        tailnetHome: 'profiles/42/tailnet',
        concordHome: 'profiles/42/concord-mitm',
      );
      final transaction = '${directory.path}/transaction.json';
      await writeUpdateJson(transaction, {
        'version': 1,
        'id': 'fixture-update',
        'running': true,
        'nativeCore': updateNativeCoreConfig(spec),
      });

      for (final phase in ['candidate', 'rollback']) {
        final manifest =
            jsonDecode(await File(transaction).readAsString())
                as Map<String, dynamic>;
        final resume = WindowsUpdateResume(directory.path, phase, manifest);
        final restored = resume.nativeCore!;
        expect(restored.kind, spec.kind);
        expect(restored.executable, spec.executable);
        expect(restored.configPath, spec.absoluteConfigPath);
        expect(restored.profileId, spec.profileId);
        expect(restored.selection, spec.selection);
        expect(restored.tailnetHome, spec.tailnetHome);
        expect(restored.logsProcessOutput, isFalse);
        expect(restored.concordHome, spec.concordHome);

        await resume.report('connected');
        final receipt = jsonDecode(
          await File('${directory.path}/receipt-$phase.json').readAsString(),
        );
        expect(receipt, {
          'id': 'fixture-update',
          'phase': phase,
          'state': 'connected',
          'pid': pid,
        });
      }
    },
  );

  test(
    'legacy native update manifests continue with the original defaults',
    () {
      const manifest = <String, dynamic>{
        'nativeCore': {
          'kind': 'xray',
          'executable': 'xray.exe',
          'configPath': 'config.json',
        },
      };
      final restored = const WindowsUpdateResume(
        '',
        'rollback',
        manifest,
      ).nativeCore!;
      expect(restored.kind, NativeCoreKind.xray);
      expect(restored.profileId, isNull);
      expect(restored.selection, isEmpty);
      expect(restored.tailnetHome, isNull);
      expect(restored.concordHome, isNull);
      expect(const WindowsUpdateResume('', 'candidate', {}).nativeCore, isNull);
    },
  );

  test('legacy Concord disables raw child logs without inventing a home', () {
    const legacy = <String, dynamic>{
      'nativeCore': {
        'kind': 'concord',
        'executable': 'concord.exe',
        'configPath': 'config.yaml',
      },
    };
    final spec = const WindowsUpdateResume('', 'candidate', legacy).nativeCore!;
    expect(spec.tailnetHome, isNull);
    expect(spec.concordHome, isNull);
    expect(spec.selection, isEmpty);
    expect(spec.logsProcessOutput, isFalse);
    final next = WindowsUpdateResume('', 'rollback', {
      'nativeCore': updateNativeCoreConfig(spec),
    });
    expect(next.nativeCore!.logsProcessOutput, isFalse);
    final normal = WindowsUpdateResume('', 'candidate', {
      'nativeCore': updateNativeCoreConfig(
        const NativeCoreSpec(
          kind: NativeCoreKind.concord,
          executable: 'concord.exe',
          configPath: 'config.yaml',
        ),
      ),
    });
    expect(normal.nativeCore!.logsProcessOutput, isTrue);
  });

  test('malformed native update fields fail without printing their values', () {
    const base = {
      'kind': 'concord',
      'executable': 'concord.exe',
      'configPath': 'config.yaml',
    };
    final invalid = [
      {'kind': 'https://example.invalid/tailnet-secret'},
      {
        'selection': {'node': 8},
      },
      {
        'selection': {8: 'node'},
      },
      {'selection': 'secret'},
      {'profileId': 'secret'},
      {'tailnetHome': true},
      {'concordHome': 42},
      {'suppressProcessOutput': 'secret'},
      {'executable': ''},
      {'configPath': null},
    ];
    for (final fields in invalid) {
      expect(
        () => WindowsUpdateResume('', 'candidate', {
          'nativeCore': {...base, ...fields},
        }).nativeCore,
        throwsA(
          isA<FormatException>().having(
            (error) => error.toString(),
            'constant message',
            'FormatException: Invalid native core update manifest',
          ),
        ),
      );
    }
  });

  test(
    'an update needs fresh 2xx evidence, not only a restricted site response',
    () {
      final health = <String, dynamic>{
        'state': 'partial-connectivity',
        'checked-at': 100,
        'checks': [
          {'state': 'http-response', 'http-status': 403},
          {'state': 'dns-failure'},
        ],
      };
      expect(hasFreshUpdateConnectivity(health, 100), isFalse);
      (health['checks'] as List).first = {
        'state': 'reachable',
        'http-status': 204,
      };
      expect(hasFreshUpdateConnectivity(health, 101), isFalse);
      expect(hasFreshUpdateConnectivity(health, 100), isTrue);
    },
  );

  test('transaction IDs cannot select another path', () {
    expect(
      validUpdateTransactionId('0123456789abcdef0123456789abcdef'),
      isTrue,
    );
    for (final id in [
      '',
      '../escape',
      'C:\\escape',
      '0123456789ABCDEF0123456789ABCDEF',
    ]) {
      expect(validUpdateTransactionId(id), isFalse);
    }
  });

  test('a listener alone is not update connectivity proof', () async {
    expect(
      await verifyUpdateEndpoints(
        probe: (_) async => throw const SocketException('refused'),
      ),
      isFalse,
    );
    expect(await verifyUpdateEndpoints(probe: (_) async => 403), isFalse);
    expect(await verifyUpdateEndpoints(probe: (_) async => 204), isTrue);
  });

  test('one restricted site does not roll back a working update', () async {
    final hosts = <String>{};
    expect(
      await verifyUpdateEndpoints(
        probe: (uri) async {
          hosts.add(uri.host);
          if (uri.host == 'www.gstatic.com')
            throw const SocketException('site restricted');
          return 200;
        },
      ),
      isTrue,
    );
    expect(hosts.length, 2);
  });

  test(
    'watchdog must acknowledge before application exit is allowed',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'update-transaction-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final transaction = WindowsUpdateTransaction(
        '0123456789abcdef0123456789abcdef',
        directory.path,
      );
      expect(await transaction.waitUntilArmed(timeout: Duration.zero), isFalse);
      await writeUpdateJson('${directory.path}/status.json', {
        'state': 'failed',
      });
      expect(await transaction.waitUntilArmed(), isFalse);
      await writeUpdateJson('${directory.path}/status.json', {
        'state': 'ready',
      });
      expect(await transaction.waitUntilArmed(), isTrue);
      expect(
        jsonDecode(await File('${directory.path}/status.json').readAsString()),
        {'state': 'ready'},
      );
    },
  );
}
