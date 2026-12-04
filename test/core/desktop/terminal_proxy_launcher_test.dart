import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/core/desktop/terminal_proxy_launcher.dart';
import 'package:flutter_test/flutter_test.dart';

const _environment = {
  'SystemRoot': r'C:\Windows',
  'ProgramFiles': r'C:\Program Files',
  'USERPROFILE': r'C:\Users\demo user',
  'PATH': r'.;relative\dir;D:\Portable Shell',
};

const _windowsPowerShell =
    r'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe';

String _decodeScript(String argument) {
  final bytes = base64Decode(argument);
  return String.fromCharCodes([
    for (var i = 0; i < bytes.length; i += 2) bytes[i] | bytes[i + 1] << 8,
  ]);
}

void main() {
  test(
    'uses the installed PowerShell 7 and isolates the proxy environment',
    () async {
      final launcher = TerminalProxyLauncher(
        environment: () => _environment,
        isElevated: () => false,
        fileExists: (file) async =>
            file == r'C:\Program Files\PowerShell\7\pwsh.exe',
        portListening: (port) async => port == 17890,
        start: (file, args, env, directory) async {
          expect(file, r'C:\Program Files\PowerShell\7\pwsh.exe');
          expect(args, ['-NoLogo']);
          expect(directory, r'C:\Users\demo user');
          expect(env, {
            'HTTP_PROXY': 'http://127.0.0.1:17890',
            'HTTPS_PROXY': 'http://127.0.0.1:17890',
            'ALL_PROXY': 'http://127.0.0.1:17890',
            'NO_PROXY': 'localhost,127.0.0.1,::1',
          });
          expect(_environment, isNot(contains('HTTP_PROXY')));
        },
      );
      expect(
        await launcher.launch(
          ProxyTerminal.powershell,
          port: 17890,
          isCurrent: () => true,
        ),
        TerminalProxyLaunchResult.requested,
      );
    },
  );

  test(
    'searches absolute PATH entries only and reports missing PowerShell 7',
    () async {
      final checked = <String>[];
      final launcher = TerminalProxyLauncher(
        environment: () => _environment,
        isElevated: () => false,
        fileExists: (file) async {
          checked.add(file);
          return false;
        },
        portListening: (_) async => fail('probed without an executable'),
        start: (_, _, _, _) async => fail('launched a substitute'),
      );
      expect(
        await launcher.launch(
          ProxyTerminal.powershell,
          port: 7890,
          isCurrent: () => true,
        ),
        TerminalProxyLaunchResult.notInstalled,
      );
      expect(checked, [
        r'C:\Program Files\PowerShell\7\pwsh.exe',
        r'D:\Portable Shell\pwsh.exe',
      ]);
    },
  );

  test(
    'CMD uses the Windows binary and disables AutoRun for this process',
    () async {
      final launcher = TerminalProxyLauncher(
        environment: () => {..._environment, 'ComSpec': r'C:\Ignored\shim.exe'},
        isElevated: () => false,
        fileExists: (file) async => file == r'C:\Windows\System32\cmd.exe',
        portListening: (_) async => true,
        start: (file, args, env, _) async {
          expect(file, r'C:\Windows\System32\cmd.exe');
          expect(args, ['/D']);
          expect(env['HTTPS_PROXY'], 'http://127.0.0.1:7890');
        },
      );
      expect(
        await launcher.launch(
          ProxyTerminal.commandPrompt,
          port: 7890,
          isCurrent: () => true,
        ),
        TerminalProxyLaunchResult.requested,
      );
    },
  );

  test('rejects elevated launches before resolving an executable', () async {
    final launcher = TerminalProxyLauncher(
      environment: () => fail('read Windows paths from an elevated launcher'),
      isElevated: () => true,
    );
    expect(
      await launcher.launch(
        ProxyTerminal.commandPrompt,
        port: 7890,
        isCurrent: () => true,
      ),
      TerminalProxyLaunchResult.standardUserRequired,
    );
  });

  test(
    'rejects a disabled or unreachable mixed port and superseded settings',
    () async {
      for (final (port, listening, superseded) in [
        (0, true, false),
        (65536, true, false),
        (7890, false, false),
        (7890, true, true),
      ]) {
        var current = true;
        final launcher = TerminalProxyLauncher(
          environment: () {
            expect(port, inInclusiveRange(1, 65535));
            return _environment;
          },
          isElevated: () => false,
          fileExists: (_) async => true,
          portListening: (_) async {
            current = !superseded;
            return listening;
          },
          start: (_, _, _, _) async => fail('started without valid settings'),
        );
        expect(
          await launcher.launch(
            ProxyTerminal.commandPrompt,
            port: port,
            isCurrent: () => current,
          ),
          TerminalProxyLaunchResult.unavailable,
        );
      }
    },
  );

  test('reports Windows launch failure', () async {
    final launcher = TerminalProxyLauncher(
      environment: () => _environment,
      isElevated: () => false,
      fileExists: (_) async => true,
      portListening: (_) async => true,
      start: (file, args, _, _) async => throw ProcessException(file, args),
    );
    expect(
      await launcher.launch(
        ProxyTerminal.commandPrompt,
        port: 7890,
        isCurrent: () => true,
      ),
      TerminalProxyLaunchResult.failed,
    );
  });

  test(
    'PowerShell 5.1 receives a session-only WebRequest proxy bootstrap',
    () async {
      final launcher = TerminalProxyLauncher(
        environment: () => _environment,
        isElevated: () => false,
        fileExists: (file) async => file == _windowsPowerShell,
        portListening: (_) async => true,
        start: (file, args, env, _) async {
          expect(file, _windowsPowerShell);
          expect(args.take(3), ['-NoLogo', '-NoExit', '-EncodedCommand']);
          expect(
            _decodeScript(args.last),
            contains('[System.Net.WebRequest]::DefaultWebProxy'),
          );
          expect(_decodeScript(args.last), contains(r'$env:HTTP_PROXY'));
          expect(env['NO_PROXY'], 'localhost,127.0.0.1,::1');
        },
      );
      expect(
        await launcher.launch(
          ProxyTerminal.windowsPowerShell,
          port: 7890,
          isCurrent: () => true,
        ),
        TerminalProxyLaunchResult.requested,
      );
    },
  );

  test(
    'Windows PowerShell built-in web commands reach a local proxy',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <String>[];
      server.listen((request) {
        requests.add(request.uri.path);
        request.response
          ..headers.contentType = ContentType.text
          ..write('proxy fixture')
          ..close();
      });
      final launcher = TerminalProxyLauncher(
        isElevated: () => false,
        start: (file, args, env, directory) async {
          final script =
              _decodeScript(args.last) +
              r'''
$ErrorActionPreference = 'Stop'
$web = Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 -Uri 'http://terminal-proxy.invalid/web'
$rest = Invoke-RestMethod -UseBasicParsing -TimeoutSec 5 -Uri 'http://terminal-proxy.invalid/rest'
if ($web.Content -ne 'proxy fixture' -or $rest -ne 'proxy fixture') { exit 1 }
''';
          final encoded = base64Encode([
            for (final unit in script.codeUnits) ...[unit & 0xff, unit >> 8],
          ]);
          final result = await Process.run(
            file,
            ['-NoProfile', '-NonInteractive', '-EncodedCommand', encoded],
            environment: env,
            workingDirectory: directory,
          );
          expect(result.exitCode, 0, reason: result.stderr.toString());
        },
      );
      expect(
        await launcher.launch(
          ProxyTerminal.windowsPowerShell,
          port: server.port,
          isCurrent: () => true,
        ),
        TerminalProxyLaunchResult.requested,
      );
      expect(requests, ['/web', '/rest']);
    },
    skip: !Platform.isWindows,
  );
}
