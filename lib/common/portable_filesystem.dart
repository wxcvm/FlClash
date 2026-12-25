import 'dart:io';

import 'package:fl_clash/common/portable_data_root.dart';
import 'package:fl_clash/common/portable_startup.dart';
import 'package:path/path.dart' as p;

const portableLockFileName = 'FlClash.lock';

typedef PortableDirectories = ({
  String root,
  String cache,
  String temp,
  String downloads,
});

final class PortableFilesystem {
  final String executablePath;
  final String osDataRoot;
  final String? osCacheRoot;
  String? _readyRoot;
  bool _claimed = false;
  PortableDataLease? _activeLease;

  PortableFilesystem({
    required this.executablePath,
    required this.osDataRoot,
    this.osCacheRoot,
  });

  Future<PortableRootEvidence> inspect(String candidate) async {
    if (_claimed) return _failure(PortableRootStatus.conflict);
    _readyRoot = null;
    if (!p.isAbsolute(executablePath) ||
        !p.isAbsolute(osDataRoot) ||
        (osCacheRoot != null && !p.isAbsolute(osCacheRoot!)) ||
        !p.equals(
          candidate,
          p.join(
            p.dirname(p.normalize(executablePath)),
            portableDataDirectoryName,
          ),
        )) {
      return _failure(PortableRootStatus.invalid);
    }
    late final String executableDirectory;
    late final String osRoot;
    late final String root;
    String? cacheRoot;
    try {
      executableDirectory = await Directory(
        p.dirname(p.normalize(executablePath)),
      ).resolveSymbolicLinks();
      osRoot = await _canonicalProspectiveDirectory(osDataRoot);
      if (osCacheRoot != null) {
        cacheRoot = await _canonicalProspectiveDirectory(osCacheRoot!);
      }
      final type = await FileSystemEntity.type(candidate, followLinks: false);
      if (type != FileSystemEntityType.directory &&
          type != FileSystemEntityType.notFound) {
        return _failure(PortableRootStatus.invalid);
      }
      root = type == FileSystemEntityType.directory
          ? await Directory(candidate).resolveSymbolicLinks()
          : p.join(executableDirectory, portableDataDirectoryName);
    } on FileSystemException {
      return _failure(PortableRootStatus.invalid);
    }
    if (cacheRoot != null &&
        (p.equals(root, cacheRoot) ||
            p.isWithin(root, cacheRoot) ||
            p.isWithin(cacheRoot, root))) {
      return _failure(PortableRootStatus.conflict);
    }
    final evidence = (
      canonicalExecutableDirectory: executableDirectory,
      canonicalOsDataRoot: osRoot,
      canonicalPortableRoot: root,
      status: PortableRootStatus.ready,
    );
    try {
      resolveDataRoot(
        paths: p.context,
        portable: true,
        executablePath: executablePath,
        osDataRoot: osDataRoot,
        inspectPortable: (_) => evidence,
      );
    } on PortableRootException catch (error) {
      return _failure(error.status);
    }
    try {
      final directory = Directory(candidate);
      final type = await FileSystemEntity.type(candidate, followLinks: false);
      if (type == FileSystemEntityType.notFound) await directory.create();
      if (await FileSystemEntity.type(candidate, followLinks: false) !=
              FileSystemEntityType.directory ||
          !p.equals(await directory.resolveSymbolicLinks(), root)) {
        return _failure(PortableRootStatus.invalid);
      }
      final probe = await directory.createTemp('.portable-write-');
      await probe.delete();
    } on FileSystemException {
      return _failure(PortableRootStatus.readOnly);
    }
    _readyRoot = root;
    return evidence;
  }

