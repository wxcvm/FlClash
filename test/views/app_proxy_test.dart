import 'dart:io';

import 'package:fl_clash/core/desktop/app_proxy_launcher.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/views/config/app_proxy.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  testWidgets('launches the selected saved app without system proxy or TUN', (
    tester,
  ) async {
    const executable = r'C:\Apps\Sample.exe';
    final calls = <String>[];
    final launcher = AppProxyLauncher(
      isElevated: () => false,
      fileExists: (_) async => true,
      appRunning: (_) async => false,
      portListening: (port) async => port == 17890,
      start: (exe, args, environment) async {
        calls.add(exe);
        calls.add(environment['HTTPS_PROXY']!);
      },
    );
    await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp('app-proxy-ui-');
      addTearDown(() => directory.delete(recursive: true));
      final store = AppProxyStore(() async => directory);
      await store.save(
        const AppProxyEntry(
          id: '0123456789abcdef0123456789abcdef',
          name: 'Sample Browser',
          executable: executable,
          mode: AppProxyMode.environment,
          route: AppProxyRoute.mihomo,
        ),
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
          child: AppProxyView(store: store, launcher: launcher),
        ),
      );
      for (
        var round = 0;
        round < 30 && find.text('Sample Browser').evaluate().isEmpty;
        round++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 15));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(find.text('Application proxy'), findsOneWidget);
    expect(find.text('Sample Browser'), findsOneWidget);
    await tester.tap(find.text('Sample Browser'));
    await tester.pumpAndSettle();
    expect(calls, [executable, 'http://127.0.0.1:17890']);
    expect(tester.takeException(), isNull);
  });
}
