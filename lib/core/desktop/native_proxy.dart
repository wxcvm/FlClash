import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

import 'native_core.dart';
import 'windows_ipv4_routes.dart';

/// A local HTTP-compatible listener that the OS proxy can safely point to.
/// This intentionally excludes SOCKS-only, wildcard-bound and authenticated
/// inbounds: FlClash's current system proxy integration cannot use them.
final class NativeHttpEndpoint {
  final int port;

  const NativeHttpEndpoint(this.port);
}

/// Do not translate the native configuration: only discover a single
/// explicitly loopback-bound HTTP or mixed inbound.
Future<NativeHttpEndpoint?> detectNativeHttpEndpoint(
  NativeCoreSpec spec,
) async {
  if (spec.kind == NativeCoreKind.concord) {
    try {
      final config = loadYaml(
        await File(spec.absoluteConfigPath).readAsString(),
      );
      if (config is! YamlMap ||
          config['allow-lan'] != false ||
          config['bind-address'] != '127.0.0.1' ||
          config['authentication'] != null ||
          config['listeners'] != null ||
          config['port'] != null) {
        return null;
      }
      final port = config['mixed-port'];
      return port is int && port > 0 && port <= 65535
          ? NativeHttpEndpoint(port)
          : null;
    } on Exception {
      return null;
    }
  }
  if (spec.kind == NativeCoreKind.hysteria2) {
    try {
      final config = loadYaml(
        await File(spec.absoluteConfigPath).readAsString(),
      );
      if (config is! YamlMap) return null;
      final http = config['http'];
      if (http is! YamlMap ||
          http['username'] != null ||
          http['password'] != null) {
        return null;
      }
      final listen = http['listen'];
      if (listen is! String) return null;
      final match = RegExp(r'^127\.0\.0\.1:([0-9]{1,5})$').firstMatch(listen);
      final port = int.tryParse(match?.group(1) ?? '');
      if (port != null && port >= 1 && port <= 65535) {
        return NativeHttpEndpoint(port);
      }
    } on Exception {
      return null;
    }
    return null;
  }
  final Object? json;
  try {
    json = jsonDecode(await File(spec.absoluteConfigPath).readAsString());
  } on FormatException {
    return null;
  }
  if (json is! Map) return null;
  final inbounds = json['inbounds'];
  if (inbounds is! List) return null;

  final matches = <NativeHttpEndpoint>[];
  for (final inbound in inbounds) {
    if (inbound is! Map || inbound['listen'] != '127.0.0.1') continue;
    final Object? port;
    switch (spec.kind) {
      case NativeCoreKind.singBox:
        if (inbound['type'] != 'mixed' && inbound['type'] != 'http') continue;
        if (inbound['users'] case final List users when users.isNotEmpty) {
          continue;
        }
        port = inbound['listen_port'];
      case NativeCoreKind.concord:
      case NativeCoreKind.hysteria2:
        continue;
      case NativeCoreKind.xray:
        if (inbound['protocol'] != 'http') continue;
        final settings = inbound['settings'];
        final accounts = settings is Map ? settings['accounts'] : null;
        if (accounts is List && accounts.isNotEmpty) {
          continue;
        }
        port = inbound['port'];
    }
    if (port is int && port >= 1 && port <= 65535) {
      matches.add(NativeHttpEndpoint(port));
    }
  }
  // Do not guess the intended OS proxy if several HTTP inbounds exist.
  return matches.length == 1 ? matches.single : null;
}

/// A single sing-box TUN inbound configured to route system traffic.
/// Detecting configuration is not proof that the OS has installed the route.
final class NativeTunConfiguration {
  final String? interfaceName;
  final String? dnsMode;
  final List<String> ipv4Addresses;
  final List<String> ipv6Addresses;

  const NativeTunConfiguration({
    this.interfaceName,
    this.dnsMode,
    this.ipv4Addresses = const [],
    this.ipv6Addresses = const [],
  });
}

Future<NativeTunConfiguration?> detectNativeTunConfiguration(
  NativeCoreSpec spec,
) async {
  // Xray-core has no equivalent built-in TUN inbound.
  if (spec.kind != NativeCoreKind.singBox) return null;
  final Object? json;
  try {
    json = jsonDecode(await File(spec.absoluteConfigPath).readAsString());
  } on FormatException {
    return null;
  }
  if (json is! Map || json['inbounds'] is! List) return null;
  final inbounds = json['inbounds'] as List;
  final routedTun = inbounds.where(
    (inbound) =>
        inbound is Map &&
        inbound['type'] == 'tun' &&
        inbound['auto_route'] == true,
  );
  if (routedTun.length != 1) return null;
  final inbound = routedTun.single as Map;
  final addresses = inbound['address'];
  final ipv4 = <String>{};
  final ipv6 = <String>{};
  if (addresses is List) {
    for (final value in addresses) {
      if (value is! String) continue;
      final address = InternetAddress.tryParse(value.split('/').first);
      if (address?.type == InternetAddressType.IPv4) {
        ipv4.add(address!.address);
      } else if (address?.type == InternetAddressType.IPv6) {
        ipv6.add(address!.address);
      }
    }
  }
  return NativeTunConfiguration(
    ipv4Addresses: List.unmodifiable(ipv4),
    ipv6Addresses: List.unmodifiable(ipv6),
    interfaceName: inbound['interface_name'] is String
        ? inbound['interface_name'] as String
        : null,
    dnsMode: inbound['dns_mode'] is String
        ? inbound['dns_mode'] as String
        : null,
  );
}

