import 'dart:convert' show LineSplitter;
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/macos_update.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/release_version.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show PlatformException;
import 'package:path/path.dart';
import 'package:url_launcher/url_launcher.dart';

export 'release_asset.dart' show releaseChecksum;

const legacyReleaseChecksumsName = 'SHA256SUMS';
const watchedWindowsInstallerMarker =
    '# FlClash Windows offline update protocol: 1';

final _previewTagPattern = RegExp(
  r'^v(\d+)\.(\d+)\.(\d+)-preview\.(\d+)\.(\d+)$',
);

bool isPreviewReleaseTag(String tag) => _previewTagPattern.hasMatch(tag);

bool isNewerPreviewTag(String candidate, String current) {
  final next = _previewTagPattern.firstMatch(candidate);
  final previous = _previewTagPattern.firstMatch(current);
  if (next == null || previous == null) return false;
  for (var i = 1; i <= 5; i++) {
    final a = int.parse(next.group(i)!);
    final b = int.parse(previous.group(i)!);
    if (a != b) return a > b;
  }
  return false;
}

String? _releaseBaseVersion(String tag) {
  return RegExp(
    r'^v?(\d+\.\d+\.\d+)(?:-preview\.\d+\.\d+)?(?:\+\d+)?$',
  ).firstMatch(tag)?.group(1);
}

int compareReleaseTags(String left, String right) {
  final leftVersion = _releaseBaseVersion(left);
  final rightVersion = _releaseBaseVersion(right);
  if (leftVersion == null || rightVersion == null) {
    throw FormatException('Invalid release tags: $left, $right');
  }
  final baseComparison = ReleaseVersion.tryParse(
    leftVersion,
  )!.comparePrecedence(ReleaseVersion.tryParse(rightVersion)!);
  if (baseComparison != 0) return baseComparison;
  final leftIsPreview = isPreviewReleaseTag(left);
  final rightIsPreview = isPreviewReleaseTag(right);
  if (leftIsPreview != rightIsPreview) return leftIsPreview ? -1 : 1;
  if (leftIsPreview) {
    if (isNewerPreviewTag(left, right)) return 1;
    if (isNewerPreviewTag(right, left)) return -1;
  }
  return 0;
}

bool isNewerReleaseForChannel(
  String candidate, {
  required String installedVersion,
  required String installedPreviewTag,
  required UpdateChannel channel,
}) {
  if (channel == UpdateChannel.pre &&
      installedPreviewTag.isNotEmpty &&
      isPreviewReleaseTag(candidate)) {
    return isNewerPreviewTag(candidate, installedPreviewTag);
  }
  final candidateVersion = _releaseBaseVersion(candidate);
  final installedComparable = installedPreviewTag.isNotEmpty
      ? _releaseBaseVersion(installedPreviewTag)
      : installedVersion;
  if (candidateVersion == null || installedComparable == null) return false;
  final installed = ReleaseVersion.tryParse(installedComparable);
  if (installed == null) return false;
  final comparison = ReleaseVersion.tryParse(
    candidateVersion,
  )!.comparePrecedence(installed);
  if (comparison != 0) return comparison > 0;
  return installedPreviewTag.isNotEmpty && !isPreviewReleaseTag(candidate);
}

sealed class UpdateDownload {
  const UpdateDownload(this.tag);

  final String tag;
}

final class UpdateDownloading extends UpdateDownload {
  const UpdateDownloading(super.tag, {this.received = 0, this.total = 0});

  final int received;

  /// Zero until the server reports a length.
  final int total;
}

final class UpdateReady extends UpdateDownload {
  const UpdateReady(super.tag, this.path, {required this.sha256});

  final String path;
  final String sha256;
}

@visibleForTesting
SelfUpdateAsset? Function() resolveSelfUpdateAsset = () => selfUpdateAssetFor(
  Abi.current(),
  replaceable: system.isWindows
      ? isInstalledWindowsBuild
      : macosAppUpdate?.canReplace ?? false,
);

final MacosAppUpdate? macosAppUpdate = switch (system.isMacOS
    ? appBundleOf(Platform.resolvedExecutable)
    : null) {
  final bundle? => MacosAppUpdate(bundle),
  null => null,
};

Future<String> get macosInstallFailurePath async {
  return join(await appPath.updateDirPath, 'install-failed');
}

SelfUpdateAsset? get selfUpdateAsset =>
    AppPath.isPortable ? null : resolveSelfUpdateAsset();

@visibleForTesting
Future<bool> Function(Uri uri) launchReleasePage = launchUrl;

const appReleaseLine = ReleaseLine.dev;

const _builtReleaseTag = String.fromEnvironment(
  'RELEASE_TAG',
  defaultValue: previewTag,
);

/// A prerelease build carries only `X.Y.Z` as its version name, so the tag
/// tool/package.dart writes into env.json is what tells it apart.
ReleaseVersion installedReleaseVersion(
  String packageVersion, {
  String builtTag = _builtReleaseTag,
}) {
  return ReleaseVersion.tryParse(builtTag) ??
      ReleaseVersion.tryParse(packageVersion) ??
      const ReleaseVersion(0, 0, 0);
}

/// About names a prerelease by its tag, which its version name leaves out.
String installedVersionLabel(
  String packageVersion, {
  String builtTag = _builtReleaseTag,
}) => ReleaseVersion.tryParse(builtTag)?.toString() ?? 'v$packageVersion';

/// The installed version as the update card sets it beside a tag without its
/// leading `v`.
String installedVersionName(
  String packageVersion, {
  String builtTag = _builtReleaseTag,
}) => installedVersionLabel(
  packageVersion,
  builtTag: builtTag,
).replaceFirst(RegExp('^v'), '');

Future<bool> openReleasePage(String tag) {
  return launchReleasePage(
    Uri.https('github.com', '/$repository/releases/tag/$tag'),
  );
}

Uri releaseAssetUri(String tag, String name) {
  return Uri.https('github.com', '/$repository/releases/download/$tag/$name');
}

String? installableReleaseChecksum(String sums, String name) {
  if (name.endsWith('-setup.exe') &&
      !const LineSplitter()
          .convert(sums)
          .contains(watchedWindowsInstallerMarker)) {
    return null;
  }
  return releaseChecksum(sums, name);
}

Future<String> fileSha256(String path) {
  return Isolate.run(() async {
    final digest = await sha256.bind(File(path).openRead()).first;
    return digest.toString();
  });
}

// The installer that relaunched the app may still hold its file open.
Future<void> clearUpdateDownloads() async {
  try {
    await app?.clearDownloads();
    await safeDeletePath(await appPath.updateDirPath);
  } on PlatformException catch (error) {
    commonPrint.log(
      'Clearing system downloads failed: ${compactError(error)}',
      logLevel: LogLevel.warning,
    );
  } on FileSystemException catch (error) {
    commonPrint.log(
      'Clearing update downloads failed: ${compactError(error)}',
      logLevel: LogLevel.warning,
    );
  }
}

// Inno Setup writes unins000.exe beside the app; the portable zip has none.
bool get isInstalledWindowsBuild =>
    isInstalledWindowsBuildAt(Platform.resolvedExecutable);

@visibleForTesting
bool isInstalledWindowsBuildAt(String executable) {
  if (AppPath.isPortable) return false;
  return File(join(dirname(executable), 'unins000.exe')).existsSync();
}
