import 'dart:io';

import 'package:fl_clash/common/portable_data_root.dart';
import 'package:fl_clash/common/portable_startup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  final windows = p.Context(style: p.Style.windows);
  const osRoot = r'C:\Users\local\AppData\Roaming\FlClash';
  const directory = r'D:\FlClash';

  late List<String> calls;
  late PortableMarkerState marker;
  late PortableRootStatus status;
  late bool leased;
  late int releases;

  setUp(() {
    calls = [];
    marker = PortableMarkerState.enabled;
    status = PortableRootStatus.ready;
    leased = false;
    releases = 0;
  });

  Future<StartupDataSelection> start({
    String at = directory,
    bool supported = true,
    bool resuming = false,
  }) => prepareStartupData(
    paths: windows,
    supportedPlatform: supported,
    executablePath: windows.join(at, 'FlClash.exe'),
    osDataRoot: osRoot,
    updateResumeRequested: resuming,
    readMarker: (path) async {
      calls.add('marker:$path');
      return marker;
    },
    inspect: (candidate) async {
      calls.add('inspect:$candidate');
      return (
        canonicalExecutableDirectory: at,
        canonicalOsDataRoot: osRoot,
        canonicalPortableRoot: candidate,
        status: status,
      );
    },
    claim: (root) async {
      calls.add('claim:$root');
      if (leased) return null;
      leased = true;
      return PortableDataLease(() async {
        releases++;
        leased = false;
      });
    },
  );

  Matcher failsWith(PortableRootStatus expected) => throwsA(
    isA<PortableRootException>().having(
      (error) => error.status,
      'status',
      expected,
    ),
  );

  test(
    'absence keeps installed root and does not probe or lock portable',
    () async {
      marker = PortableMarkerState.absent;
      final selection = await start();
      expect(selection, (root: osRoot, portable: false, lease: null));
      expect(calls, ['marker:${windows.join(directory, portableMarkerName)}']);
    },
  );

  test('unsupported platform never inspects marker', () async {
    final selection = await start(supported: false);
    expect(selection, (root: osRoot, portable: false, lease: null));
    expect(calls, isEmpty);
  });

  test(
    'relocated marker selects relocated root and locks before return',
    () async {
      const moved = r'E:\移动 目录';
      final selection = await start(at: moved);
      final root = windows.join(moved, portableDataDirectoryName);
      expect(selection.root, root);
      expect(selection.portable, isTrue);
      expect(leased, isTrue);
      expect(calls, [
        'marker:${windows.join(moved, portableMarkerName)}',
        'inspect:$root',
        'claim:$root',
      ]);
      await selection.lease!.release();
      expect(leased, isFalse);
    },
  );

  test('invalid marker fails before any root probe or claim', () async {
    marker = PortableMarkerState.invalid;
    await expectLater(start(), failsWith(PortableRootStatus.invalid));
    expect(calls, ['marker:${windows.join(directory, portableMarkerName)}']);
  });

  test('an installed update resume conflicts with a portable marker', () async {
    await expectLater(
      start(resuming: true),
      failsWith(PortableRootStatus.conflict),
    );
    expect(calls, ['marker:${windows.join(directory, portableMarkerName)}']);
  });

  test(
    'failed root inspection never attempts lock and never falls back',
    () async {
      status = PortableRootStatus.readOnly;
      await expectLater(start(), failsWith(PortableRootStatus.readOnly));
      expect(calls, [
        'marker:${windows.join(directory, portableMarkerName)}',
        'inspect:${windows.join(directory, portableDataDirectoryName)}',
      ]);
      expect(leased, isFalse);
    },
  );

  test(
    'occupied lease refuses a second selection; release is idempotent',
    () async {
      final first = await start();
      await expectLater(start(), failsWith(PortableRootStatus.conflict));
      expect(leased, isTrue);
      final lease = first.lease!;
      final completion = lease.release();
      expect(lease.release(), same(completion));
      await completion;
      expect(releases, 1);
      expect(leased, isFalse);
      final next = await start();
      await next.lease!.release();
      expect(releases, 2);
    },
  );

  test('marker reader recognizes only explicit bounded content', () async {
    final temp = await Directory.systemTemp.createTemp('portable-marker-');
    addTearDown(() => temp.delete(recursive: true));
    final path = p.join(temp.path, portableMarkerName);
    final file = File(path);
    expect(await readPortableMarker(path), PortableMarkerState.absent);
    await file.writeAsString('$portableMarkerValue\r\n');
    expect(await readPortableMarker(path), PortableMarkerState.enabled);
    await file.writeAsString('$portableMarkerValue ${'x' * 64}');
    expect(await readPortableMarker(path), PortableMarkerState.invalid);
    await file.writeAsString('');
    expect(await readPortableMarker(path), PortableMarkerState.invalid);
    await file.delete();
    await Directory(path).create();
    expect(await readPortableMarker(path), PortableMarkerState.invalid);
  });

  test('an inaccessible marker parent is not treated as absent', () async {
    final temp = await Directory.systemTemp.createTemp('portable-marker-');
    addTearDown(() => temp.delete(recursive: true));
    final notDirectory = File(p.join(temp.path, 'not-directory'));
    await notDirectory.writeAsString('fixture');
    expect(
      await readPortableMarker(p.join(notDirectory.path, portableMarkerName)),
      PortableMarkerState.invalid,
    );
  });
}
