import 'dart:io';

import 'package:fl_clash/common/portable_data_root.dart';
import 'package:fl_clash/common/portable_filesystem.dart';
import 'package:fl_clash/common/portable_startup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late String executable;
  late String installedSupport;
  late String installedCache;
  late String root;
  PortableDataLease? lease;

  PortableFilesystem fs({String? cache}) => PortableFilesystem(
    executablePath: executable,
    osDataRoot: installedSupport,
    osCacheRoot: cache ?? installedCache,
  );

  Future<StartupDataSelection> claim(PortableFilesystem filesystem) async {
    expect((await filesystem.inspect(root)).status, PortableRootStatus.ready);
    lease = await filesystem.claim(root);
    expect(lease, isNotNull);
    return (root: root, portable: true, lease: lease);
  }

  setUp(() {
    temp = Directory.systemTemp.createTempSync('fic-dirs-');
    final bundle = Directory(p.join(temp.path, 'bundle'))..createSync();
    executable = p.join(bundle.path, 'FlClash.exe');
    root = p.join(bundle.path, portableDataDirectoryName);
    installedSupport = p.join(temp.path, 'roaming', 'com.follow', 'clash');
    installedCache = p.join(temp.path, 'local', 'com.follow', 'clash');
    lease = null;
  });

  tearDown(() async {
    await lease?.release();
    await temp.delete(recursive: true);
  });

  test('installed cache overlap is rejected before creation', () async {
    final filesystem = fs(cache: p.join(root, 'installed-cache'));
    expect(
      (await filesystem.inspect(root)).status,
      PortableRootStatus.conflict,
    );
    expect(Directory(root).existsSync(), isFalse);
    expect(Directory(installedSupport).existsSync(), isFalse);
  });

  test('relative cache root is rejected before creation', () async {
    expect(
      (await fs(cache: 'local-cache').inspect(root)).status,
      PortableRootStatus.invalid,
    );
    expect(Directory(root).existsSync(), isFalse);
  });

  test(
    'owned root gets cache tmp and downloads with no OS directory writes',
    () async {
      final filesystem = fs();
      final selection = await claim(filesystem);
      final dirs = await filesystem.prepareDirectories(selection);
      expect(dirs, (
        root: root,
        cache: p.join(root, 'cache'),
        temp: p.join(root, 'tmp'),
        downloads: p.join(root, 'downloads'),
      ));
      for (final path in [dirs.cache, dirs.temp, dirs.downloads]) {
        expect(Directory(path).listSync(), isEmpty);
      }
      expect(Directory(installedSupport).existsSync(), isFalse);
      expect(Directory(installedCache).existsSync(), isFalse);
    },
  );

  test('missing ownership prevents subdirectory creation', () async {
    final filesystem = fs();
    expect((await filesystem.inspect(root)).status, PortableRootStatus.ready);
    await expectLater(
      filesystem.prepareDirectories((root: root, portable: true, lease: null)),
      throwsA(isA<PortableRootException>()),
    );
    expect(Directory(root).listSync(), isEmpty);
  });

  test('different lease cannot authorize directory setup', () async {
    final filesystem = fs();
    await claim(filesystem);
    final other = PortableDataLease(() async {});
    await expectLater(
      filesystem.prepareDirectories((root: root, portable: true, lease: other)),
      throwsA(isA<PortableRootException>()),
    );
    await other.release();
    expect(Directory(p.join(root, 'cache')).existsSync(), isFalse);
  });

  test('released lease cannot authorize directory setup', () async {
    final filesystem = fs();
    final selection = await claim(filesystem);
    await lease!.release();
    await expectLater(
      filesystem.prepareDirectories(selection),
      throwsA(isA<PortableRootException>()),
    );
    expect(Directory(p.join(root, 'cache')).existsSync(), isFalse);
  });

  test('regular file occupying cache cannot be replaced', () async {
    final filesystem = fs();
    final selection = await claim(filesystem);
    final blocker = File(p.join(root, 'cache'))..writeAsStringSync('keep');
    await expectLater(
      filesystem.prepareDirectories(selection),
      throwsA(isA<PortableRootException>()),
    );
    expect(blocker.readAsStringSync(), 'keep');
    expect(Directory(p.join(root, 'tmp')).existsSync(), isFalse);
  });

  test(
    'nested link into installed data fails without writing target',
    () async {
      final filesystem = fs();
      final selection = await claim(filesystem);
      final target = Directory(p.join(temp.path, 'target'))..createSync();
      final sentinel = File(p.join(target.path, 'keep'))
        ..writeAsStringSync('keep');
      try {
        Link(p.join(root, 'profiles')).createSync(target.path);
      } on FileSystemException {
        markTestSkipped(
          'Link creation unavailable under normal test permissions',
        );
        return;
      }
      await expectLater(
        filesystem.prepareDirectories(selection),
        throwsA(isA<PortableRootException>()),
      );
      expect(sentinel.readAsStringSync(), 'keep');
      expect(Directory(p.join(root, 'cache')).existsSync(), isFalse);
    },
  );
}
