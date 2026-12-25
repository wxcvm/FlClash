import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/lock.dart';
import 'package:fl_clash/common/portable_data_root.dart';
import 'package:fl_clash/common/portable_filesystem.dart';
import 'package:fl_clash/common/portable_startup.dart';
import 'package:fl_clash/common/startup_root_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late String executable;
  late String installed;
  late String portable;
  late PortableFilesystem fs;
  final events = <String>[];
  var marker = PortableMarkerState.enabled;
  var resume = false;
  var failBind = false;
  var wrongPath = false;
  var failAdopt = false;
  var unsupported = false;
  var leased = false;

  Future<StartupRootOutcome> select() => selectStartupRoot(
    paths: p.context,
    supportedPlatform: !unsupported,
    executablePath: executable,
    updateResumeRequested: resume,
    readMarker: (_) async {
      events.add('marker');
      return marker;
    },
    readInstalledRoot: () async {
      events.add('metadata');
      return installed;
    },
    claimRoot: (root) async {
      events.add('claim');
      final selection = await prepareStartupData(
        paths: p.context,
        supportedPlatform: true,
        executablePath: executable,
        osDataRoot: root,
        updateResumeRequested: false,
        readMarker: (_) async => marker,
        inspect: fs.inspect,
        claim: fs.claim,
      );
      leased = selection.lease != null;
      return selection;
    },
    adopt: (selection) {
      events.add('adopt');
      return !failAdopt && singleInstanceLock.adoptPortable(selection);
    },
    bindRoot: (root) {
      events.add('bind');
      if (failBind) throw StateError('binding failed');
      SingleInstanceLock.resolvePath = () async =>
          p.join(wrongPath ? installed : root, portableLockFileName);
    },
    verifyOwnership: () {
      events.add('verify');
      return singleInstanceLock.acquire();
    },
    releaseOwner: () {
      events.add('release');
      return singleInstanceLock.release();
    },
  );

  setUp(() {
    temp = Directory.systemTemp.createTempSync('fic-adoption-');
    final bundle = Directory(p.join(temp.path, 'bundle'))..createSync();
    executable = p.join(bundle.path, 'FlClash.exe');
    installed = p.join(temp.path, 'installed', 'com.follow', 'clash');
    portable = p.join(bundle.path, portableDataDirectoryName);
    fs = PortableFilesystem(executablePath: executable, osDataRoot: installed);
    events.clear();
    marker = PortableMarkerState.enabled;
    resume = false;
    failBind = false;
    wrongPath = false;
    failAdopt = false;
    unsupported = false;
    leased = false;
    SingleInstanceLock.resolvePath = () async =>
        p.join(installed, portableLockFileName);
  });

  tearDown(() async {
    await singleInstanceLock.release();
    await temp.delete(recursive: true);
  });

  test('default absence never queries metadata or binds or claims', () async {
    marker = PortableMarkerState.absent;
    expect((await select()).mode, StartupRootMode.installed);
    expect(events, ['marker']);
    expect(Directory(installed).existsSync(), isFalse);
    expect(Directory(portable).existsSync(), isFalse);
  });

  test('unsupported platform does not inspect marker', () async {
    unsupported = true;
    expect((await select()).mode, StartupRootMode.installed);
    expect(events, isEmpty);
  });

  test('invalid marker and update resume stop before metadata', () async {
    marker = PortableMarkerState.invalid;
    expect((await select()).mode, StartupRootMode.rejected);
    expect(events, ['marker']);
    events.clear();
    marker = PortableMarkerState.enabled;
    resume = true;
    expect(await select(), (
      mode: StartupRootMode.rejected,
      failure: PortableRootStatus.conflict,
    ));
    expect(events, ['marker']);
  });

  test(
    'claim and adopt precede binding and verification; no second lock',
    () async {
      Directory(portable).createSync();
      final lock = File(p.join(portable, portableLockFileName))
        ..writeAsStringSync('preserved');
      expect((await select()).mode, StartupRootMode.portable);
      expect(events, [
        'marker',
        'metadata',
        'claim',
        'adopt',
        'bind',
        'verify',
      ]);
      expect(leased, isTrue);
      expect(await singleInstanceLock.acquire(), isTrue);
      expect(Directory(installed).existsSync(), isFalse);
      await singleInstanceLock.release();
      await singleInstanceLock.release();
      expect(lock.readAsStringSync(), 'preserved');
      expect((await fs.inspect(portable)).status, PortableRootStatus.ready);
      final next = await fs.claim(portable);
      expect(next, isNotNull);
      await next!.release();
    },
  );

  test(
    'binding failure releases adopted lock and never uses installed root',
    () async {
      failBind = true;
      expect((await select()).mode, StartupRootMode.rejected);
      expect(events, [
        'marker',
        'metadata',
        'claim',
        'adopt',
        'bind',
        'release',
      ]);
      expect(Directory(installed).existsSync(), isFalse);
      expect((await fs.inspect(portable)).status, PortableRootStatus.ready);
    },
  );

  test(
    'wrong bound root rejects startup without creating installed lock',
    () async {
      wrongPath = true;
      expect((await select()).mode, StartupRootMode.rejected);
      expect(events.last, 'release');
      expect(Directory(installed).existsSync(), isFalse);
      expect((await fs.inspect(portable)).status, PortableRootStatus.ready);
    },
  );

  test('unaccepted lease is released directly with no binding', () async {
    failAdopt = true;
    expect((await select()).mode, StartupRootMode.rejected);
    expect(events, ['marker', 'metadata', 'claim', 'adopt']);
    expect((await fs.inspect(portable)).status, PortableRootStatus.ready);
  });

  test(
    'release racing path resolution does not fall back to normal lock',
    () async {
      var releases = 0;
      final lease = PortableDataLease(() async {
        releases++;
      });
      final pending = Completer<String>();
      SingleInstanceLock.resolvePath = () => pending.future;
      expect(
        singleInstanceLock.adoptPortable((
          root: portable,
          portable: true,
          lease: lease,
        )),
        isTrue,
      );
      final acquiring = singleInstanceLock.acquire();
      await singleInstanceLock.release();
      pending.complete(p.join(installed, portableLockFileName));
      expect(await acquiring, isFalse);
      expect(Directory(installed).existsSync(), isFalse);
      expect(releases, 1);
    },
  );

  test(
    'cannot adopt an already released lease or a nonportable selection',
    () async {
      var releases = 0;
      final lease = PortableDataLease(() async {
        releases++;
      });
      await lease.release();
      expect(
        singleInstanceLock.adoptPortable((
          root: portable,
          portable: true,
          lease: lease,
        )),
        isFalse,
      );
      expect(
        singleInstanceLock.adoptPortable((
          root: installed,
          portable: false,
          lease: null,
        )),
        isFalse,
      );
      await lease.release();
      expect(releases, 1);
    },
  );
}
