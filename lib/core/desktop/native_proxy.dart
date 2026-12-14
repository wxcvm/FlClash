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
  final List<_RouteSpan>? _requiredRoutes;

  const NativeTunConfiguration({
    this.interfaceName,
    this.dnsMode,
    this.ipv4Addresses = const [],
    this.ipv6Addresses = const [],
  }) : _requiredRoutes = null;

  NativeTunConfiguration._parsed({
    required this.interfaceName,
    required this.dnsMode,
    required this.ipv4Addresses,
    required this.ipv6Addresses,
    required List<_RouteSpan>? targets,
  }) : _requiredRoutes = targets;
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
  final raw = inbound['address'];
  final addresses = raw is String ? [raw] : raw;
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
  return NativeTunConfiguration._parsed(
    targets: _staticTunRoutes(inbound, ipv4.isNotEmpty, ipv6.isNotEmpty),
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

// dart:io reports both an early EOF and a rejected CONNECT as HttpException.
bool _droppedBeforeResponse(Exception error) =>
    error is SocketException ||
    (error is HttpException &&
        (error.message.startsWith('Connection closed before ') ||
            error.message == 'Socket closed before request was sent'));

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
    if (watch.elapsed >= timeout) return false;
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
    Future<bool> probe(Uri target, int status) async {
      const pause = Duration(milliseconds: 120);
      for (var attempt = 0; attempt < 2 && !ready.isCompleted; attempt++) {
        final left = timeout - watch.elapsed;
        if (left <= Duration.zero) return false;
        final client = HttpClient()
          ..connectionTimeout = left
          ..findProxy = (_) => 'PROXY 127.0.0.1:${endpoint.port}';
        clients.add(client);
        try {
          final request = await client.getUrl(target);
          if (ready.isCompleted || watch.elapsed >= timeout) return false;
          request.followRedirects = false;
          return (await request.close()).statusCode == status;
        } on Exception catch (error) {
          // A listener can accept TCP before its HTTP handler is ready.
          if (attempt != 0 ||
              ready.isCompleted ||
              !_droppedBeforeResponse(error) ||
              timeout - watch.elapsed <= pause) {
            return false;
          }
        } finally {
          if (clients.remove(client)) client.close(force: true);
        }
        await Future<void>.delayed(pause);
      }
      return false;
    }

    Future<void> check(Uri target, int status) async {
      final passed = await probe(target, status);
      pending--;
      if (!ready.isCompleted && (passed || pending == 0)) {
        ready.complete(passed);
      }
    }

    try {
      for (final (target, status) in targets) {
        unawaited(check(target, status));
      }
      final budget = timeout - watch.elapsed;
      if (budget <= Duration.zero) return false;
      return await ready.future.timeout(budget, onTimeout: () => false) &&
          watch.elapsed < timeout;
    } finally {
      if (!ready.isCompleted) ready.complete(false);
      for (final client in clients) {
        client.close(force: true);
      }
      clients.clear();
    }
  }
  return false;
}

// Half-open integer intervals let us compare arbitrary splits exactly, including
// a single missing IPv6 host. Keep the two address spaces disjoint.
typedef _RouteSpan = ({BigInt start, BigInt end});
final _v6Base = BigInt.one << 128;
final _width = RegExp(r'^[0-9]{1,3}$');

_RouteSpan? _routeSpan(Object? value) {
  if (value is! String || value.contains('%')) return null;
  final parts = value.split('/');
  if (parts.length != 2 || !_width.hasMatch(parts.last)) return null;
  final address = InternetAddress.tryParse(parts.first);
  if (address == null) return null;
  final bytes = address.rawAddress;
  final hostBits = bytes.length * 8 - int.parse(parts.last);
  if (hostBits < 0) return null;
  var number = BigInt.zero;
  for (final byte in bytes) {
    number = (number << 8) | BigInt.from(byte);
  }
  if (bytes.length == 16) number += _v6Base;
  final start = (number >> hostBits) << hostBits;
  return (start: start, end: start + (BigInt.one << hostBits));
}

