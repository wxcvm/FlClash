import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fl_clash/common/app_update.dart';
import 'package:path/path.dart' as p;

bool validUpdateTransactionId(String id) =>
    id.length == 32 && RegExp(r'^[a-f0-9]{32}$').hasMatch(id);

bool hasFreshUpdateConnectivity(Map<String, dynamic> health, int startedAt) {
  final checkedAt = health['checked-at'];
  final checks = health['checks'];
  return (health['state'] == 'reachable' ||
          health['state'] == 'partial-connectivity') &&
      checkedAt is num &&
      checkedAt >= startedAt &&
      checks is List &&
      checks.any((check) {
        if (check is! Map || check['state'] != 'reachable') return false;
        final status = check['http-status'];
        return status is int && status >= 200 && status < 300;
      });
}

Future<bool> verifyUpdateEndpoints({
  int? proxyPort,
  Future<int> Function(Uri uri)? probe,
}) async {
  Future<int> request(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 3)
      ..badCertificateCallback = null;
    client.findProxy = (_) =>
        proxyPort == null ? 'DIRECT' : 'PROXY 127.0.0.1:$proxyPort';
    try {
      final outgoing = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 4));
      outgoing.followRedirects = false;
      final response = await outgoing.close().timeout(
        const Duration(seconds: 5),
      );
      await response.drain<void>().timeout(const Duration(seconds: 2));
      return response.statusCode;
    } finally {
      client.close(force: true);
    }
  }

  final results = await Future.wait(
    [
      'https://www.gstatic.com/generate_204',
      'https://www.cloudflare.com/cdn-cgi/trace',
    ].map((target) async {
      try {
        final status = await (probe ?? request)(Uri.parse(target));
        return status >= 200 && status < 300;
      } on Exception {
        return false;
      }
    }),
  );
  return results.any((value) => value);
}

String windowsUpdateRoot() {
  final local = Platform.environment['LOCALAPPDATA'];
  if (local == null || local.isEmpty) throw StateError('LOCALAPPDATA missing');
  return p.join(local, 'com.follow', 'clash', 'update-recovery');
}

Future<void> writeUpdateJson(String path, Map<String, dynamic> value) async {
  final temporary = File('$path.tmp');
  await temporary.writeAsString(jsonEncode(value), flush: true);
  await temporary.rename(path);
}

final class WindowsUpdateTransaction {
  const WindowsUpdateTransaction(this.id, this.root);

  final String id;
  final String root;

  String get databaseSnapshot => p.join(root, 'config', 'database.sqlite');

  Future<void> beginExit() => _writeHandoff('quiescing');
  Future<void> commitExit() => _writeHandoff('committed');

  Future<void> _writeHandoff(String state) => writeUpdateJson(
    p.join(root, 'handoff.json'),
    {'id': id, 'pid': pid, 'state': state},
  );

  Future<bool> waitUntilArmed({
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final file = File(p.join(root, 'status.json'));
      if (await file.exists()) {
        final value = jsonDecode(await file.readAsString());
        if (value is Map) {
          if (value['state'] == 'ready') return true;
          if (['failed', 'aborted'].contains(value['state'])) return false;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }

  static Future<WindowsUpdateTransaction> prepare({
    required String installer,
    required String installerSha256,
    required String installDir,
    required String dataDir,
    required bool running,
    required bool tun,
    required bool systemProxy,
    required Map<String, dynamic>? nativeCore,
  }) async {
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final root = p.join(windowsUpdateRoot(), id);
    await Directory(p.join(root, 'config')).create(recursive: true);
    if (await fileSha256(installer) != installerSha256.toLowerCase()) {
      throw StateError('Installer checksum changed');
    }
    final stagedInstaller = await File(
      installer,
    ).copy(p.join(root, 'installer.exe'));
    if (await fileSha256(stagedInstaller.path) !=
        installerSha256.toLowerCase()) {
      throw StateError('Staged installer checksum mismatch');
    }
    await writeUpdateJson(p.join(root, 'transaction.json'), {
      'version': 1,
      'id': id,
      'parentPid': pid,
      'installDir': p.normalize(p.absolute(installDir)),
      'dataDir': p.normalize(p.absolute(dataDir)),
      'installerSha256': installerSha256,
      'running': running,
      'tun': tun,
      'systemProxy': systemProxy,
      'nativeCore': nativeCore,
    });
    return WindowsUpdateTransaction(id, root);
  }
}

final class WindowsUpdateResume {
  const WindowsUpdateResume(this.root, this.phase, this.manifest);

  final String root;
  final String phase;
  final Map<String, dynamic> manifest;

  bool get running => manifest['running'] == true;

  static Future<WindowsUpdateResume?> load(List<String> args) async {
    if (!Platform.isWindows) return null;
    final ids = args
        .where((value) => value.startsWith('--resume-update='))
        .toList();
    if (ids.isEmpty) return null;
    if (ids.length != 1)
      throw const FormatException('Duplicate update transaction');
    final id = ids.single.substring('--resume-update='.length);
    if (!validUpdateTransactionId(id))
      throw const FormatException('Invalid update transaction');
    final phases = args
        .where((value) => value.startsWith('--update-phase='))
        .toList();
    if (phases.length != 1) throw const FormatException('Missing update phase');
    final phase = phases.single.substring('--update-phase='.length);
    if (phase != 'candidate' && phase != 'rollback')
      throw const FormatException('Invalid update phase');
    final root = p.join(windowsUpdateRoot(), id);
    final decoded = jsonDecode(
      await File(p.join(root, 'transaction.json')).readAsString(),
    );
    if (decoded is! Map<String, dynamic> ||
        decoded['id'] != id ||
        decoded['version'] != 1) {
      throw const FormatException('Invalid update manifest');
    }
    final expected = p.join(decoded['installDir'] as String, 'FlClash.exe');
    if (!p.equals(
      p.normalize(expected).toLowerCase(),
      p.normalize(Platform.resolvedExecutable).toLowerCase(),
    )) {
      throw const FormatException('Update installation mismatch');
    }
    return WindowsUpdateResume(root, phase, decoded);
  }

  Future<void> waitForService() async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    final file = File(p.join(root, 'service-ready-$phase'));
    while (DateTime.now().isBefore(deadline)) {
      if (await file.exists() && (await file.readAsString()).trim() == '$pid')
        return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw TimeoutException('Update helper did not become ready');
  }

  Future<void> report(String state) => writeUpdateJson(
    p.join(root, 'receipt-$phase.json'),
    {'id': manifest['id'], 'phase': phase, 'state': state, 'pid': pid},
  );
}
