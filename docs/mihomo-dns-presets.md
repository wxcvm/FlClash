# Optional DNS addresses (Mihomo)

Open the DNS list for the role you want, then **Add → Built-in DNS addresses**.
A choice appends one address to the draft; save the existing list to apply it.
The original Add, Quick Edit, reorder, reset, discard, and override precedence
remain unchanged. Use Add for private or self-hosted resolvers, such as
AdGuard Home. The picker preselects no new addresses and makes no DNS requests.

| Role | How Mihomo uses it | What the picker offers |
| --- | --- | --- |
| Bootstrap | Resolve DNS resolvers' own hostnames | Public IPv4 literals over plain DNS. No hostnames or ad/tracker-filtering presets. |
| Proxy Node | Resolve the proxy server's hostname | Plain DNS and DoH, without the ad/tracker-filtering presets. |
| General | Resolve domains under the existing general DNS and policy rules | Plain DNS and DoH, including opt-in ad/tracker filtering. |
| Direct Traffic | Resolve domains for direct connections | The same address entries as General; custom route/ECS options are preserved, and new addresses do not inherit ECS. |
| Fallback | Used under the existing Mihomo fallback policy | The same address entries as General; the fallback conditions are not changed. |

DoH encrypts queries to the resolver; it does not choose a route or hide the
queries from the resolver. Plain UDP is unencrypted. Filtered and unfiltered
providers can return different results, so mixing them does not ensure
consistent blocking. The picker does not test health or latency, rank output,
enable telemetry, or make network or system setting changes. Native-core DNS
configuration outside the Mihomo override editor is not covered.

### References

- [Karing: per-role DNS settings](https://karing.app/app-manual/dns-server)
  inspired the list, not automatic selection.
- [Mihomo: DNS configuration](https://wiki.metacubex.one/en/config/dns/)
  documents the role, policy and bootstrap behavior.
- [Cloudflare IP addresses](https://developers.cloudflare.com/1.1.1.1/ip-addresses/)
  and [DoH](https://developers.cloudflare.com/1.1.1.1/infrastructure/network-operators/).
- [AdGuard DNS public services](https://adguard-dns.io/en/public-dns.html).
  The public endpoints differ from a personal AdGuard Home server.
- [Tencent Cloud DNSPod public DNS](https://cloud.tencent.com/document/product/302/110786).
- [Alibaba Cloud public DNS service](https://help.aliyun.com/en/dns/free-service-disclaimer).

The current system-DNS and proxy-node diagnostics do not select an arbitrary,
unapplied upstream for each role through the active core. A separate diagnostic
should distinguish transport failure, DNS response code, and actual answer,
measure on the intended core and route, and never silently fall back to a
different resolver.
