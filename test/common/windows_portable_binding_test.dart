import 'dart:io';

import 'package:fl_clash/common/lock.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/portable_data_root.dart';
import 'package:fl_clash/common/portable_startup.dart';
import 'package:fl_clash/common/startup_root_gate.dart';
import 'package:fl_clash/common/windows_installed_roots.dart';
import 'package:fl_clash/common/windows_portable_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real entry gate rejects invalid mode, then binds only after ownership',
    () async {
      final previous = PathProviderPlatform.instance;
      addTearDown(() => PathProviderPlatform.instance = previous);
      final temp = Directory.systemTemp.createTempSync('fic-entry-');
      addTearDown(() async => temp.delete(recursive: true));
      addTearDown(singleInstanceLock.release);
      final bundle = Directory(p.join(temp.path, 'bundle'))..createSync();
      final executable = p.join(bundle.path, 'FlClash.exe');
      final marker = File(p.join(bundle.path, portableMarkerName));
      final support = p.join(temp.path, 'installed-support');
      final cache = p.join(temp.path, 'installed-cache');
      final root = p.join(bundle.path, portableDataDirectoryName);
      var metadataReads = 0;

      Future<InstalledWindowsRoots> metadata() async {
        metadataReads++;
        return (support: support, cache: cache);
      }

      Future<StartupRootOutcome> prepare([List<String> args = const []]) =>
          prepareWindowsPortableStorage(
            args,
            windows: true,
            executable: executable,
            readInstalledRoots: metadata,
          );

      final uninstall = File(p.join(bundle.path, 'unins000.exe'))
        ..writeAsStringSync('stale');
      expect((await prepare()).mode, StartupRootMode.installed);
      expect(AppPath.isPortable, isFalse);
      marker.writeAsStringSync('invalid');
      expect((await prepare()).mode, StartupRootMode.rejected);
      marker.writeAsStringSync(portableMarkerValue);
      expect(
        (await prepare(['--resume-update=test'])).mode,
        StartupRootMode.rejected,
      );
      expect(metadataReads, 0);
      expect(Directory(root).existsSync(), isFalse);
      expect(await prepare(), (
        mode: StartupRootMode.rejected,
        failure: PortableRootStatus.conflict,
      ));
      expect(uninstall.readAsStringSync(), 'stale');
      await uninstall.delete();
      for (final name in ['UNINS001.DAT', 'unins000.msg']) {
        final artifact = File(p.join(bundle.path, name))
          ..writeAsStringSync('retained');
        expect((await prepare()).mode, StartupRootMode.rejected);
        expect(artifact.readAsStringSync(), 'retained');
        await artifact.delete();
      }
      expect(metadataReads, 0);
      expect(Directory(root).existsSync(), isFalse);

      Directory(root).createSync();
      final blocker = File(p.join(root, 'cache'))..writeAsStringSync('keep');
      expect((await prepare()).mode, StartupRootMode.rejected);
      expect(AppPath.isPortable, isFalse);
      expect(blocker.readAsStringSync(), 'keep');
      await blocker.delete();

      expect((await prepare()).mode, StartupRootMode.portable);
      expect(AppPath.isPortable, isTrue);
      expect(metadataReads, 2);
      expect(await singleInstanceLock.acquire(), isTrue);
      expect(
        await appPath.sharedPreferencesPath,
        p.join(root, 'shared_preferences.json'),
      );
      expect(await appPath.databasePath, p.join(root, 'database.sqlite'));
      expect((await getApplicationSupportDirectory()).path, root);
      expect((await getTemporaryDirectory()).path, p.join(root, 'tmp'));
      expect(Directory(support).existsSync(), isFalse);
      expect(Directory(cache).existsSync(), isFalse);
    },
  );
}
