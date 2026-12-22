import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/path.dart';
import 'package:path/path.dart' as p;

import 'native_core.dart';

const _maxArchiveBytes = 100 * 1024 * 1024;
const _maxFileBytes = 160 * 1024 * 1024;
final _safeTag = RegExp(r'^[A-Za-z0-9._-]+$');
final _sha256Digest = RegExp(r'^sha256:([0-9a-fA-F]{64})$');

bool _validTag(String tag) =>
    _safeTag.hasMatch(tag) && tag != '.' && tag != '..';

typedef NativeReleaseFetch = Future<Map<String, dynamic>> Function(Uri url);
typedef NativeArchiveFetch = Future<void> Function(Uri url, File destination);

String? _concordAsset(String tag, Abi abi) {
  final target = switch (abi) {
    Abi.windowsX64 => 'x86_64-pc-windows-msvc.exe',
    Abi.windowsArm64 => 'aarch64-pc-windows-msvc.exe',
    Abi.linuxX64 => 'x86_64-unknown-linux-gnu',
    Abi.linuxArm64 => 'aarch64-unknown-linux-gnu',
    Abi.macosX64 => 'x86_64-apple-darwin',
    Abi.macosArm64 => 'aarch64-apple-darwin',
    _ => null,
  };
  return target == null ? null : 'concord-$tag-$target';
}

/// Resolves release asset names for the supported desktop platforms.
String? nativeWindowsAssetName(NativeCoreKind kind, String tag, Abi abi) {
  if (!_validTag(tag)) return null;
  final architecture = switch (abi) {
    Abi.windowsX64 => 'amd64',
    Abi.windowsArm64 => 'arm64',
    _ => null,
  };
  if (architecture == null) return null;
  if (kind == NativeCoreKind.concord) return _concordAsset(tag, abi);
  if (kind == NativeCoreKind.singBox) {
    final version = tag.startsWith('v') ? tag.substring(1) : tag;
    return 'sing-box-$version-windows-$architecture.zip';
  }
  if (kind == NativeCoreKind.hysteria2) {
    return 'hysteria-windows-$architecture.exe';
  }
  return architecture == 'amd64'
      ? 'Xray-windows-64.zip'
      : 'Xray-windows-arm64-v8a.zip';
}

/// Linux/macOS use the upstream command-line releases rather than their
/// graphical application packages.
String? nativeReleaseAssetName(NativeCoreKind kind, String tag, Abi abi) {
  final windows = nativeWindowsAssetName(kind, tag, abi);
  if (windows != null) return windows;
  if (!_validTag(tag)) return null;
  final platform = switch (abi) {
    Abi.linuxX64 => 'linux-amd64',
    Abi.linuxArm64 => 'linux-arm64',
    Abi.macosX64 => 'darwin-amd64',
    Abi.macosArm64 => 'darwin-arm64',
    _ => null,
  };
  if (platform == null) return null;
  if (kind == NativeCoreKind.concord) return _concordAsset(tag, abi);
  if (kind == NativeCoreKind.singBox) {
    final version = tag.startsWith('v') ? tag.substring(1) : tag;
    return 'sing-box-$version-$platform.tar.gz';
  }
  if (kind == NativeCoreKind.hysteria2) {
    return 'hysteria-$platform';
  }
  return switch (abi) {
    Abi.linuxX64 => 'Xray-linux-64.zip',
    Abi.linuxArm64 => 'Xray-linux-arm64-v8a.zip',
    Abi.macosX64 => 'Xray-macos-64.zip',
    Abi.macosArm64 => 'Xray-macos-arm64-v8a.zip',
    _ => null,
  };
}

String _nativeExecutableName(NativeCoreKind kind, Abi abi) {
  final windows = abi == Abi.windowsX64 || abi == Abi.windowsArm64;
  return '${kind.executableName}${windows ? '.exe' : ''}';
}

String _repository(NativeCoreKind kind) => switch (kind) {
  NativeCoreKind.concord => 'concord-net/concord',
  NativeCoreKind.singBox => 'SagerNet/sing-box',
  NativeCoreKind.xray => 'XTLS/Xray-core',
  NativeCoreKind.hysteria2 => 'HyNetworks/hysteria',
};

