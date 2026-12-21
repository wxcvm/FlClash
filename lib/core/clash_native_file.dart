import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:yaml/yaml.dart';

import 'clash_native_conversion.dart';
import 'native_auto_recovery.dart';

List<Map<String, dynamic>> nativeSubscriptionInbounds({
  required bool tun,
  required bool ipv6,
  int? mixedPort,
}) => [
  if (tun)
    {
      'type': 'tun',
      'tag': 'tun-in',
      'address': ['172.19.0.1/30', if (ipv6) 'fdfe:dcba:9876::1/126'],
      'auto_route': true,
      'strict_route': true,
    },
  if (mixedPort != null)
    {
      'type': 'mixed',
      'tag': 'mixed-in',
      'listen': '127.0.0.1',
      'listen_port': mixedPort,
    },
];

/// Writes a separate candidate; the source subscription is never modified.
Future<File> createClashNativeCandidate(
  File source,
  Directory directory, {
  required List<Map<String, dynamic>> inbounds,
}) async {
  return createClashNativeCandidateFromYaml(
    await source.readAsString(),
    directory,
    inbounds: inbounds,
  );
}

Future<File> createClashNativeCandidateFromYaml(
  String yaml,
  Directory directory, {
  required List<Map<String, dynamic>> inbounds,
  Map<String, String> selected = const {},
  String? recoveryGroup,
}) async {
  final encoded = await Isolate.run(
    () => _convert(yaml, inbounds, selected, recoveryGroup),
  );
  return File(
    '${directory.path}/config.json',
  ).writeAsString(encoded, flush: true);
}

String _convert(
  String yaml,
  List<Map<String, dynamic>> inbounds,
  Map<String, String> selected,
  String? recoveryGroup,
) {
  final decoded = loadYaml(yaml);
  if (decoded is! Map) {
    throw const FormatException('Expected a Clash configuration');
  }
  final config = buildClashNativeConfig(
    Map<String, dynamic>.from(decoded),
    inbounds: inbounds,
    selected: selected,
  );
  if (inbounds.any((inbound) => inbound['type'] == 'mixed') &&
      inbounds.any((inbound) => inbound['auto_route'] == true)) {
    (config['route'] as Map<String, dynamic>)['auto_detect_interface'] = true;
  }
  return recoveryGroup == null
      ? jsonEncode(config)
      : buildNativeAutoRecovery(
          jsonEncode(config),
          selectorTag: recoveryGroup,
        ).json;
}

typedef NativeNodePlan = ({
  String json,
  int imported,
  int skipped,
  String first,
});

Future<NativeNodePlan> prepareNativeNodes(String yaml, {required bool ipv6}) =>
    Isolate.run(() => planNativeNodes(yaml, ipv6: ipv6));

NativeNodePlan planNativeNodes(String yaml, {required bool ipv6}) {
  final profile = loadYaml(yaml);
  if (profile is! Map || profile['proxies'] is! List) {
    throw const FormatException('订阅没有静态节点');
  }
  final source = profile['proxies'] as List;
  final names = <String>{};
  final outbounds = <Map<String, dynamic>>[];
  for (final node in source) {
    if (node is! Map) continue;
    try {
      final outbound = convertClashOutbound(Map<String, dynamic>.from(node));
      if (names.add(outbound['tag'] as String)) outbounds.add(outbound);
    } on FormatException {
      continue;
    }
  }
  if (names.isEmpty) throw const FormatException('没有可转换的静态节点');
  var selector = 'FlClash';
  while (names.contains(selector)) {
    selector += '+';
  }
  final config = {
    'inbounds': nativeSubscriptionInbounds(tun: true, ipv6: ipv6),
    'outbounds': [
      {
        'type': 'selector',
        'tag': selector,
        'outbounds': names.toList(),
        'default': names.first,
      },
      ...outbounds,
    ],
    'dns': {
      'servers': [
        {'type': 'local', 'tag': 'resolver'},
      ],
      'final': 'resolver',
    },
    'route': {
      'auto_detect_interface': true,
      'default_domain_resolver': 'resolver',
      'rules': [
        {'action': 'sniff'},
        {'protocol': 'dns', 'action': 'hijack-dns'},
      ],
      'final': selector,
    },
  };
  return (
    json: jsonEncode(config),
    imported: names.length,
    skipped: source.length - names.length,
    first: names.first,
  );
}

/// Give Concord a separate home and a loopback-only entry. Do not inherit
/// Mihomo's controller, TUN, DNS listener or service credentials.
Future<File> createConcordCandidate(
  String yaml,
  Directory directory,
  int port, {
  Map<String, String>? androidSelection,
  bool tailscale = false,
  int? profileId,
  bool includeMitm = false,
}) async {
  final contents = await Isolate.run(() {
    final source = loadYaml(yaml);
    if (source is! YamlMap || port < 1 || port > 65535) {
      throw const FormatException('Invalid Concord profile or port');
    }
    if (source['proxies'] is! List && source['proxy-providers'] is! Map) {
      throw const FormatException(
        'Concord requires proxies or proxy-providers',
      );
    }
    final dns = source['dns'];
    return jsonEncode({
      for (final key in [
        'mode',
        'ipv6',
        'log-level',
        'unified-delay',
        'tcp-concurrent',
        'hosts',
        'proxies',
        'proxy-groups',
        'proxy-providers',
        'rule-providers',
        'rules',
        'sub-rules',
        'sniffer',
        'geodata-mode',
        'geox-url',
      ])
        if (source.containsKey(key)) key: source[key],
      if (dns is Map) 'dns': {...dns}..remove('listen'),
      if (includeMitm && source['mitm'] is Map) 'mitm': source['mitm'],
      if (androidSelection != null && profileId != null)
        'flclash-profile': profileId,
      if (tailscale)
        'mesh': {
          'tailscale': {
            'enable': true,
            'ephemeral': false,
            'accept-routes': false,
            'exit-node-allow-lan-access': false,
          },
        },
      if (androidSelection != null) 'flclash-selection': androidSelection,
      'mixed-port': port,
      'allow-lan': false,
      'bind-address': '127.0.0.1',
    });
  });
  return File(
    '${directory.path}/subscription.yaml',
  ).writeAsString(contents, flush: true);
}
