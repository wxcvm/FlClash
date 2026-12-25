import 'dart:io';

import 'package:fl_clash/common/app_update.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/portable_data_root.dart';
import 'package:fl_clash/common/portable_filesystem.dart';
import 'package:fl_clash/common/windows_update.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'portable installer paths fail before application data or installer access',
    () async {
      final temp = Directory.systemTemp.createTempSync('fic-update-policy-');
      addTearDown(() => temp.delete(recursive: true));
      final bundle = Directory(p.join(temp.path, 'bundle'))..createSync();
      final root = p.join(bundle.path, portableDataDirectoryName);
      final executable = p.join(bundle.path, 'FlClash.exe');
      File(
        p.join(bundle.path, 'unins000.exe'),
      ).writeAsStringSync('stale fixture');
      expect(isInstalledWindowsBuildAt(executable), isTrue);
      final fs = PortableFilesystem(
        executablePath: p.join(bundle.path, 'FlClash.exe'),
        osDataRoot: p.join(temp.path, 'installed'),
        osCacheRoot: p.join(temp.path, 'installed-cache'),
      );
      expect((await fs.inspect(root)).status, PortableRootStatus.ready);
      final lease = await fs.claim(root);
      expect(lease, isNotNull);
      addTearDown(() => lease!.release());
      AppPath.configurePortableDirectories(
        await fs.prepareDirectories((root: root, portable: true, lease: lease)),
      );
      final previous = resolveSelfUpdateAsset;
      addTearDown(() => resolveSelfUpdateAsset = previous);
      var assetReads = 0;
      resolveSelfUpdateAsset = () {
        assetReads++;
        throw StateError('Installer asset resolver must not run');
      };
      expect(selfUpdateAsset, isNull);
      expect(isInstalledWindowsBuild, isFalse);
      expect(isInstalledWindowsBuildAt(executable), isFalse);
      expect(assetReads, 0);
      expect(windowsUpdateRoot, throwsStateError);
      var saves = 0;
      await expectLater(
        WindowsUpdateTransaction.prepare(
          installer: p.join(temp.path, 'nonexistent-installer.exe'),
          installerSha256: 'not-used',
          installDir: bundle.path,
          dataDir: root,
          running: false,
          tun: false,
          systemProxy: false,
          nativeCore: null,
          saveConfig: () async {
            saves++;
            return true;
          },
        ),
        throwsStateError,
      );
      expect(saves, 0);
      if (Platform.isWindows) {
        await expectLater(
          WindowsUpdateResume.load(['--resume-update=invalid']),
          throwsFormatException,
        );
      }
    },
  );
}