final class NativeCoreRelease {
  final NativeCoreKind kind;
  final String tag;
  final Uri downloadUrl;
  final String sha256Hex;
  final int size;

  const NativeCoreRelease({
    required this.kind,
    required this.tag,
    required this.downloadUrl,
    required this.sha256Hex,
    required this.size,
  });

  static NativeCoreRelease fromMetadata(
    NativeCoreKind kind,
    Map<String, dynamic> metadata,
    Abi abi,
  ) {
    final rawTag = metadata['tag_name'];
    // Hysteria releases use app/v2.x.y tags. Keep the full upstream tag
    // for downloads, but use a path-safe version for local installation.
    var tag = rawTag;
    if (kind == NativeCoreKind.hysteria2 &&
        rawTag is String &&
        rawTag.startsWith('app/')) {
      tag = rawTag.substring(4);
    }
    if (kind == NativeCoreKind.concord && rawTag is String) {
      if (!RegExp(r'^v[0-9]+\.[0-9]+\.[0-9]+(?:\+[0-9]+)?$').hasMatch(rawTag)) {
        throw const FormatException('Invalid Concord release version');
      }
      tag = rawTag.replaceAll('+', '.');
    }
    if (tag is! String || !_validTag(tag)) {
      throw const FormatException('Invalid upstream release version');
    }
    final name = nativeReleaseAssetName(kind, tag, abi);
    if (name == null) {
      throw UnsupportedError(
        'Automatic installation is not available on this platform',
      );
    }
    final assets = metadata['assets'];
    if (assets is! List) {
      throw const FormatException('Upstream release has no assets');
    }
    for (final item in assets) {
      if (item is! Map || item['name'] != name) continue;
      final digest = item['digest'];
      final size = item['size'];
      if (digest is! String ||
          !_sha256Digest.hasMatch(digest) ||
          size is! int ||
          size < 1 ||
          size > _maxArchiveBytes) {
        throw const FormatException('Upstream asset has no valid SHA-256/size');
      }
      // Build from the trusted official repository and the exact asset name,
      // rather than using an arbitrary download URL supplied by API metadata.
      return NativeCoreRelease(
        kind: kind,
        tag: tag,
        downloadUrl: Uri.parse(
          'https://github.com/${_repository(kind)}/releases/download/'
          '${rawTag.toString().replaceAll('+', '%2B')}/$name',
        ),
        sha256Hex: digest.substring('sha256:'.length).toLowerCase(),
        size: size,
      );
    }
    throw FormatException('No official core asset found: $name');
  }
}

final class NativeCoreInstallation {
  final String tag;
  final String executable;
  final bool alreadyInstalled;

  const NativeCoreInstallation({
    required this.tag,
    required this.executable,
    required this.alreadyInstalled,
  });
}

String bundledConcordPath(String directory, Abi abi) =>
    abi == Abi.macosArm64 || abi == Abi.macosX64
    ? p.join(directory, 'ConcordCore')
    : p.join(
        directory,
        'concord',
        _nativeExecutableName(NativeCoreKind.concord, abi),
      );

/// Installs release-versioned desktop binaries in application support data.
/// Never replaces FlClash's bundled Mihomo executable or an active native core.
final class NativeCoreInstaller {
  final String? supportRoot;
  final String? bundledRoot;
  final NativeReleaseFetch fetchRelease;
  final NativeArchiveFetch fetchArchive;
  final Abi abi;
  bool _installing = false;

  NativeCoreInstaller({
    this.supportRoot,
    this.bundledRoot,
    NativeReleaseFetch? fetchRelease,
    NativeArchiveFetch? fetchArchive,
    Abi? abi,
  }) : fetchRelease = fetchRelease ?? fetchNativeReleaseMetadata,
       fetchArchive = fetchArchive ?? downloadNativeCoreArchive,
       abi = abi ?? Abi.current();

  bool get supported =>
      nativeReleaseAssetName(NativeCoreKind.singBox, 'v1.0.0', abi) != null;

  Future<String> get _root async =>
      supportRoot ?? p.join(await appPath.homeDirPath, 'native-cores');

