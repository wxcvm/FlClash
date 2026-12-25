import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:fl_clash/common/backup.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/models/usage_history.dart';
import 'package:fl_clash/models/usage_history_transfer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart';

void main() {
  test('ordinary shared backup writer excludes local usage history', () async {
    final root = await Directory.systemTemp.createTemp('usage-exclusion-');
    addTearDown(() => root.delete(recursive: true));
    final home = Directory(join(root.path, 'home'))..createSync();
    final snapshot = File(join(root.path, backupDatabaseName))
      ..writeAsStringSync('synthetic snapshot');
    final profile = File(join(home.path, profilesDirectoryName, '1.yaml'))
      ..createSync(recursive: true)
      ..writeAsStringSync('synthetic profile');
    for (final name in [
      'usage.sqlite',
      'usage.sqlite-wal',
      'usage.sqlite-shm',
    ]) {
      File(join(home.path, name)).writeAsStringSync('synthetic usage data');
    }
    const transferName = 'usage-history-hourly.json';
    File(join(home.path, transferName)).writeAsBytesSync(
      UsageHistoryTransfer.encode(
        [
          (
            day: 20260301,
            hour: 12,
            totals: const UsageHistoryTotals(unclassifiedDown: 5),
          ),
        ],
        channel: UsageHistoryTransferChannel.localFile,
        approved: true,
      ),
    );

    final selected = BackupEntries.of(
      profileIds: const [1],
      scriptIds: const [],
      providers: const [],
    );
    expect(selected, [BackupEntries.profile(1)]);
    expect(profile.existsSync(), isTrue);
    final archivePath = join(root.path, 'backup.zip');
    await writeBackupArchive(
      archivePath: archivePath,
      configMap: const {'version': 1},
      databaseSnapshotPath: snapshot.path,
      homeDirPath: home.path,
      entries: selected,
    );
    final archive = ZipDecoder().decodeBytes(
      File(archivePath).readAsBytesSync(),
    );
    expect(
      archive.files.where((entry) => entry.isFile).map((entry) => entry.name),
      unorderedEquals([
        configJsonName,
        backupDatabaseName,
        BackupEntries.profile(1),
      ]),
    );
  });
}
