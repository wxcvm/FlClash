import 'dart:io';

import 'package:fl_clash/common/portable_data_root.dart';
import 'package:fl_clash/common/portable_filesystem.dart';
import 'package:fl_clash/common/portable_path_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _GuardProvider extends PathProviderPlatform {
  int calls = 0;

  Future<String?> _unexpected() async {
    calls++;
    throw StateError('Installed paths must not be queried');
  }

  @override
  Future<String?> getApplicationSupportPath() => _unexpected();

  @override
  Future<String?> getApplicationCachePath() => _unexpected();

  @override
  Future<String?> getTemporaryPath() => _unexpected();

  @override
  Future<String?> getApplicationDocumentsPath() => _unexpected();

  @override
  Future<String?> getDownloadsPath() => _unexpected();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'standard dependency API resolves only owned portable directories',
    () async {
      final original = PathProviderPlatform.instance;
      final installed = _GuardProvider();
      PathProviderPlatform.instance = installed;
      addTearDown(() => PathProviderPlatform.instance = original);
      final temp = Directory.systemTemp.createTempSync('fic-provider-');
      addTearDown(() async => temp.delete(recursive: true));
      final bundle = Directory(p.join(temp.path, 'bundle'))..createSync();
      final root = p.join(bundle.path, portableDataDirectoryName);
      final support = p.join(temp.path, 'installed-support');
      final cache = p.join(temp.path, 'installed-cache');
      final fs = PortableFilesystem(
        executablePath: p.join(bundle.path, 'FlClash.exe'),
        osDataRoot: support,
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
      expect(
        () => PortablePathProvider((
          root: root,
          cache: cache,
          temp: dirs.temp,
          downloads: dirs.downloads,
        )),
        throwsFormatException,
      );

      final provider = PortablePathProvider(dirs);
      PathProviderPlatform.instance = provider;
      expect((await getApplicationSupportDirectory()).path, dirs.root);
      expect((await getApplicationCacheDirectory()).path, dirs.cache);
      expect((await getTemporaryDirectory()).path, dirs.temp);
      expect((await getApplicationDocumentsDirectory()).path, dirs.root);
      expect((await getDownloadsDirectory())!.path, dirs.downloads);
      expect(() => provider.getExternalStoragePath(), throwsUnimplementedError);
      final cacheFile = await IOFileSystem(
        'fixture-cache',
      ).createFile('fixture');
      await cacheFile.writeAsString('synthetic');
      expect(cacheFile.path, p.join(dirs.temp, 'fixture-cache', 'fixture'));
      final repository = JsonCacheInfoRepository(databaseName: 'fixture-cache');
      await repository.open();
      expect(repository.path, p.join(dirs.root, 'fixture-cache.json'));
      await repository.close();
      expect(installed.calls, 0);
      expect(Directory(support).existsSync(), isFalse);
      expect(Directory(cache).existsSync(), isFalse);
    },
  );
}
