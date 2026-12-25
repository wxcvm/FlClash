import 'dart:io';

import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/portable_data_root.dart';
import 'package:fl_clash/common/portable_filesystem.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'validated portable directories bind once before any OS path provider',
    () async {
      final temp = Directory.systemTemp.createTempSync('fic-apppath-');
      addTearDown(() async => temp.delete(recursive: true));
      final bundle = Directory(p.join(temp.path, 'bundle'))..createSync();
      final installed = p.join(temp.path, 'installed');
      final cache = p.join(temp.path, 'installed-cache');
      final root = p.join(bundle.path, portableDataDirectoryName);
      final fs = PortableFilesystem(
        executablePath: p.join(bundle.path, 'FlClash.exe'),
        osDataRoot: installed,
        osCacheRoot: cache,
      );
      expect((await fs.inspect(root)).status, PortableRootStatus.ready);
      final lease = await fs.claim(root);
      expect(lease, isNotNull);
      addTearDown(() async => lease!.release());
      final dirs = await fs.prepareDirectories((
        root: root,
        portable: true,
        lease: lease,
      ));

      var defaultCalls = 0;
      Future<Directory> forbidden() async {
        defaultCalls++;
        throw StateError('Installed path provider must never be called');
      }

      AppPath.supportDirectory = forbidden;
      AppPath.cacheDirectory = forbidden;
      AppPath.temporaryDirectory = forbidden;
      AppPath.downloadDirectory = forbidden;
      expect(AppPath.isPortable, isFalse);
      expect(
        () => AppPath.configurePortableDirectories((
          root: root,
          cache: cache,
          temp: dirs.temp,
          downloads: dirs.downloads,
        )),
        throwsFormatException,
      );
      expect(AppPath.isPortable, isFalse);

      AppPath.configurePortableDirectories(dirs);
      expect(AppPath.isPortable, isTrue);
      expect(await appPath.homeDirPath, root);
      expect(
        await appPath.sharedPreferencesPath,
        p.join(root, 'shared_preferences.json'),
      );
      expect(await appPath.databasePath, p.join(root, 'database.sqlite'));
      expect(await appPath.usageDatabasePath, p.join(root, 'usage.sqlite'));
      expect(await appPath.tempPath, dirs.temp);
      expect(await appPath.downloadDirPath, dirs.downloads);
      expect((await appPath.cacheDir.future).path, dirs.cache);
      expect(await appPath.lockFilePath, p.join(root, 'FlClash.lock'));
      expect(await appPath.updateDirPath, p.join(dirs.cache, 'update'));
      expect(
        () => AppPath.configurePortableDirectories(dirs),
        throwsStateError,
      );
      expect(defaultCalls, 0);
      expect(Directory(installed).existsSync(), isFalse);
      expect(Directory(cache).existsSync(), isFalse);
    },
  );
}
