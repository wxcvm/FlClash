import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

import '../../lib/core/clash_native_conversion.dart';

Map<String, dynamic> buildCodexEgress(
  List<dynamic> proxies,
  int listenPort,
  int mihomoPort,
) {
  if (listenPort == mihomoPort ||
      [listenPort, mihomoPort].any((port) => port < 1024 || port > 65535)) {
    throw const FormatException('Expected two distinct nonprivileged ports');
  }
  final native = <Map<String, dynamic>>[];
  final seen = <Object>{};
  for (final entry in proxies) {
    if (entry is! Map ||
        !const ['vless', 'hysteria2'].contains(entry['type'])) {
      continue;
    }
    try {
      final node = convertClashOutbound(Map<String, dynamic>.from(entry));
      if (!seen.add((node['type'], node['server']))) continue;
      native.add({
        ...node,
        'tag': 'native-${node['type']}-${native.length + 1}',
      });
    } on FormatException {
      // Do not weaken TLS, drop mandatory transport fields, or log credentials.
      continue;
    }
    if (native.length == 6) break;
  }
  if (native.isEmpty) {
    throw const FormatException('No supported independent proxy outbounds');
  }
  return {
    'log': {'level': 'warn', 'timestamp': true},
    'dns': {
      'servers': [
        {'type': 'local', 'tag': 'local-bootstrap'},
      ],
    },
    'inbounds': [
      {
        'type': 'http',
        'tag': 'codex-local',
        'listen': '127.0.0.1',
        'listen_port': listenPort,
      },
    ],
    'outbounds': [
      {
        'type': 'urltest',
        'tag': 'codex-healthy',
        'outbounds': ['mihomo', for (final node in native) node['tag']],
        'url': 'https://chatgpt.com/',
        'interval': '15s',
        'tolerance': 120,
        'idle_timeout': '30m',
        'interrupt_exist_connections': false,
      },
      {
        'type': 'http',
        'tag': 'mihomo',
        'server': '127.0.0.1',
        'server_port': mihomoPort,
      },
      ...native,
    ],
    'route': {
      'default_domain_resolver': 'local-bootstrap',
      'final': 'codex-healthy',
    },
  };
}

Future<void> main(List<String> args) async {
  if (args.length != 4) {
    stderr.writeln(
      'Usage: dart tool/windows/codex_egress_config.dart '
      'CLASH_YAML OUTPUT_JSON LISTEN_PORT MIHOMO_PORT',
    );
    exitCode = 64;
    return;
  }
  try {
    final source = File(args[0]);
    final output = File(args[1]);
    if (await output.exists() || source.absolute.path == output.absolute.path) {
      throw const FormatException('Output must be a new private file');
    }
    final profile = loadYaml(await source.readAsString());
    final proxies = profile is Map ? profile['proxies'] : null;
    if (proxies is! List) throw const FormatException('Missing inline proxies');
    final config = buildCodexEgress(
      proxies,
      int.parse(args[2]),
      int.parse(args[3]),
    );
    await output.writeAsString(
      const JsonEncoder.withIndent('  ').convert(config),
    );
    stdout.writeln(
      'Prepared ${(config['outbounds'] as List).length - 2} '
      'independent outbounds',
    );
  } on Exception {
    stderr.writeln('Failed to prepare the loopback-only Codex routing config.');
    exitCode = 1;
  }
}
