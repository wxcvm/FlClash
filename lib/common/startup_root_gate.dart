import 'package:fl_clash/common/portable_data_root.dart';
import 'package:fl_clash/common/portable_startup.dart';
import 'package:path/path.dart' as p;

enum StartupRootMode { installed, portable, rejected }

typedef StartupRootOutcome = ({
  StartupRootMode mode,
  PortableRootStatus? failure,
});

Future<StartupRootOutcome> selectStartupRoot({
  required p.Context paths,
  required bool supportedPlatform,
  required String executablePath,
  required bool updateResumeRequested,
  required Future<PortableMarkerState> Function(String marker) readMarker,
  required Future<String> Function() readInstalledRoot,
  required Future<StartupDataSelection> Function(String installedRoot)
  claimRoot,
  required bool Function(StartupDataSelection selection) adopt,
  required void Function(String root) bindRoot,
  required Future<bool> Function() verifyOwnership,
  required Future<void> Function() releaseOwner,
}) async {
  const installed = (mode: StartupRootMode.installed, failure: null);
  if (!supportedPlatform) return installed;
  PortableDataLease? lease;
  var adopted = false;
  try {
    if (!paths.isAbsolute(executablePath)) {
      throw const PortableRootException(PortableRootStatus.invalid);
    }
    final marker = await readMarker(
      paths.join(paths.dirname(executablePath), portableMarkerName),
    );
    if (marker == PortableMarkerState.absent) return installed;
    if (marker != PortableMarkerState.enabled) {
      throw const PortableRootException(PortableRootStatus.invalid);
    }
    if (updateResumeRequested) {
      throw const PortableRootException(PortableRootStatus.conflict);
    }

    final installedRoot = await readInstalledRoot();
    final selection = await claimRoot(installedRoot);
    lease = selection.lease;
    if (!selection.portable ||
        lease == null ||
        lease.isReleased ||
        !paths.isAbsolute(selection.root) ||
        !adopt(selection)) {
      throw const PortableRootException(PortableRootStatus.conflict);
    }
    adopted = true;
    bindRoot(selection.root);
    if (!await verifyOwnership()) {
      throw const PortableRootException(PortableRootStatus.conflict);
    }
    return (mode: StartupRootMode.portable, failure: null);
  } catch (error) {
    try {
      if (adopted) {
        await releaseOwner();
      } else {
        await lease?.release();
      }
    } catch (_) {
      return (
        mode: StartupRootMode.rejected,
        failure: PortableRootStatus.invalid,
      );
    }
    return (
      mode: StartupRootMode.rejected,
      failure: error is PortableRootException
          ? error.status
          : PortableRootStatus.invalid,
    );
  }
}
