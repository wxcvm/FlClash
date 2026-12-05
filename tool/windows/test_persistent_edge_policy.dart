import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/core/desktop/persistent_edge_proxy.dart';
import 'package:path/path.dart' as path;

Future<void> main() async {
  final env = Platform.environment;
  if (!Platform.isWindows ||
      env['GITHUB_ACTIONS'] != 'true' ||
      env['RUNNER_ENVIRONMENT'] != 'github-hosted') {
    throw StateError(
      'This test writes browser policy on a disposable hosted VM only',
    );
  }
  final browser = _findEdge(env);
  final temp = await Directory.systemTemp.createTemp('flclash-edge-policy-');
  final registry = WindowsEdgeProxyRegistry(
    startupKey: 'Software\\FlClashTests\\${path.basename(temp.path)}',
  );
  final journal = File(path.join(temp.path, 'intent.json'));
  final controller = PersistentEdgeProxy(registry, () async => journal);
  if (await controller.status() != EdgeProxyStatus.off) {
    throw StateError('Existing Edge proxy policy; refusing to run');
  }
  final token = 'edge-policy-${temp.path.hashCode.abs()}';
  final target = Uri.parse('http://$token.invalid/check');
  final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var received = 0;
  proxy.listen((request) {
    if (request.method == 'GET' &&
        request.uri.path == target.path &&
        request.headers.value(HttpHeaders.hostHeader) == target.host) {
      received++;
      request.response.headers.contentType = ContentType.html;
      request.response.write(
        '<!doctype html><html><body>via-$token</body></html>',
      );
    } else {
      request.response.statusCode = HttpStatus.badGateway;
    }
    request.response.close();
  });

  try {
    // Only the browser policy uses the real key; this fixture never creates a
    // real logon action. Edge is launched without any proxy command-line flags.
    await controller.enable(proxy.port, 'Hosted fixture only');
    if (await controller.status() != EdgeProxyStatus.on) {
      throw StateError('Native policy did not read back as configured');
    }
    final enabled = await _browse(
      browser,
      Directory(path.join(temp.path, 'enabled')),
      target,
    );
    if (enabled.exitCode != 0 ||
        received == 0 ||
        !enabled.dom.contains('via-$token')) {
      stderr.writeln(enabled.diagnostics);
      throw StateError(
        'Edge did not reach the loopback proxy by native policy',
      );
    }
    stdout.writeln(
      'Configured: Edge requested the reserved .invalid host through the proxy.',
    );

    await controller.disable();
    if (await controller.status() != EdgeProxyStatus.off) {
      throw StateError('Edge policy did not roll back');
    }
    final before = received;
    final removed = await _browse(
      browser,
      Directory(path.join(temp.path, 'removed')),
      target,
    );
    if (received != before || removed.dom.contains('via-$token')) {
      throw StateError('Edge still used the removed policy');
    }
    stdout.writeln(
      'Removed: Edge no longer requests the host through the proxy.',
    );
  } finally {
    try {
      await controller.disable();
    } finally {
      await proxy.close(force: true);
    }
  }
}

String _findEdge(Map<String, String> env) {
  for (final root in [env['ProgramFiles(x86)'], env['ProgramFiles']]) {
    if (root == null) continue;
    final binary = path.join(
      root,
      'Microsoft',
      'Edge',
      'Application',
      'msedge.exe',
    );
    if (File(binary).existsSync()) return binary;
  }
  throw StateError('Microsoft Edge is missing from the hosted image');
}

Future<({int exitCode, String dom, String diagnostics})> _browse(
  String executable,
  Directory profile,
  Uri target,
) async {
  final process = await Process.start(executable, [
    '--headless=new',
    '--no-first-run',
    '--disable-background-networking',
    '--disable-extensions',
    '--disable-features=HttpsUpgrades',
    '--user-data-dir=${profile.path}',
    '--timeout=12000',
    '--dump-dom',
    target.toString(),
  ]);
  final dom = process.stdout.transform(utf8.decoder).join();
  final diagnostics = process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  try {
    final code = await process.exitCode.timeout(const Duration(seconds: 45));
    return (
      exitCode: code,
      dom: await dom.timeout(const Duration(seconds: 5)),
      diagnostics: await diagnostics.timeout(const Duration(seconds: 5)),
    );
  } on TimeoutException {
    process.kill();
    rethrow;
  }
}