/// Check that the loopback port is free after Mihomo stops and before
/// starting the external core. Otherwise another process could satisfy the
/// readiness probe and receive system proxy traffic.
Future<bool> isNativeHttpPortAvailable(NativeHttpEndpoint endpoint) async {
  try {
    final listener = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      endpoint.port,
      shared: false,
    );
    await listener.close();
    return true;
  } on SocketException {
    return false;
  }
}

Future<bool> waitForNativeHttpEndpoint(
  NativeHttpEndpoint endpoint, {
  Duration timeout = const Duration(seconds: 8),
  Uri? probeUrl,
}) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < timeout) {
    final remaining = timeout - watch.elapsed;
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        endpoint.port,
        timeout: remaining < const Duration(milliseconds: 250)
            ? remaining
            : const Duration(milliseconds: 250),
      );
      socket.destroy();
    } on Exception {
      final left = timeout - watch.elapsed;
      if (left > Duration.zero) {
        await Future<void>.delayed(
          left < const Duration(milliseconds: 120)
              ? left
              : const Duration(milliseconds: 120),
        );
      }
      continue;
    }
    final budget = timeout - watch.elapsed;
    if (budget <= Duration.zero) return false;
    final targets = probeUrl == null
        ? [
            (
              Uri.https('www.gstatic.com', '/generate_204'),
              HttpStatus.noContent,
            ),
            (Uri.https('www.cloudflare.com', '/cdn-cgi/trace'), HttpStatus.ok),
          ]
        : [(probeUrl, HttpStatus.noContent)];
    final clients = <HttpClient>[];
    final ready = Completer<bool>();
    var pending = targets.length;
    Future<void> check(Uri target, int status) async {
      final client = HttpClient()
        ..connectionTimeout = budget
        ..findProxy = (_) => 'PROXY 127.0.0.1:${endpoint.port}';
      clients.add(client);
      var passed = false;
      try {
        final request = await client.getUrl(target);
        request.followRedirects = false;
        passed = (await request.close()).statusCode == status;
      } on Exception {
        passed = false;
      } finally {
        pending--;
        if (!ready.isCompleted && (passed || pending == 0)) {
          ready.complete(passed);
        }
      }
    }

    try {
      for (final (target, status) in targets) {
        unawaited(check(target, status));
      }
      if (await ready.future.timeout(budget, onTimeout: () => false)) {
        return true;
      }
    } finally {
      for (final client in clients) {
        client.close(force: true);
      }
    }
    final left = timeout - watch.elapsed;
    if (left > Duration.zero) {
      await Future<void>.delayed(
        left < const Duration(milliseconds: 120)
            ? left
            : const Duration(milliseconds: 120),
      );
    }
  }
  return false;
}

bool? windowsSnapshotHasNativeTun(
  Map<String, dynamic> snapshot,
  NativeTunConfiguration tun,
) {
  if (snapshot['state'] != 'observed' || snapshot['interfaces'] is! List)
    return null;
  final expected = {...tun.ipv4Addresses, ...tun.ipv6Addresses};
  if (expected.isEmpty) return null;
  for (final item in snapshot['interfaces'] as List) {
    if (item is! Map || item['up'] != true || item['addresses'] is! List)
      continue;
    if (tun.interfaceName != null && item['name'] != tun.interfaceName)
      continue;
    final actual = <String>{};
    for (final value in item['addresses'] as List) {
      if (value is String) {
        final address = InternetAddress.tryParse(value.split('/').first);
        if (address != null) actual.add(address.address);
      }
    }
    if (expected.every(actual.contains)) return true;
  }
  return false;
}

/// Verify the configured interface, using IPv4 routes only as a legacy fallback.
/// This does not prove default-route coverage, DNS, or remote connectivity.
Future<bool?> waitForWindowsNativeTun(
  NativeTunConfiguration tun, {
  Duration timeout = const Duration(seconds: 5),
  Future<Map<String, dynamic>> Function()? snapshot,
}) async {
  if (tun.ipv4Addresses.isEmpty &&
      (snapshot == null || tun.ipv6Addresses.isEmpty))
    return null;
  final watch = Stopwatch()..start();
  do {
    final remaining = timeout - watch.elapsed;
    if (remaining <= Duration.zero) break;
    try {
      final evidence = snapshot == null
          ? null
          : windowsSnapshotHasNativeTun(
              await snapshot().timeout(remaining),
              tun,
            );
      if (evidence == true) return true;
      if (evidence == null) {
        if (tun.ipv4Addresses.isEmpty) return null;
        final left = timeout - watch.elapsed;
        if (left <= Duration.zero) break;
        final result = await Process.run('route', [
          'print',
          '-4',
        ]).timeout(left);
        if (result.exitCode == 0 &&
            windowsHasNativeTunAddress(
              result.stdout.toString(),
              tun.ipv4Addresses,
            ))
          return true;
      }
    } on Exception {
      // An unavailable route query cannot establish readiness.
    }
    if (watch.elapsed < timeout) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
  } while (watch.elapsed < timeout);
  return false;
}
