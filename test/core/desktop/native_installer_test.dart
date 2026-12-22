import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:fl_clash/core/desktop/native_core.dart';
import 'package:fl_clash/core/desktop/native_installer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  test(
    'official Windows release assets are matched by core and architecture',
    () {
      expect(
        nativeWindowsAssetName(
          NativeCoreKind.singBox,
          'v1.14.4',
          Abi.windowsX64,
        ),
        'sing-box-1.14.4-windows-amd64.zip',
      );
      expect(
        nativeWindowsAssetName(
          NativeCoreKind.singBox,
          'v1.14.4',
          Abi.windowsArm64,
        ),
        'sing-box-1.14.4-windows-arm64.zip',
      );
      expect(
        nativeWindowsAssetName(
          NativeCoreKind.hysteria2,
          'v2.13.0',
          Abi.windowsX64,
        ),
        'hysteria-windows-amd64.exe',
      );
      expect(
        nativeWindowsAssetName(NativeCoreKind.xray, 'v26.11.9', Abi.windowsX64),
        'Xray-windows-64.zip',
      );
      expect(
        nativeWindowsAssetName(
          NativeCoreKind.xray,
          'v26.11.9',
          Abi.windowsArm64,
        ),
        'Xray-windows-arm64-v8a.zip',
      );
      expect(
        nativeWindowsAssetName(NativeCoreKind.singBox, 'v1.14.4', Abi.linuxX64),
        isNull,
      );
      expect(
        nativeWindowsAssetName(
          NativeCoreKind.singBox,
          '../wrong',
          Abi.windowsX64,
        ),
        isNull,
      );
    },
  );

  test('missing digest or mismatched asset is never installed', () {
    expect(
      () => NativeCoreRelease.fromMetadata(NativeCoreKind.singBox, {
        'tag_name': 'v1.14.4',
        'assets': [
          {
            'name': 'sing-box-1.14.4-windows-amd64.zip',
            'size': 123,
            'digest': null,
          },
        ],
      }, Abi.windowsX64),
      throwsFormatException,
    );
    expect(
      () => NativeCoreRelease.fromMetadata(NativeCoreKind.xray, {
        'tag_name': '../oops',
        'assets': [],
      }, Abi.windowsX64),
      throwsFormatException,
    );
  });

  late Directory root;
  late List<int> zip;
  late Map<String, dynamic> metadata;
  var downloads = 0;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('native install ');
    final archive = Archive();
    archive.addFile(
      ArchiveFile('sing-box-1.14.4-windows-amd64/sing-box.exe', 4, [
        77,
        90,
        1,
        2,
      ]),
    );
    zip = ZipEncoder().encode(archive);
    metadata = {
      'tag_name': 'v1.14.4',
      'assets': [
        {
          'name': 'sing-box-1.14.4-windows-amd64.zip',
          'size': zip.length,
          'digest': 'sha256:${sha256.convert(zip)}',
        },
      ],
    };
    downloads = 0;
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  NativeCoreInstaller installer() => NativeCoreInstaller(
    supportRoot: root.path,
    abi: Abi.windowsX64,
    fetchRelease: (_) async => metadata,
    fetchArchive: (_, file) async {
      downloads++;
      await file.writeAsBytes(zip);
    },
  );

  test(
    'downloads, verifies and selects sing-box across app restarts',
    () async {
      final first = installer();
      final installed = await first.installLatest(NativeCoreKind.singBox);

      expect(installed.tag, 'v1.14.4');
      expect(installed.alreadyInstalled, isFalse);
      expect(await File(installed.executable).readAsBytes(), [77, 90, 1, 2]);
      expect(downloads, 1);

      final afterRestart = installer();
      expect(
        await afterRestart.installedExecutable(NativeCoreKind.singBox),
        installed.executable,
      );
      final second = await afterRestart.installLatest(NativeCoreKind.singBox);
      expect(second.alreadyInstalled, isTrue);
      expect(second.executable, installed.executable);
      expect(downloads, 1);
    },
  );

  test('installs verified official Hysteria Windows executable', () async {
    zip = [77, 90, 0, 1, 2, 3];
    metadata = {
      'tag_name': 'app/v2.13.0',
      'assets': [
        {
          'name': 'hysteria-windows-amd64.exe',
          'size': zip.length,
          'digest': 'sha256:${sha256.convert(zip)}',
        },
      ],
    };
    final manager = installer();
    final installed = await manager.installLatest(NativeCoreKind.hysteria2);
    expect(installed.tag, 'v2.13.0');
    expect(p.basename(installed.executable), 'hysteria.exe');
    expect(await File(installed.executable).readAsBytes(), zip);
    expect(
      await manager.installedExecutable(NativeCoreKind.hysteria2),
      installed.executable,
    );
    expect(downloads, 1);

    final release = NativeCoreRelease.fromMetadata(
      NativeCoreKind.hysteria2,
      metadata,
      Abi.windowsX64,
    );
    expect(
      release.downloadUrl.toString(),
      'https://github.com/HyNetworks/hysteria/releases/'
      'download/app/v2.13.0/hysteria-windows-amd64.exe',
    );
  });

  test('rejects corrupted downloads without selecting an executable', () async {
    metadata['assets'][0]['digest'] = 'sha256:${'0' * 64}';
    final manager = installer();

    await expectLater(
      manager.installLatest(NativeCoreKind.singBox),
      throwsFormatException,
    );
    expect(await manager.installedExecutable(NativeCoreKind.singBox), isNull);
    final coreDir = Directory(p.join(root.path, 'singBox'));
    expect(coreDir.listSync().whereType<Directory>().toList(), isEmpty);
  });

  test('Concord selects a valid installed version before the bundle', () async {
    const abi = Abi.windowsX64;
    final bundle = File(bundledConcordPath(p.join(root.path, 'bundle'), abi));
    await bundle.create(recursive: true);
    final support = p.join(root.path, 'support');
    final manager = NativeCoreInstaller(
      supportRoot: support,
      bundledRoot: p.join(root.path, 'bundle'),
      abi: abi,
    );
    final marker = File(p.join(support, 'concord', 'current-version.txt'));
    final installed = File(
      p.join(support, 'concord', 'v1.2.3', p.basename(bundle.path)),
    );
    await marker.create(recursive: true);
    await marker.writeAsString('v1.2.3');
    expect(
      await manager.installedExecutable(NativeCoreKind.concord),
      bundle.path,
    );
    await installed.create(recursive: true);
    expect(
      await manager.installedExecutable(NativeCoreKind.concord),
      installed.path,
    );
    await marker.writeAsString('../bad');
    expect(
      await manager.installedExecutable(NativeCoreKind.concord),
      bundle.path,
    );
    await marker.writeAsBytes([255, 254, 253]);
    expect(
      await manager.installedExecutable(NativeCoreKind.concord),
      bundle.path,
    );
    expect(
      await NativeCoreInstaller(
        supportRoot: support,
        abi: abi,
      ).installedExecutable(NativeCoreKind.concord),
      isNull,
    );
  });

  test(
    'native metadata and archive transfers have bounded waits',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final held = Completer<void>();
      Timer? trickle;
      addTearDown(() async {
        trickle?.cancel();
        held.complete();
        await server.close(force: true);
      });
      Uri at(String path) => Uri.http('127.0.0.1:${server.port}', path);
      server.listen((request) async {
        final response = request.response..bufferOutput = false;
        try {
          if (request.uri.path == '/headers') {
            await held.future;
          } else if (request.uri.path == '/idle') {
            response.write('x');
            await response.flush();
            await held.future;
          } else if (request.uri.path == '/trickle') {
            response.write('x');
            await response.flush();
            trickle = Timer.periodic(const Duration(milliseconds: 10), (timer) {
              try {
                response.write('x');
              } on StateError {
                timer.cancel();
              }
            });
            await held.future;
            trickle?.cancel();
          } else {
            response.write('{"ok":true}');
          }
          await response.close();
        } on Exception {
          // Deadline closes the test client's socket.
        }
      });

      const brief = Duration(milliseconds: 80);
      await expectLater(
        fetchNativeReleaseMetadata(at('/headers'), responseTimeout: brief),
        throwsA(isA<TimeoutException>()),
      );
      final destination = File(p.join(root.path, 'download.bin'));
      await expectLater(
        downloadNativeCoreArchive(at('/idle'), destination, idleTimeout: brief),
        throwsA(isA<TimeoutException>()),
      );
      await expectLater(
        downloadNativeCoreArchive(
          at('/trickle'),
          destination,
          idleTimeout: const Duration(seconds: 1),
          totalTimeout: brief,
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(await fetchNativeReleaseMetadata(at('/ok')), {'ok': true});
      await downloadNativeCoreArchive(at('/ok'), destination);
      expect(await destination.readAsString(), '{"ok":true}');
    }, _RealHttpOverrides()),
  );

  test('Xray installation keeps its geo data beside the executable', () async {
    final archive = Archive();
    archive.addFile(ArchiveFile('xray.exe', 2, [77, 90]));
    archive.addFile(ArchiveFile('geoip.dat', 2, [1, 2]));
    archive.addFile(ArchiveFile('geosite.dat', 2, [3, 4]));
    archive.addFile(ArchiveFile('unrelated.txt', 2, [5, 6]));
    zip = ZipEncoder().encode(archive);
    metadata = {
      'tag_name': 'v26.11.9',
      'assets': [
        {
          'name': 'Xray-windows-64.zip',
          'size': zip.length,
          'digest': 'sha256:${sha256.convert(zip)}',
        },
      ],
    };

    final installed = await installer().installLatest(NativeCoreKind.xray);
    final dir = File(installed.executable).parent;
    expect(await File(p.join(dir.path, 'geoip.dat')).readAsBytes(), [1, 2]);
    expect(await File(p.join(dir.path, 'geosite.dat')).readAsBytes(), [3, 4]);
    expect(await File(p.join(dir.path, 'unrelated.txt')).exists(), isFalse);
  });
}
