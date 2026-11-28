import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/windows_update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('transaction IDs cannot select another path', () {
    expect(
      validUpdateTransactionId('0123456789abcdef0123456789abcdef'),
      isTrue,
    );
    for (final id in [
      '',
      '../escape',
      'C:\\escape',
      '0123456789ABCDEF0123456789ABCDEF',
    ]) {
      expect(validUpdateTransactionId(id), isFalse);
    }
  });

  test('a listener alone is not update connectivity proof', () async {
    expect(
      await verifyUpdateEndpoints(
        probe: (_) async => throw const SocketException('refused'),
      ),
      isFalse,
    );
    expect(await verifyUpdateEndpoints(probe: (_) async => 403), isFalse);
    expect(await verifyUpdateEndpoints(probe: (_) async => 204), isTrue);
  });

  test('one restricted site does not roll back a working update', () async {
    final hosts = <String>{};
    expect(
      await verifyUpdateEndpoints(
        probe: (uri) async {
          hosts.add(uri.host);
          if (uri.host == 'www.gstatic.com')
            throw const SocketException('site restricted');
          return 200;
        },
      ),
      isTrue,
    );
    expect(hosts.length, 2);
  });

  test(
    'watchdog must acknowledge before application exit is allowed',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'update-transaction-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final transaction = WindowsUpdateTransaction(
        '0123456789abcdef0123456789abcdef',
        directory.path,
      );
      expect(await transaction.waitUntilArmed(timeout: Duration.zero), isFalse);
      await writeUpdateJson('${directory.path}/status.json', {
        'state': 'failed',
      });
      expect(await transaction.waitUntilArmed(), isFalse);
      await writeUpdateJson('${directory.path}/status.json', {
        'state': 'ready',
      });
      expect(await transaction.waitUntilArmed(), isTrue);
      expect(
        jsonDecode(await File('${directory.path}/status.json').readAsString()),
        {'state': 'ready'},
      );
    },
  );
}
