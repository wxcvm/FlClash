import 'dart:io';

import 'package:fl_clash/common/portable_data_root.dart';
import 'package:path/path.dart' as p;

const portableMarkerName = 'FlClash.portable';
const portableMarkerValue = 'flclash-portable-v1';

final _windowsUninstallArtifact = RegExp(
  r'^unins.*\.(exe|dat|msg)$',
  caseSensitive: false,
);

bool isWindowsUninstallArtifact(String fileName) =>
    _windowsUninstallArtifact.hasMatch(fileName);

enum PortableMarkerState { absent, enabled, invalid }

final class PortableDataLease {
  final Future<void> Function() _release;
  Future<void>? _completion;

  PortableDataLease(this._release);

  bool get isReleased => _completion != null;

  Future<void> release() => _completion ??= Future<void>.sync(_release);
}

typedef StartupDataSelection = ({
  String root,
  bool portable,
  PortableDataLease? lease,
});

Future<PortableMarkerState> readPortableMarker(String path) async {
  try {
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await for (final entry in Directory(
        p.dirname(path),
      ).list(followLinks: false)) {
        if (p.equals(entry.path, path)) return PortableMarkerState.invalid;
      }
      return PortableMarkerState.absent;
    }
    if (type != FileSystemEntityType.file) return PortableMarkerState.invalid;
    final file = await File(path).open();
    try {
      final bytes = await file.read(32);
      final text = String.fromCharCodes(bytes);
      if (text == portableMarkerValue ||
          text == '$portableMarkerValue\n' ||
          text == '$portableMarkerValue\r\n') {
        return PortableMarkerState.enabled;
      }
      return PortableMarkerState.invalid;
    } finally {
      await file.close();
    }
  } on FileSystemException {
    return PortableMarkerState.invalid;
  }
}

Future<StartupDataSelection> prepareStartupData({
  required p.Context paths,
  required bool supportedPlatform,
  required String executablePath,
  required String osDataRoot,
  required bool updateResumeRequested,
  required Future<PortableMarkerState> Function(String marker) readMarker,
  required Future<PortableRootEvidence> Function(String candidate) inspect,
  required Future<PortableDataLease?> Function(String root) claim,
}) async {
  if (!supportedPlatform) {
    return (root: osDataRoot, portable: false, lease: null);
  }
  if (!paths.isAbsolute(executablePath)) {
    throw const PortableRootException(PortableRootStatus.invalid);
  }
  final directory = paths.dirname(paths.normalize(executablePath));
  switch (await readMarker(paths.join(directory, portableMarkerName))) {
    case PortableMarkerState.absent:
      return (root: osDataRoot, portable: false, lease: null);
    case PortableMarkerState.invalid:
      throw const PortableRootException(PortableRootStatus.invalid);
    case PortableMarkerState.enabled:
      break;
  }
  if (updateResumeRequested) {
    throw const PortableRootException(PortableRootStatus.conflict);
  }
  if (!paths.isAbsolute(osDataRoot)) {
    throw const PortableRootException(PortableRootStatus.invalid);
  }
  final candidate = paths.join(directory, portableDataDirectoryName);
  final evidence = await inspect(candidate);
  final root = resolveDataRoot(
    paths: paths,
    portable: true,
    executablePath: executablePath,
    osDataRoot: osDataRoot,
    inspectPortable: (_) => evidence,
  );
  final lease = await claim(root);
  if (lease == null) {
    throw const PortableRootException(PortableRootStatus.conflict);
  }
  return (root: root, portable: true, lease: lease);
}