  Future<PortableDataLease?> claim(String root) async {
    if (_claimed || _readyRoot == null || !p.equals(root, _readyRoot!)) {
      return null;
    }
    _claimed = true;
    RandomAccessFile? handle;
    try {
      final directory = Directory(root);
      if (!p.equals(await directory.resolveSymbolicLinks(), root)) {
        throw const FileSystemException('Invalid portable lock directory');
      }
      final path = p.join(root, portableLockFileName);
      var type = await FileSystemEntity.type(path, followLinks: false);
      final file = File(path);
      if (type == FileSystemEntityType.notFound) {
        try {
          await file.create(exclusive: true);
        } on FileSystemException {
          if (await FileSystemEntity.type(path, followLinks: false) !=
              FileSystemEntityType.file) {
            rethrow;
          }
        }
        type = await FileSystemEntity.type(path, followLinks: false);
      }
      if (type != FileSystemEntityType.file ||
          !p.equals(await file.resolveSymbolicLinks(), path)) {
        throw const FileSystemException('Invalid portable lock file');
      }
      handle = await file.open(mode: FileMode.append);
      if (await FileSystemEntity.type(path, followLinks: false) !=
              FileSystemEntityType.file ||
          !p.equals(await file.resolveSymbolicLinks(), path)) {
        throw const FileSystemException('Portable lock changed');
      }
      await handle.lock(FileLock.exclusive);
      final retained = handle;
      final lease = PortableDataLease(() async {
        try {
          await retained.close();
        } finally {
          _claimed = false;
          _activeLease = null;
        }
      });
      _activeLease = lease;
      return lease;
    } on FileSystemException {
      try {
        await handle?.close();
      } finally {
        _claimed = false;
      }
      return null;
    }
  }

  Future<PortableDirectories> prepareDirectories(
    StartupDataSelection selection,
  ) async {
    if (!_claimed ||
        !selection.portable ||
        selection.lease == null ||
        !identical(selection.lease, _activeLease) ||
        selection.lease!.isReleased ||
        _readyRoot == null ||
        !p.equals(selection.root, _readyRoot!)) {
      throw const PortableRootException(PortableRootStatus.conflict);
    }
    final root = selection.root;
    try {
      final directory = Directory(root);
      if (!p.equals(await directory.resolveSymbolicLinks(), root)) {
        throw const PortableRootException(PortableRootStatus.invalid);
      }
      await for (final entry in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        final type = await FileSystemEntity.type(
          entry.path,
          followLinks: false,
        );
        if ((type != FileSystemEntityType.file &&
                type != FileSystemEntityType.directory) ||
            !p.equals(await entry.resolveSymbolicLinks(), entry.path) ||
            !p.isWithin(root, entry.path)) {
          throw const PortableRootException(PortableRootStatus.invalid);
        }
      }
      Future<String> child(String name) async {
        final path = p.join(root, name);
        final dir = Directory(path);
        final type = await FileSystemEntity.type(path, followLinks: false);
        if (type == FileSystemEntityType.notFound) await dir.create();
        if (await FileSystemEntity.type(path, followLinks: false) !=
                FileSystemEntityType.directory ||
            !p.equals(await dir.resolveSymbolicLinks(), path)) {
          throw const PortableRootException(PortableRootStatus.invalid);
        }
        final probe = await dir.createTemp('.portable-write-');
        await probe.delete();
        return path;
      }

      return (
        root: root,
        cache: await child('cache'),
        temp: await child('tmp'),
        downloads: await child('downloads'),
      );
    } on FileSystemException {
      throw const PortableRootException(PortableRootStatus.readOnly);
    }
  }

  PortableRootEvidence _failure(PortableRootStatus status) => (
    canonicalExecutableDirectory: '',
    canonicalOsDataRoot: '',
    canonicalPortableRoot: '',
    status: status,
  );
}

Future<String> _canonicalProspectiveDirectory(String path) async {
  final missing = <String>[];
  var current = p.normalize(path);
  while (true) {
    final type = await FileSystemEntity.type(current, followLinks: false);
    if (type != FileSystemEntityType.notFound) {
      if (await FileSystemEntity.type(current) !=
          FileSystemEntityType.directory) {
        throw const FileSystemException('Invalid OS data directory');
      }
      final directory = Directory(current);
      final resolved = await directory.resolveSymbolicLinks();
      if (missing.isNotEmpty) {
        final first = p.join(current, missing.last);
        await for (final entry in directory.list(followLinks: false)) {
          if (p.equals(entry.path, first)) {
            throw const FileSystemException('Unresolved OS data directory');
          }
        }
      }
      return p.joinAll([resolved, ...missing.reversed]);
    }
    final parent = p.dirname(current);
    if (p.equals(parent, current)) {
      throw const FileSystemException('Unresolved OS data directory');
    }
    missing.add(p.basename(current));
    current = parent;
  }
}
