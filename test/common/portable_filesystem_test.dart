import 'dart:io';

import 'package:fl_clash/common/portable_data_root.dart';
import 'package:fl_clash/common/portable_filesystem.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory fixture;
  late String executablePath;
  late String installedRoot;
  late String candidate;

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('portable-fs-fixture-');
    executablePath = p.join(fixture.path, 'FlClash.exe');
    installedRoot = p.join(fixture.path, 'installed', 'FlClash');
    candidate = p.join(fixture.path, portableDataDirectoryName);
  });

  tearDown(() => fixture.delete(recursive: true));

  PortableFilesystem filesystem({String? installed}) => PortableFilesystem(
    executablePath: executablePath,
    osDataRoot: installed ?? installedRoot,
  );

  test(
    'inspection creates just the portable root and removes its write probe',
    () async {
      final fs = filesystem();
      final result = await fs.inspect(candidate);
      expect(result.status, PortableRootStatus.ready);
      expect(
        result.canonicalPortableRoot,
        await Directory(candidate).resolveSymbolicLinks(),
      );
      expect(await Directory(installedRoot).exists(), isFalse);
      expect(await Directory(candidate).list().toList(), isEmpty);
    },
  );

  test(
    'inspection refuses a different target without creating either root',
    () async {
      final fs = filesystem();
      final arbitrary = p.join(fixture.path, 'different');
      expect((await fs.inspect(arbitrary)).status, PortableRootStatus.invalid);
      expect(await Directory(arbitrary).exists(), isFalse);
      expect(await Directory(candidate).exists(), isFalse);
    },
  );

  test(
    'inspection rejects a file in place of the portable directory',
    () async {
      final fs = filesystem();
      final file = File(candidate);
      await file.writeAsString('keep me');
      expect((await fs.inspect(candidate)).status, PortableRootStatus.invalid);
      expect(await file.readAsString(), 'keep me');
    },
  );

  test(
    'overlap with missing installed root is rejected before writing',
    () async {
      final fs = filesystem(installed: p.join(candidate, 'installed'));
      expect((await fs.inspect(candidate)).status, PortableRootStatus.conflict);
      expect(await Directory(candidate).exists(), isFalse);
    },
  );

  test('unresolvable installed root is not guessed', () async {
    final file = File(p.join(fixture.path, 'installed'));
    await file.writeAsString('fixture');
    final fs = filesystem();
    expect((await fs.inspect(candidate)).status, PortableRootStatus.invalid);
    expect(await Directory(candidate).exists(), isFalse);
  });

  test('claim retains existing lock bytes and cannot be reentered', () async {
    final fs = filesystem();
    final result = await fs.inspect(candidate);
    expect(result.status, PortableRootStatus.ready);
    final root = result.canonicalPortableRoot;
    final lock = File(p.join(root, portableLockFileName));
    await lock.writeAsString('existing harmless content');
    final lease = await fs.claim(root);
    expect(lease, isNotNull);
    addTearDown(lease!.release);
    expect(await fs.claim(root), isNull);
    await lease.release();
    expect(await lock.readAsString(), 'existing harmless content');
    final next = await fs.claim(root);
    expect(next, isNotNull);
    addTearDown(next!.release);
    await next.release();
    expect(await lock.readAsString(), 'existing harmless content');
  });

  test('claim refuses a directory at the lock path', () async {
    final fs = filesystem();
    final result = await fs.inspect(candidate);
    expect(result.status, PortableRootStatus.ready);
    final root = result.canonicalPortableRoot;
    final lock = Directory(p.join(root, portableLockFileName));
    await lock.create();
    expect(await fs.claim(root), isNull);
    expect(await lock.exists(), isTrue);
    expect(await lock.list().toList(), isEmpty);
  });

  test('claim does nothing before an inspection', () async {
    final fs = filesystem();
    expect(await fs.claim(candidate), isNull);
    expect(await Directory(candidate).exists(), isFalse);
  });

  test('Windows refuses a lock already held by another handle', () async {
    final first = filesystem();
    final second = filesystem();
    final result = await first.inspect(candidate);
    expect(result.status, PortableRootStatus.ready);
    final root = result.canonicalPortableRoot;
    expect((await second.inspect(candidate)).status, PortableRootStatus.ready);
    final lease = await first.claim(root);
    expect(lease, isNotNull);
    addTearDown(lease!.release);
    expect(await second.claim(root), isNull);
    await lease.release();
    final next = await second.claim(root);
    expect(next, isNotNull);
    addTearDown(next!.release);
    await next.release();
  }, skip: !Platform.isWindows);
}
