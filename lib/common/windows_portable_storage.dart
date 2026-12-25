import 'dart:io';

import 'package:fl_clash/common/lock.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/portable_data_root.dart';
import 'package:fl_clash/common/portable_filesystem.dart';
import 'package:fl_clash/common/portable_path_provider.dart';
import 'package:fl_clash/common/portable_startup.dart';
import 'package:fl_clash/common/startup_root_gate.dart';
import 'package:fl_clash/common/windows_installed_roots.dart';
import 'package:fl_clash/common/windows_metadata_reader.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

Future<StartupRootOutcome> prepareWindowsPortableStorage(
  List<String> args, {
  bool? windows,
  String? executable,
  Future<InstalledWindowsRoots> Function()? readInstalledRoots,
}) async {
  final path = executable ?? Platform.resolvedExecutable;
  InstalledWindowsRoots? installed;
  PortableDirectories? directories;
  return selectStartupRoot(
    paths: p.context,
    supportedPlatform: windows ?? Platform.isWindows,
    executablePath: path,
    updateResumeRequested: args.any(
      (arg) =>
          arg == '--resume-update' ||
          arg.startsWith('--resume-update=') ||
          arg == '--update-phase' ||
          arg.startsWith('--update-phase='),
    ),
    readMarker: readPortableMarker,
    readInstalledRoot: () async {
      await for (final entry in Directory(
        p.dirname(path),
      ).list(followLinks: false)) {
        if (isWindowsUninstallArtifact(p.basename(entry.path))) {
          throw const PortableRootException(PortableRootStatus.conflict);
        }
      }
      final roots =
          await (readInstalledRoots ??
              () => WindowsMetadataReader.native().readRoots())();
      installed = roots;
      return roots.support;
    },
    claimRoot: (root) async {
      final filesystem = PortableFilesystem(
        executablePath: path,
        osDataRoot: root,
        osCacheRoot: installed!.cache,
      );
      final selection = await prepareStartupData(
        paths: p.context,
        supportedPlatform: true,
        executablePath: path,
        osDataRoot: root,
        updateResumeRequested: false,
        readMarker: (_) async => PortableMarkerState.enabled,
        inspect: filesystem.inspect,
        claim: filesystem.claim,
      );
      try {
        directories = await filesystem.prepareDirectories(selection);
        return selection;
      } catch (_) {
        await selection.lease?.release();
        rethrow;
      }
    },
    adopt: singleInstanceLock.adoptPortable,
    bindRoot: (root) {
      final dirs = directories!;
      if (!p.equals(root, dirs.root)) {
        throw const FormatException('Portable directory mismatch');
      }
      final provider = PortablePathProvider(dirs);
      AppPath.configurePortableDirectories(dirs);
      PathProviderPlatform.instance = provider;
    },
    verifyOwnership: singleInstanceLock.acquire,
    releaseOwner: singleInstanceLock.release,
  );
}
