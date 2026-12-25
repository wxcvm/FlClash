import 'package:path/path.dart' as p;

const portableDataDirectoryName = 'portable-data';

enum PortableRootStatus { ready, readOnly, invalid, conflict }

typedef PortableRootEvidence = ({
  String canonicalExecutableDirectory,
  String canonicalOsDataRoot,
  String canonicalPortableRoot,
  PortableRootStatus status,
});

class PortableRootException implements Exception {
  final PortableRootStatus status;

  const PortableRootException(this.status);

  @override
  String toString() => 'PortableRootException(${status.name})';
}

String resolveDataRoot({
  required p.Context paths,
  required bool portable,
  required String executablePath,
  required String osDataRoot,
  PortableRootEvidence Function(String candidate)? inspectPortable,
}) {
  if (!portable) return osDataRoot;
  if (!paths.isAbsolute(executablePath) ||
      !paths.isAbsolute(osDataRoot) ||
      inspectPortable == null) {
    throw const PortableRootException(PortableRootStatus.invalid);
  }
  final directory = paths.dirname(paths.normalize(executablePath));
  final candidate = paths.join(directory, portableDataDirectoryName);
  final evidence = inspectPortable(candidate);
  if (evidence.status != PortableRootStatus.ready) {
    throw PortableRootException(evidence.status);
  }
  final canonicalExecutableDirectory = evidence.canonicalExecutableDirectory;
  final canonicalOsDataRoot = evidence.canonicalOsDataRoot;
  final canonicalPortableRoot = evidence.canonicalPortableRoot;
  if (![
    canonicalExecutableDirectory,
    canonicalOsDataRoot,
    canonicalPortableRoot,
  ].every(paths.isAbsolute)) {
    throw const PortableRootException(PortableRootStatus.invalid);
  }
  final expected = paths.join(
    canonicalExecutableDirectory,
    portableDataDirectoryName,
  );
  if (!paths.equals(expected, canonicalPortableRoot)) {
    throw const PortableRootException(PortableRootStatus.invalid);
  }
  if (paths.equals(canonicalPortableRoot, canonicalOsDataRoot) ||
      paths.isWithin(canonicalPortableRoot, canonicalOsDataRoot) ||
      paths.isWithin(canonicalOsDataRoot, canonicalPortableRoot)) {
    throw const PortableRootException(PortableRootStatus.conflict);
  }
  return paths.normalize(canonicalPortableRoot);
}