  Future<String?> installedExecutable(NativeCoreKind kind) async {
    final directory = p.join(await _root, kind.name);
    final marker = File(p.join(directory, 'current-version.txt'));
    String? tag;
    try {
      if (await marker.exists()) tag = (await marker.readAsString()).trim();
    } on FileSystemException {
      tag = null;
    } on FormatException {
      tag = null;
    }
    if (tag != null && _validTag(tag)) {
      final executable = File(
        p.join(directory, tag, _nativeExecutableName(kind, abi)),
      );
      if (await executable.exists()) return executable.path;
    }
    final bundledDirectory =
        bundledRoot ?? (supportRoot == null ? appPath.executableDirPath : null);
    if (kind == NativeCoreKind.concord && bundledDirectory != null) {
      final bundled = File(bundledConcordPath(bundledDirectory, abi));
      if (await bundled.exists()) return bundled.path;
    }
    return null;
  }

  Future<NativeCoreInstallation> installLatest(NativeCoreKind kind) async {
    if (_installing) {
      throw StateError('A native core installation is in progress');
    }
    _installing = true;
    try {
      final metadata = await fetchRelease(
        Uri.parse(
          'https://api.github.com/repos/${_repository(kind)}/releases/latest',
        ),
      );
      final release = NativeCoreRelease.fromMetadata(kind, metadata, abi);
      return await install(release);
    } finally {
      _installing = false;
    }
  }

  /// The caller must avoid installing while a native process is active.
  Future<NativeCoreInstallation> install(NativeCoreRelease release) async {
    if (nativeReleaseAssetName(release.kind, release.tag, abi) == null) {
      throw UnsupportedError('Unsupported native core platform');
    }
    final kindDir = Directory(p.join(await _root, release.kind.name));
    await kindDir.create(recursive: true);
    final targetDir = Directory(p.join(kindDir.path, release.tag));
    final filename = _nativeExecutableName(release.kind, abi);
    final executable = File(p.join(targetDir.path, filename));
    final exists = await executable.exists();
    if (!exists) {
      if (await targetDir.exists()) {
        throw StateError('Incomplete core installation: ${targetDir.path}');
      }
      final stage = await kindDir.createTemp('.install-');
      try {
        final zip = File(p.join(stage.path, 'release.zip'));
        await fetchArchive(release.downloadUrl, zip);
        final size = await zip.length();
        if (size != release.size || size > _maxArchiveBytes) {
          throw const FormatException('Downloaded archive size mismatch');
        }
        final digest = await sha256.bind(zip.openRead()).first;
        if (digest.toString().toLowerCase() != release.sha256Hex) {
          throw const FormatException('Downloaded archive SHA-256 mismatch');
        }
        if (release.kind == NativeCoreKind.hysteria2 ||
            release.kind == NativeCoreKind.concord) {
          // These release assets are raw binaries, not archives.
          await zip.rename(p.join(stage.path, filename));
        } else {
          final archiveBytes = await zip.readAsBytes();
          final archive = release.downloadUrl.path.endsWith('.tar.gz')
              ? TarDecoder().decodeBytes(
                  GZipDecoder().decodeBytes(archiveBytes, verify: true),
                  verify: true,
                )
              : ZipDecoder().decodeBytes(archiveBytes, verify: true);
          var foundExecutable = false;
          for (final entry in archive) {
            if (!entry.isFile || entry.isSymbolicLink) continue;
            // Ignore archive paths completely: only copy recognized filenames
            // into our flat, fixed installation directory.
            final name = p.posix.basename(entry.name.replaceAll('\\', '/'));
            if (name != filename &&
                !(release.kind == NativeCoreKind.xray &&
                    (name == 'geoip.dat' || name == 'geosite.dat'))) {
              continue;
            }
            if (entry.size > _maxFileBytes) {
              throw const FormatException('Upstream executable is too large');
            }
            if (name == filename && foundExecutable) {
              throw const FormatException('Duplicate executable in archive');
            }
            final bytes = entry.readBytes();
            if (bytes == null) {
              throw const FormatException('Archive entry has no content');
            }
            final file = File(p.join(stage.path, name));
            await file.writeAsBytes(bytes, flush: true);
            if (name == filename) foundExecutable = true;
          }
          if (!foundExecutable) {
            throw const FormatException('Official core executable is missing');
          }
          await zip.delete();
        }
        if (abi == Abi.linuxX64 ||
            abi == Abi.linuxArm64 ||
            abi == Abi.macosX64 ||
            abi == Abi.macosArm64) {
          // Extracted Unix executables need executable permission. Apply it
          // before selecting the new version, never to an active process.
          final result = await Process.run('chmod', [
            '755',
            p.join(stage.path, filename),
          ]);
          if (result.exitCode != 0) {
            throw StateError(
              'Could not enable native core execution: ${result.stderr}',
            );
          }
        }
        await stage.rename(targetDir.path);
      } finally {
        if (await stage.exists()) await stage.delete(recursive: true);
      }
    }
    // Remember the selected version across app restarts without putting any
    // generated file in the application installation directory.
    await File(
      p.join(kindDir.path, 'current-version.txt'),
    ).writeAsString(release.tag, flush: true);
    return NativeCoreInstallation(
      tag: release.tag,
      executable: executable.path,
      alreadyInstalled: exists,
    );
  }
}

