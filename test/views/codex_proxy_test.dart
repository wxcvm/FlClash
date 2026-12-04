import 'package:fl_clash/core/desktop/codex_proxy_launcher.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/views/config/codex_proxy.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  testWidgets('the Tools entry works with system proxy and TUN off', (
    tester,
  ) async {
    final started = <String>[];
    final launch = CodexProxyLauncher(
      isElevated: () => false,
      localAppData: () => r'C:\Users\demo\AppData\Local',
      roamingAppData: () => r'C:\Users\demo\AppData\Roaming',
      fileExists: (_) async => true,
      appRunning: () async => false,
      portListening: (port) async => port == 17890,
      start: (_, args, _) async => started.addAll(args),
    );
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        includeNavigatorKey: false,
        overrides: [
          safeModeProvider.overrideWithValue(false),
          isStartProvider.overrideWithValue(true),
          suspendProvider.overrideWithValue(false),
          coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
          networkSettingProvider.overrideWithBuild(
            (_, _) => const NetworkProps(systemProxy: false),
          ),
          patchClashConfigProvider.overrideWithBuild(
            (_, _) => const PatchClashConfig(mixedPort: 17890, tun: Tun()),
          ),
        ],
        child: CodexProxyLaunchSection(launcher: launch),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('127.0.0.1:17890'), findsOneWidget);
    await tester.tap(find.text('Start Codex through proxy'));
    await tester.pumpAndSettle();

    expect(started, [
      '--proxy-server=http://127.0.0.1:17890',
      '--proxy-bypass-list=localhost;127.0.0.1;[::1]',
      r'--user-data-dir=C:\Users\demo\AppData\Roaming\Codex\web\Codex',
    ]);
    expect(tester.takeException(), isNull);
  });
}
