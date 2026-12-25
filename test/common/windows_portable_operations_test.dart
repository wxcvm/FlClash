import 'dart:io';

import 'package:fl_clash/common/launch.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/portable_data_root.dart';
import 'package:fl_clash/common/portable_filesystem.dart';
import 'package:fl_clash/common/portable_startup_failure.dart';
import 'package:fl_clash/common/protocol.dart';
import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _AutostartSpy implements AutostartEntry {
  int calls = 0;

  @override
  Future<bool> isEnabled() async {
    calls++;
    return true;
  }

  @override
  Future<bool> setEnabled(bool enabled) async {
    calls++;
    return true;
  }
}

void main() {
  test(
    'portable operations skip actual autostart and protocol adapters',
    () async {
      final temp = Directory.systemTemp.createTempSync('fic-operations-');
      addTearDown(() => temp.delete(recursive: true));
      final bundle = Directory(p.join(temp.path, 'bundle'))..createSync();
      final root = p.join(bundle.path, portableDataDirectoryName);
      final fs = PortableFilesystem(
        executablePath: p.join(bundle.path, 'FlClash.exe'),
        osDataRoot: p.join(temp.path, 'installed'),
        osCacheRoot: p.join(temp.path, 'installed-cache'),
      );
      expect((await fs.inspect(root)).status, PortableRootStatus.ready);
      final lease = await fs.claim(root);
      expect(lease, isNotNull);
      addTearDown(() => lease!.release());
      final dirs = await fs.prepareDirectories((
        root: root,
        portable: true,
        lease: lease,
      ));
      AppPath.configurePortableDirectories(dirs);
      final oldEntry = AutoLaunch.entry;
      final oldRegister = Protocol.registerScheme;
      addTearDown(() {
        AutoLaunch.entry = oldEntry;
        Protocol.registerScheme = oldRegister;
      });
      final spy = _AutostartSpy();
      AutoLaunch.entry = spy;
      var registrations = 0;
      Protocol.registerScheme =
          ({required String scheme, required String executable}) async {
            registrations++;
            return true;
          };

      expect(await AutoLaunch().isEnable, isFalse);
      expect(await AutoLaunch().enable(), isFalse);
      expect(await AutoLaunch().disable(), isFalse);
      await AutoLaunch().updateStatus(true);
      await Protocol().registerWindows(protocolSchemes);
      expect(spy.calls, 0);
      expect(registrations, 0);
      var helperInstalls = 0;
      expect(
        await registerHelperService(() async {
          helperInstalls++;
          return true;
        }),
        AuthorizeCode.error,
      );
      expect(await system.authorizeCore(), AuthorizeCode.error);
      if (Platform.isWindows) {
        expect(system.hasHelperService, isFalse);
      }
      expect(helperInstalls, 0);
    },
  );

  test('startup failure messages expose only status and repair action', () {
    for (final status in PortableRootStatus.values) {
      final text = portableStartupFailureMessage(status);
      expect(text, contains(status.name));
      expect(text, contains('FlClash.portable'));
      expect(text, contains('will not be cleared'));
    }
  });
}
