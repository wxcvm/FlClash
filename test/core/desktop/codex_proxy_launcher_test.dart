import 'dart:io';

import 'package:fl_clash/core/desktop/codex_proxy_launcher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const root = r'C:\Users\demo\AppData\Local';
  const alias =
      r'C:\Users\demo\AppData\Local\Microsoft\WindowsApps\chatgpt-desktop.exe';

  const roaming = r'C:\Users\demo user\AppData\Roaming';

  test('proxies Chromium, CLI and Node WebSockets in one profile', () async {
    final launch = CodexProxyLauncher(
      isElevated: () => false,
      localAppData: () => root,
      roamingAppData: () => roaming,
      fileExists: (file) async => file == alias,
      appRunning: () async => false,
      portListening: (port) async => port == 17890,
      start: (file, args, env) async {
        expect(file, alias);
        expect(args, [
          '--proxy-server=http://127.0.0.1:17890',
          '--proxy-bypass-list=localhost;127.0.0.1;[::1]',
          r'--user-data-dir=C:\Users\demo user\AppData\Roaming\Codex\web\Codex',
        ]);
        expect(env, {
          'HTTP_PROXY': 'http://127.0.0.1:17890',
          'HTTPS_PROXY': 'http://127.0.0.1:17890',
          'ALL_PROXY': 'http://127.0.0.1:17890',
          'NO_PROXY': 'localhost,127.0.0.1,::1',
          'NODE_USE_ENV_PROXY': '1',
        });
      },
    );
    expect(
      await launch.launch(port: 17890, isCurrent: () => true),
      CodexProxyLaunchResult.requested,
    );
  });

  test('leaves a previously opened instance alone', () async {
    final launch = CodexProxyLauncher(
      isElevated: () => false,
      localAppData: () => root,
      roamingAppData: () => roaming,
      fileExists: (_) async => true,
      appRunning: () async => true,
      portListening: (_) async => fail('probed after finding Codex'),
      start: (_, _, _) async => fail('started another instance'),
    );
    expect(
      await launch.launch(port: 7890, isCurrent: () => true),
      CodexProxyLaunchResult.alreadyRunning,
    );
  });

  test('reports a missing Windows app execution alias', () async {
    final launch = CodexProxyLauncher(
      isElevated: () => false,
      localAppData: () => root,
      roamingAppData: () => roaming,
      fileExists: (_) async => false,
      appRunning: () async => fail('enumerated processes with no alias'),
    );
    expect(
      await launch.launch(port: 7890, isCurrent: () => true),
      CodexProxyLaunchResult.aliasMissing,
    );
  });

  test(
    'does not activate the packaged app from an elevated launcher',
    () async {
      final launch = CodexProxyLauncher(
        localAppData: () => root,
        roamingAppData: () => roaming,
        isElevated: () => true,
        fileExists: (_) async => fail('checked the alias after elevation veto'),
        start: (_, _, _) async => fail('started Codex elevated'),
      );
      expect(
        await launch.launch(port: 7890, isCurrent: () => true),
        CodexProxyLaunchResult.standardUserRequired,
      );
    },
  );

  test(
    'a disabled mixed port does not touch the Windows process list',
    () async {
      final launch = CodexProxyLauncher(
        isElevated: () => false,
        localAppData: () => fail('looked up alias for a disabled listener'),
      );
      expect(
        await launch.launch(port: 0, isCurrent: () => true),
        CodexProxyLaunchResult.unavailable,
      );
    },
  );

  test(
    'does not fall back to the alias profile without absolute roaming data',
    () async {
      for (final roaming in <String?>[null, r'profile\Roaming']) {
        final launch = CodexProxyLauncher(
          isElevated: () => false,
          localAppData: () => root,
          roamingAppData: () => roaming,
          fileExists: (_) async => true,
          appRunning: () async => false,
          portListening: (_) async => fail('probed without a shared profile'),
          start: (_, _, _) async => fail('started in the wrong profile'),
        );
        expect(
          await launch.launch(port: 7890, isCurrent: () => true),
          CodexProxyLaunchResult.failed,
        );
      }
    },
  );

  test('does not launch when the mixed port is unreachable', () async {
    final launch = CodexProxyLauncher(
      isElevated: () => false,
      localAppData: () => root,
      roamingAppData: () => roaming,
      fileExists: (_) async => true,
      appRunning: () async => false,
      portListening: (_) async => false,
      start: (_, _, _) async => fail('started without a listener'),
    );
    expect(
      await launch.launch(port: 7890, isCurrent: () => true),
      CodexProxyLaunchResult.unavailable,
    );
  });

  test(
    'does not launch with settings superseded during the preflight',
    () async {
      var ready = true;
      final launch = CodexProxyLauncher(
        isElevated: () => false,
        localAppData: () => root,
        roamingAppData: () => roaming,
        fileExists: (_) async => true,
        appRunning: () async => false,
        portListening: (_) async {
          ready = false;
          return true;
        },
        start: (_, _, _) async => fail('started with stale proxy settings'),
      );
      expect(
        await launch.launch(port: 7890, isCurrent: () => ready),
        CodexProxyLaunchResult.unavailable,
      );
    },
  );

  test(
    'reports a failed Windows launch instead of connection success',
    () async {
      final launch = CodexProxyLauncher(
        isElevated: () => false,
        localAppData: () => root,
        roamingAppData: () => roaming,
        fileExists: (_) async => true,
        appRunning: () async => false,
        portListening: (_) async => true,
        start: (file, args, _) async => throw ProcessException(file, args),
      );
      expect(
        await launch.launch(port: 7890, isCurrent: () => true),
        CodexProxyLaunchResult.failed,
      );
    },
  );
}
