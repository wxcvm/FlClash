import 'dart:io';

import 'package:fl_clash/common/dns_presets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Iterable<String> addresses(
    DnsResolverRole role, [
    List<String> draft = const [],
  ]) => availableDnsPresets(role, draft).map((preset) => preset.address);

  test('bootstrap contains only IPs, without the ad-filtering entries', () {
    final presets = availableDnsPresets(DnsResolverRole.bootstrap, []);
    expect(presets, isNotEmpty);
    expect(presets.every((p) => p.transport == DnsPresetTransport.udp), isTrue);
    expect(
      presets.every((p) => InternetAddress.tryParse(p.address) != null),
      isTrue,
    );
    expect(
      presets.map((p) => p.provider),
      isNot(contains(DnsPresetProvider.adGuard)),
    );
  });

  test('proxy node offers DoH but not the filtering preset', () {
    expect(
      addresses(DnsResolverRole.proxyNode),
      contains('https://cloudflare-dns.com/dns-query'),
    );
    expect(
      addresses(DnsResolverRole.proxyNode),
      isNot(contains('https://dns.adguard-dns.com/dns-query')),
    );
    expect(
      addresses(DnsResolverRole.proxyNode),
      contains('https://unfiltered.adguard-dns.com/dns-query'),
    );
  });

  test(
    'traffic roles distinguish filtered and unfiltered, with no bundled additions',
    () {
      for (final role in [
        DnsResolverRole.general,
        DnsResolverRole.direct,
        DnsResolverRole.fallback,
      ]) {
        final result = addresses(role).toList();
        expect(
          result,
          containsAll([
            'https://dns.adguard-dns.com/dns-query',
            'https://unfiltered.adguard-dns.com/dns-query',
            'https://doh.pub/dns-query',
            '223.5.5.5',
          ]),
        );
        expect(result.toSet(), hasLength(result.length));
      }
    },
  );

  test('duplicate address aliases are hidden without modifying the draft', () {
    const draft = [
      'udp://1.1.1.1:53',
      ' https://CLOUDFLARE-DNS.COM:443/dns-query ',
      'https://router.lan/dns-query',
      'udp://1.0.0.1:5353',
    ];
    final choices = addresses(DnsResolverRole.direct, draft);
    expect(choices, isNot(contains('1.1.1.1')));
    expect(choices, isNot(contains('https://cloudflare-dns.com/dns-query')));
    expect(choices, contains('1.0.0.1'));
    expect(draft.first, 'udp://1.1.1.1:53');
    expect(draft[2], 'https://router.lan/dns-query');
  });

  test(
    'custom parameters do not collapse distinct ECS or routing semantics',
    () {
      const draft = [
        'https://cloudflare-dns.com/dns-query#ecs=203.0.113.0/24',
        'https://dns.adguard-dns.com/dns-query?custom=1',
        'https://unfiltered.adguard-dns.com/dns-query#DIRECT',
        'udp://1.1.1.1:53#proxy',
      ];
      expect(
        addresses(DnsResolverRole.direct, draft),
        containsAll([
          'https://cloudflare-dns.com/dns-query',
          'https://dns.adguard-dns.com/dns-query',
          'https://unfiltered.adguard-dns.com/dns-query',
          '1.1.1.1',
        ]),
      );
    },
  );

  test('all choices can be used without inventing a fallback address', () {
    for (final role in DnsResolverRole.values) {
      final all = addresses(role).toList();
      expect(addresses(role, all), isEmpty);
      expect(addresses(role, ['%%', 'not-a-dns-url', 'udp://1.1.1.1:x']), all);
    }
  });
}