Future<HttpClientResponse> _openNativeResponse(
  HttpClient client,
  Uri url,
  Duration responseTimeout, {
  bool metadata = false,
}) async {
  final request = await client.getUrl(url).timeout(responseTimeout);
  request.headers.set(
    HttpHeaders.userAgentHeader,
    'FlClash-native-core-manager',
  );
  if (metadata) {
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/vnd.github+json',
    );
  }
  return request.close().timeout(responseTimeout);
}

Future<T> _withNativeHttpDeadline<T>(
  HttpClient client,
  Duration totalTimeout,
  Future<T> Function() run,
) async {
  var expired = false;
  final timer = Timer(totalTimeout, () {
    expired = true;
    client.close(force: true);
  });
  try {
    final result = await run();
    if (expired) {
      throw TimeoutException('Native core transfer deadline exceeded');
    }
    return result;
  } catch (_) {
    if (expired) {
      throw TimeoutException('Native core transfer deadline exceeded');
    }
    rethrow;
  } finally {
    timer.cancel();
    client.close(force: true);
  }
}

Future<Map<String, dynamic>> fetchNativeReleaseMetadata(
  Uri url, {
  Duration responseTimeout = const Duration(seconds: 15),
  Duration idleTimeout = const Duration(seconds: 15),
  Duration totalTimeout = const Duration(seconds: 45),
}) {
  final client = HttpClient()..connectionTimeout = responseTimeout;
  return _withNativeHttpDeadline(client, totalTimeout, () async {
    final response = await _openNativeResponse(
      client,
      url,
      responseTimeout,
      metadata: true,
    );
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
        'GitHub release lookup failed: ${response.statusCode}',
      );
    }
    final json = jsonDecode(
      await utf8.decoder.bind(response.timeout(idleTimeout)).join(),
    );
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Invalid GitHub release response');
    }
    return json;
  });
}

Future<void> downloadNativeCoreArchive(
  Uri url,
  File destination, {
  Duration responseTimeout = const Duration(seconds: 20),
  Duration idleTimeout = const Duration(seconds: 20),
  Duration totalTimeout = const Duration(minutes: 5),
}) {
  final client = HttpClient()..connectionTimeout = responseTimeout;
  return _withNativeHttpDeadline(client, totalTimeout, () async {
    final response = await _openNativeResponse(client, url, responseTimeout);
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
        'Upstream binary download failed: ${response.statusCode}',
      );
    }
    if (response.contentLength > _maxArchiveBytes) {
      throw const FormatException('Upstream archive exceeds size limit');
    }
    var received = 0;
    final sink = destination.openWrite();
    try {
      await for (final chunk in response.timeout(idleTimeout)) {
        received += chunk.length;
        if (received > _maxArchiveBytes) {
          throw const FormatException('Upstream archive exceeds size limit');
        }
        sink.add(chunk);
      }
    } catch (_) {
      client.close(force: true);
      rethrow;
    } finally {
      await sink.close();
    }
  });
}

final nativeCoreInstaller = NativeCoreInstaller();
