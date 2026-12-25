import 'dart:io';

import 'package:archive/archive.dart';
import 'package:fl_clash/common/portable_data_root.dart';
import 'package:fl_clash/common/portable_startup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:path/path.dart' as p;

import '../../tool/src/package/steps.dart';
import '../../tool/src/package/context.dart';
import '../../tool/src/package/windows.dart';

void main() {
  late Directory root;
  late Directory bundle;
  late String output;

  setUp(() {
    root = Directory.systemTemp.createTempSync('fic-portable-package-');
    bundle = Directory(p.join(root.path, 'bundle'))..createSync();
    File(p.join(bundle.path, 'FlClash.exe')).writeAsStringSync('fixture-only');
    Directory(p.join(bundle.path, 'data')).createSync();
    File(p.join(bundle.path, 'data', 'asset')).writeAsStringSync('asset');
    output = p.join(root.path, 'portable.zip');
  });

  tearDown(() => root.deleteSync(recursive: true));

  test(
    'portable ZIP alone contains explicit marker and no portable user data',
    () async {
      await writeWindowsPortableZip(bundle, output);
      final archive = ZipDecoder().decodeBytes(File(output).readAsBytesSync());
      expect(
        archive.files.where((file) => file.name == portableMarkerName),
        hasLength(1),
      );
      expect(
        String.fromCharCodes(archive.findFile(portableMarkerName)!.content),
        portableMarkerValue,
      );
      expect(archive.findFile('FlClash.exe'), isNotNull);
      expect(archive.findFile('data/asset'), isNotNull);
      expect(
        archive.files.any(
          (file) => file.name.startsWith(portableDataDirectoryName),
        ),
        isFalse,
      );
      expect(
        File(p.join(bundle.path, portableMarkerName)).existsSync(),
        isFalse,
      );
      requireUnmarkedWindowsBundle(bundle);
    },
  );

  test('marked build bundle is rejected by both packaging paths', () async {
    File(
      p.join(bundle.path, portableMarkerName),
    ).writeAsStringSync(portableMarkerValue);
    expect(
      () => requireUnmarkedWindowsBundle(bundle),
      throwsA(isA<PackageError>()),
    );
    await expectLater(
      writeWindowsPortableZip(bundle, output),
      throwsA(isA<PackageError>()),
    );
    expect(File(output).existsSync(), isFalse);
  });

  test(
    'normal installer staging remains unmarked and does not run installer',
    () async {
      final configDir = Directory(
        p.join(root.path, 'windows', 'packaging', 'exe'),
      )..createSync(recursive: true);
      for (final name in ['make_config.yaml', 'inno_setup.iss']) {
        File(
          p.join('windows', 'packaging', 'exe', name),
        ).copySync(p.join(configDir.path, name));
      }
      final context = PackageContext(
        root: root.path,
        os: ReleaseOs.windows,
        arch: ReleaseArch.amd64,
        line: ReleaseLine.rs,
        version: '0.9.4',
        channel: 'stable',
        commit: 'fixture',
        pubspecVersion: '0.9.4+1',
        description: 'fixture',
        outputDirectory: p.join(root.path, 'dist'),
      );
      final build = Directory(windowsBundlePath(context))
        ..createSync(recursive: true);
      File(p.join(build.path, 'FlClash.exe')).writeAsStringSync('fixture');
      final plan = planExe(context);
      await plan.steps.first.run(verbose: false);
      final artifact = plan.artifacts.single.name;
      final stage = context.outputPath(
        '${p.basenameWithoutExtension(artifact)}_exe',
      );
      expect(File(p.join(stage, 'FlClash.exe')).existsSync(), isTrue);
      expect(File(p.join(stage, portableMarkerName)).existsSync(), isFalse);
      expect(
        File(p.join(build.path, portableMarkerName)).existsSync(),
        isFalse,
      );
      expect(
        Directory(p.join(stage, portableDataDirectoryName)).existsSync(),
        isFalse,
      );
    },
  );

  test('stale uninstall artifacts are never archived or staged', () async {
    final stale = File(p.join(bundle.path, 'UNINS000.DAT'))
      ..writeAsStringSync('keep');
    expect(
      () => requireUnmarkedWindowsBundle(bundle),
      throwsA(isA<PackageError>()),
    );
    await expectLater(
      writeWindowsPortableZip(bundle, output),
      throwsA(isA<PackageError>()),
    );
    expect(File(output).existsSync(), isFalse);
    expect(stale.readAsStringSync(), 'keep');
  });

  test('portable state in build bundle is never archived', () async {
    Directory(p.join(bundle.path, portableDataDirectoryName)).createSync();
    expect(
      () => requireUnmarkedWindowsBundle(bundle),
      throwsA(isA<PackageError>()),
    );
    await expectLater(
      writeWindowsPortableZip(bundle, output),
      throwsA(isA<PackageError>()),
    );
    expect(File(output).existsSync(), isFalse);
  });
}
