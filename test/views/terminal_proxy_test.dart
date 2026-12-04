import 'package:fl_clash/core/desktop/terminal_proxy_launcher.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/views/config/terminal_proxy.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  testWidgets(
    'Tools launch all three terminals with system proxy and TUN off',
    (tester) async {
      final started = <String, String>{};
      final launch = TerminalProxyLauncher(
        environment: () => {
          'SystemRoot': r'C:\Windows',
          'ProgramFiles': r'C:\Program Files',
        },
        isElevated: () => false,
        fileExists: (_) async => true,
        portListening: (port) async => port == 17890,
        start: (file, _, env, _) async => started[file] = env['HTTPS_PROXY']!,
      );
      await tester.pumpWidget(
        TestApp(
          locale: const Locale('en'),
          includeNavigatorKey: false,
          overrides: [
            safeModeProvider.overrideWithValue(false),
            isStartProvider.overrideWithValue(true),
            suspendProvider.overrideWithValue(false),
            coreStatusProvider.overrideWithBuild(
              (_, _) => CoreStatus.connected,
            ),
            networkSettingProvider.overrideWithBuild(
              (_, _) => const NetworkProps(systemProxy: false),
            ),
            patchClashConfigProvider.overrideWithBuild(
              (_, _) => const PatchClashConfig(mixedPort: 17890, tun: Tun()),
            ),
          ],
          child: TerminalProxyLaunchSection(launcher: launch),
        ),
      );
      await tester.pumpAndSettle();

      for (final label in [
        'PowerShell 7',
        'Windows PowerShell 5.1',
        'Command Prompt (CMD)',
      ]) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(started, {
        r'C:\Program Files\PowerShell\7\pwsh.exe': 'http://127.0.0.1:17890',
        r'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe':
            'http://127.0.0.1:17890',
        r'C:\Windows\System32\cmd.exe': 'http://127.0.0.1:17890',
      });
      expect(tester.takeException(), isNull);
    },
  );
}
