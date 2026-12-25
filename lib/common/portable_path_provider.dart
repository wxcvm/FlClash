import 'package:fl_clash/common/portable_filesystem.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

final class PortablePathProvider extends PathProviderPlatform {
  final PortableDirectories directories;

  PortablePathProvider(this.directories) {
    final dirs = directories;
    if (!p.isAbsolute(dirs.root) ||
        !p.equals(dirs.cache, p.join(dirs.root, 'cache')) ||
        !p.equals(dirs.temp, p.join(dirs.root, 'tmp')) ||
        !p.equals(dirs.downloads, p.join(dirs.root, 'downloads'))) {
      throw const FormatException('Invalid portable provider directories');
    }
  }

  @override
  Future<String?> getApplicationSupportPath() async => directories.root;

  @override
  Future<String?> getApplicationCachePath() async => directories.cache;

  @override
  Future<String?> getTemporaryPath() async => directories.temp;

  @override
  Future<String?> getApplicationDocumentsPath() async => directories.root;

  @override
  Future<String?> getDownloadsPath() async => directories.downloads;
}