// Merge before subtracting so duplicate, overlapping and out-of-order rows
// cannot conceal a hole or require the identical CIDR representation.
List<_RouteSpan> _mergedRoutes(List<_RouteSpan> rows) {
  rows.sort((a, b) => a.start.compareTo(b.start));
  final result = <_RouteSpan>[];
  for (final row in rows) {
    if (result.isEmpty || result.last.end < row.start) {
      result.add(row);
    } else if (result.last.end < row.end) {
      result.last = (start: result.last.start, end: row.end);
    }
  }
  return result;
}

List<_RouteSpan> _withoutRoutes(
  List<_RouteSpan> wanted,
  List<_RouteSpan> covered,
) {
  final missing = <_RouteSpan>[];
  var i = 0;
  for (final target in wanted) {
    var cursor = target.start;
    while (i < covered.length && covered[i].start < target.end) {
      final row = covered[i];
      if (row.start > cursor) missing.add((start: cursor, end: row.start));
      if (row.end > cursor) cursor = row.end;
      if (cursor >= target.end) break;
      i++;
    }
    if (cursor < target.end) missing.add((start: cursor, end: target.end));
  }
  return missing;
}

// sing-box delegates each configured family separately to sing-tun. On
// Windows its auto-route range is that family's static list (or its default)
// minus exclusions. Runtime rule sets and older schemas are not reconstructible
// here; retain the interface-only route check rather than inventing a policy.
List<_RouteSpan>? _staticTunRoutes(Map inbound, bool v4, bool v6) {
  for (final key in [
    'route_address_set',
    'route_exclude_address_set',
    'inet4_route_address',
    'inet6_route_address',
    'inet4_route_exclude_address',
    'inet6_route_exclude_address',
  ]) {
    final source = inbound[key];
    if (source != null && (source is! List || source.isNotEmpty)) return null;
  }
  final include = <_RouteSpan>[];
  final exclude = <_RouteSpan>[];
  for (final key in ['route_address', 'route_exclude_address']) {
    final value = inbound[key];
    if (value == null) continue;
    for (final raw in value is List ? value : [value]) {
      final span = _routeSpan(raw);
      if (span == null) return null;
      if (span.start < _v6Base ? v4 : v6) {
        (key == 'route_address' ? include : exclude).add(span);
      }
    }
  }
  if (v4 && !include.any((s) => s.start < _v6Base)) {
    include.add((start: BigInt.zero, end: BigInt.one << 32));
  }
  if (v6 && !include.any((s) => s.start >= _v6Base)) {
    include.add((start: _v6Base, end: _v6Base << 1));
  }
  return _withoutRoutes(_mergedRoutes(include), _mergedRoutes(exclude));
}

// Check installed prefixes, not the OS's winning next hop or reachability.
bool _hasNativeTunRoutes(
  Object? routes,
  Object? index,
  NativeTunConfiguration tun,
) {
  if (routes is! List || index is! int || index <= 0) return false;
  final required = tun._requiredRoutes;
  final installed = <_RouteSpan>[];
  var hasV4 = tun.ipv4Addresses.isEmpty;
  var hasV6 = tun.ipv6Addresses.isEmpty;
  for (final route in routes) {
    if (route is! Map ||
        route['interface-index'] is! int ||
        route['interface-index'] != index) {
      continue;
    }
    final span = _routeSpan(route['prefix']);
    if (span == null) continue;
    if (required != null) {
      installed.add(span);
    } else {
      if (span.start < _v6Base) {
        hasV4 = true;
      } else {
        hasV6 = true;
      }
      if (hasV4 && hasV6) return true;
    }
  }
  return required != null &&
      _withoutRoutes(required, _mergedRoutes(installed)).isEmpty;
}

