import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/app_update.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('checking install permission never launches the installer', () async {
    final plugin = App();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    var allowed = false;
    messenger.setMockMethodCallHandler(plugin.methodChannel, (call) async {
      calls.add(call.method);
      return call.method == 'canRequestPackageInstalls' ? allowed : true;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(plugin.methodChannel, null),
    );
    expect(await plugin.canRequestPackageInstalls(), isFalse);
    expect(await plugin.openInstallPermissionSettings(), isTrue);
    allowed = true;
    expect(await plugin.canRequestPackageInstalls(), isTrue);
    expect(calls, [
      'canRequestPackageInstalls',
      'openInstallPermissionSettings',
      'canRequestPackageInstalls',
    ]);
  });

  test('APK handoff uses the external opener before a session', () async {
    final plugin = App();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(plugin.methodChannel, (call) async {
      calls.add(call);
      return call.method == 'openPackageInstaller';
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(plugin.methodChannel, null),
    );

    expect(await plugin.openPackageInstaller('/updates/FlClash.apk'), isTrue);
    expect(calls.single.method, 'openPackageInstaller');
    expect(calls.single.arguments, {'path': '/updates/FlClash.apk'});
  });

  String? nameOn(Abi abi, {required bool replaceable}) {
    final asset = selfUpdateAssetFor(abi, replaceable: replaceable);
    return asset == null ? null : updateAssetName('v0.9.4', asset);
  }

  group('selfUpdateAssetFor', () {
    test('names the APK built for the running ABI', () {
      expect(
        nameOn(Abi.androidArm64, replaceable: false),
        'FlClash-0.9.4-android-arm64.apk',
      );
      expect(
        nameOn(Abi.androidArm, replaceable: false),
        'FlClash-0.9.4-android-armv7.apk',
      );
      expect(
        nameOn(Abi.androidX64, replaceable: false),
        'FlClash-0.9.4-android-amd64.apk',
      );
    });

    test('names the Windows installer only for an installed build', () {
      expect(
        nameOn(Abi.windowsX64, replaceable: true),
        'FlClash-0.9.4-windows-amd64-setup.exe',
      );
      expect(
        nameOn(Abi.windowsArm64, replaceable: true),
        'FlClash-0.9.4-windows-arm64-setup.exe',
      );
      expect(nameOn(Abi.windowsX64, replaceable: false), isNull);
    });

    test('names the macOS dmg only for a bundle the updater can replace', () {
      expect(
        nameOn(Abi.macosArm64, replaceable: true),
        'FlClash-0.9.4-macos-arm64.dmg',
      );
      expect(
        nameOn(Abi.macosX64, replaceable: true),
        'FlClash-0.9.4-macos-amd64.dmg',
      );
      expect(nameOn(Abi.macosArm64, replaceable: false), isNull);
    });

    test('leaves Linux to the release page', () {
      for (final abi in [Abi.linuxX64, Abi.linuxArm64]) {
        expect(nameOn(abi, replaceable: true), isNull);
      }
    });
  });

  test('asks for the files a rebuild tag published', () {
    final asset = selfUpdateAssetFor(Abi.androidArm64, replaceable: false)!;

    expect(
      updateAssetName('v0.9.4-pre.1+2', asset),
      'FlClash-0.9.4-pre.1.2-android-arm64.apk',
    );
    expect(
      updateChecksumsName('v0.9.4-pre.1+2'),
      'FlClash-0.9.4-pre.1.2-SHA256SUMS',
    );
  });

  test('preview updates compare numeric version, run and attempt', () {
    expect(isPreviewReleaseTag('v0.9.3-preview.1.1'), isTrue);
    expect(isPreviewReleaseTag('v0.9.3'), isFalse);
    expect(
      isNewerPreviewTag('v0.9.3-preview.10.1', 'v0.9.3-preview.9.1'),
      isTrue,
    );
    expect(
      isNewerPreviewTag('v0.9.3-preview.1.2', 'v0.9.3-preview.1.1'),
      isTrue,
    );
    expect(
      isNewerPreviewTag('v0.9.3-preview.1.1', 'v0.9.3-preview.1.1'),
      isFalse,
    );
    expect(
      isNewerPreviewTag('v0.9.4-preview.1.1', 'v0.9.3-preview.99.1'),
      isTrue,
    );
    expect(
      isNewerPreviewTag('v0.9.3-preview.99.1', 'v0.9.4-preview.1.1'),
      isFalse,
    );
  });

  group('release channel comparison', () {
    test(
      'compares stable and prerelease lines without losing preview order',
      () {
        expect(
          isNewerReleaseForChannel(
            'v0.9.4',
            installedVersion: '0.9.3',
            installedPreviewTag: '',
            channel: UpdateChannel.stable,
          ),
          isTrue,
        );
        expect(
          isNewerReleaseForChannel(
            'v0.9.3-preview.10.1',
            installedVersion: '0.9.3',
            installedPreviewTag: '',
            channel: UpdateChannel.pre,
          ),
          isFalse,
        );
        expect(
          isNewerReleaseForChannel(
            'v0.9.4-preview.1.1',
            installedVersion: '0.9.3',
            installedPreviewTag: '',
            channel: UpdateChannel.pre,
          ),
          isTrue,
        );
        expect(
          isNewerReleaseForChannel(
            'v0.9.3',
            installedVersion: '0.9.3',
            installedPreviewTag: 'v0.9.3-preview.16.1',
            channel: UpdateChannel.pre,
          ),
          isTrue,
        );
        expect(
          isNewerReleaseForChannel(
            'v0.9.3-preview.16.2',
            installedVersion: '0.9.3',
            installedPreviewTag: 'v0.9.3-preview.16.1',
            channel: UpdateChannel.pre,
          ),
          isTrue,
        );
        expect(
          compareReleaseTags('v0.9.4', 'v0.9.3-preview.99.1'),
          greaterThan(0),
        );
        expect(
          compareReleaseTags('v0.9.3', 'v0.9.3-preview.16.1'),
          greaterThan(0),
        );
        expect(
          compareReleaseTags('v0.9.3-preview.10.1', 'v0.9.3-preview.9.2'),
          greaterThan(0),
        );
      },
    );
  });

  group('releaseChecksum', () {
    const digest =
        'ff6a953c0f5c12e6bdc97b49428b565b64c4a62d85e50081823ba297407529b1';

    test('reads the entry sha256sum wrote for a file', () {
      final sums =
          '$digest  FlClash-0.9.5-android-arm64.apk\n'
          '${'0' * 64}  FlClash-0.9.5-windows-amd64-setup.exe\n';

      expect(releaseChecksum(sums, 'FlClash-0.9.5-android-arm64.apk'), digest);
    });

    test('accepts the binary marker, upper case and CRLF', () {
      final sums = '${digest.toUpperCase()} *FlClash.apk\r\n';

      expect(releaseChecksum(sums, 'FlClash.apk'), digest);
    });

    test('answers null for a file the listing does not name', () {
      expect(releaseChecksum('$digest  other.apk\n', 'FlClash.apk'), isNull);
      expect(releaseChecksum('not a listing', 'FlClash.apk'), isNull);
    });
  });

  test('fileSha256 hashes the file on disk', () async {
    final directory = await Directory.systemTemp.createTemp('app_update');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/package');
    await file.writeAsString('package');

    expect(
      await fileSha256(file.path),
      sha256.convert(utf8.encode('package')).toString(),
    );
  });

  test(
    'offline transactions reject installers from before the watch protocol',
    () {
      const name = 'FlClash-0.9.3-windows-amd64-setup.exe';
      final digest = List.filled(64, 'a').join();
      final manifest = '$digest  $name\n';
      expect(installableReleaseChecksum(manifest, name), isNull);
      expect(
        installableReleaseChecksum(
          '$watchedWindowsInstallerMarker\n$manifest',
          name,
        ),
        digest,
      );
    },
  );
}
