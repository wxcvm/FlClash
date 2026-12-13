import 'dart:convert';
import 'dart:io';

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
  final output = File('${directory.path}/config.json');
  await output.writeAsString(
    recoveryGroup == null
        ? const JsonEncoder.withIndent('  ').convert(config)
        : buildNativeAutoRecovery(
            jsonEncode(config),
            selectorTag: recoveryGroup,
          ).json,
    flush: true,
  );
  return output;
}