// InternetAddress.address preserves the input spelling. Go snapshots may
// compress or lowercase the same IPv6 address; keep zone IDs distinct.
String? _tunAddressKey(String value) {
  final address = InternetAddress.tryParse(value);
  if (address == null) return null;
  if (address.type == InternetAddressType.IPv4 || value.contains('%')) {
    return address.address;
  }
  return InternetAddress.fromRawAddress(address.rawAddress).address;
}

bool? windowsSnapshotHasNativeTun(
  Map<String, dynamic> snapshot,
  NativeTunConfiguration tun,
) {
  if (snapshot['state'] != 'observed' || snapshot['interfaces'] is! List) {
    return null;
  }
  final expected = {
    ...tun.ipv4Addresses,
    ...tun.ipv6Addresses,
  }.map(_tunAddressKey).toSet();
  if (expected.isEmpty) return null;
  if (expected.contains(null)) return false;
  for (final item in snapshot['interfaces'] as List) {
    if (item is! Map || item['up'] != true || item['addresses'] is! List) {
      continue;
    }
    if (tun.interfaceName != null && item['name'] != tun.interfaceName) {
      continue;
    }
    final actual = <String>{};
    for (final value in item['addresses'] as List) {
      if (value is String) {
        final address = _tunAddressKey(value.split('/').first);
        if (address != null) actual.add(address);
      }
    }
    if (!expected.every(actual.contains)) continue;
    // There is no positive route to verify if every target was excluded.
    if (tun._requiredRoutes?.isEmpty == true) return null;
    // Preserve interface-only legacy snapshots, but never ignore an
    // explicitly empty or malformed route table from a current core.
    if (!snapshot.containsKey('routes') ||
        _hasNativeTunRoutes(snapshot['routes'], item['index'], tun)) {
      return true;
    }
  }
  return false;
}

/// Verify the configured interface, using IPv4 routes only as a legacy fallback.
/// Installed route ranges do not establish path selection, DNS or reachability.
Future<bool?> waitForWindowsNativeTun(
  NativeTunConfiguration tun, {
  Duration timeout = const Duration(seconds: 5),
  Future<Map<String, dynamic>> Function()? snapshot,
}) async {
  if (tun.ipv4Addresses.isEmpty &&
      (snapshot == null || tun.ipv6Addresses.isEmpty)) {
    return null;
  }
  final watch = Stopwatch()..start();
  var requireFreshSnapshot = false;
  var requireRoutes = false;
  do {
    final remaining = timeout - watch.elapsed;
    if (remaining <= Duration.zero) break;
    try {
      final data = snapshot == null
          ? null
          : await snapshot().timeout(remaining);
      final evidence = data == null
          ? null
          : windowsSnapshotHasNativeTun(data, tun);
      final hasRoutes = data?.containsKey('routes') ?? false;
      if (evidence == null && tun._requiredRoutes?.isEmpty == true) {
        // No configured destination: never promote an on-link route via
        // route print, but still wait for a known missing adapter to appear.
        if (data?['state'] == 'observed' || !requireFreshSnapshot) return null;
      }
      if (evidence == true && (!requireRoutes || hasRoutes)) {
        return watch.elapsed < timeout;
      }
      // A route change during collection or a known mismatch cannot be
      // resolved by a weaker route print lacking interface identity and IPv6.
      if (data?['state'] == 'observed' || data?['state'] == 'stale') {
        requireFreshSnapshot = true;
        requireRoutes = requireRoutes || hasRoutes;
      }
      if (!requireFreshSnapshot) {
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
            )) {
          return watch.elapsed < timeout;
        }
      }
    } on Exception {
      // An unavailable route query cannot establish readiness.
    }
    final left = timeout - watch.elapsed;
    if (left > Duration.zero) {
      const pause = Duration(milliseconds: 150);
      await Future<void>.delayed(left < pause ? left : pause);
    }
  } while (watch.elapsed < timeout);
  return false;
}
