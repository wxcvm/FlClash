// Optional public endpoints for the Mihomo DNS override editor, not defaults.
//
// Endpoint references:
// https://developers.cloudflare.com/1.1.1.1/ip-addresses/
// https://developers.cloudflare.com/1.1.1.1/infrastructure/network-operators/
// https://adguard-dns.io/en/public-dns.html
// https://cloud.tencent.com/document/product/302/110786
// https://help.aliyun.com/en/dns/free-service-disclaimer
import 'dart:io';

enum DnsResolverRole { bootstrap, proxyNode, general, direct, fallback }

enum DnsPresetTransport { https, udp }

enum DnsPresetProvider {
  cloudflare,
  adGuard,
  adGuardUnfiltered,
  dnsPod,
  aliDns,
}

typedef DnsPreset = ({
  DnsPresetProvider provider,
  DnsPresetTransport transport,
  String address,
});

const _presets = <DnsPreset>[
  (
    provider: DnsPresetProvider.cloudflare,
    transport: DnsPresetTransport.https,
    address: 'https://cloudflare-dns.com/dns-query',
  ),
  (
    provider: DnsPresetProvider.adGuard,
    transport: DnsPresetTransport.https,
    address: 'https://dns.adguard-dns.com/dns-query',
  ),
  (
    provider: DnsPresetProvider.adGuardUnfiltered,
    transport: DnsPresetTransport.https,
    address: 'https://unfiltered.adguard-dns.com/dns-query',
  ),
  (
    provider: DnsPresetProvider.dnsPod,
    transport: DnsPresetTransport.https,
    address: 'https://doh.pub/dns-query',
  ),
  (
    provider: DnsPresetProvider.cloudflare,
    transport: DnsPresetTransport.udp,
    address: '1.1.1.1',
  ),
  (
    provider: DnsPresetProvider.cloudflare,
    transport: DnsPresetTransport.udp,
    address: '1.0.0.1',
  ),
  (
    provider: DnsPresetProvider.adGuard,
    transport: DnsPresetTransport.udp,
    address: '94.140.14.14',
  ),
  (
    provider: DnsPresetProvider.adGuardUnfiltered,
    transport: DnsPresetTransport.udp,
    address: '94.140.14.140',
  ),
  (
    provider: DnsPresetProvider.dnsPod,
    transport: DnsPresetTransport.udp,
    address: '119.29.29.29',
  ),
  (
    provider: DnsPresetProvider.aliDns,
    transport: DnsPresetTransport.udp,
    address: '223.5.5.5',
  ),
];

/// Choices for one editable DNS list. Never rewrites an existing value.
List<DnsPreset> availableDnsPresets(
  DnsResolverRole role,
  Iterable<String> draft,
) {
  final present = draft.map(_unchangedEndpointIdentity).toSet();
  return [
    for (final preset in _presets)
      if (_isEligible(preset, role) &&
          !present.contains(_unchangedEndpointIdentity(preset.address)))
        preset,
  ];
}

bool _isEligible(DnsPreset preset, DnsResolverRole role) {
  // Bootstrap may not require resolving another hostname. The catalogue
  // deliberately offers IP-literal UDP only in that role (not a parser
  // restriction on user-entered IP-based encrypted DNS).
  if (role == DnsResolverRole.bootstrap &&
      (preset.transport != DnsPresetTransport.udp ||
          InternetAddress.tryParse(preset.address) == null)) {
    return false;
  }
  // Keep known ad/tracker filtering out of control-plane suggestions.
  return (role != DnsResolverRole.bootstrap &&
          role != DnsResolverRole.proxyNode) ||
      preset.provider != DnsPresetProvider.adGuard;
}

String _unchangedEndpointIdentity(String address) {
  final value = address.trim();
  if (InternetAddress.tryParse(value) case final ip?) {
    return 'udp://${ip.address}:53';
  }
  final uri = Uri.tryParse(value);
  // Parameters and fragments can express ECS, routing and other behavior;
  // never consider them interchangeable with the undecorated preset.
  if (uri == null ||
      !uri.hasAuthority ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return value;
  }
  if (uri.scheme == 'udp' &&
      (uri.path.isEmpty || uri.path == '/') &&
      InternetAddress.tryParse(uri.host) != null) {
    return 'udp://${uri.host}:${uri.hasPort ? uri.port : 53}';
  }
  if (uri.scheme == 'https') {
    return uri.toString();
  }
  return value;
}
