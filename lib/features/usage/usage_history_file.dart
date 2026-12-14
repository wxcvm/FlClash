import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/file.dart';
import 'package:path/path.dart' show join;

import 'usage_history.dart';

/// Kept separate from configuration, backup and import. Use one owner for
/// [write], so atomic writes never share an in-flight temporary sibling.
class UsageHistoryFile {
  const UsageHistoryFile(this.directory);

  static const folder = 'usage-history-v1';
  final Future<String> Function() directory;

  Future<File> _file() async =>
      File(join(await directory(), folder, 'days.json'));

  Future<String?> read() async {
    final store = await _file();
    try {
      final bytes = await store
          .openRead(0, UsageHistory.maxDocumentLength + 1)
          .expand((chunk) => chunk)
          .toList();
      if (bytes.length > UsageHistory.maxDocumentLength) {
        throw const FormatException();
      }
      return utf8.decode(bytes);
    } on PathNotFoundException {
      return null;
    }
  }

  Future<void> write(String value) async {
    final store = await _file();
    await store.writeAsStringAtomically(value);
  }
}
