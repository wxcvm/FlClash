import 'package:test/test.dart';

import '../../tool/windows/codex_egress_config.dart';

void main() {
  final vless = {
    'type': 'vless',
    'name': 'synthetic',
    'server': 'gateway.example.test',
    'port': 443,
    'uuid': '12345678-1234-1234-1234-123456789abc',
    'tls': true,
    'servername': 'gateway.example.test',
  };

  test('only loopback HTTP listener; no direct default or TUN', () {
    final config = buildCodexEgress([vless], 17891, 7890);
    expect(config['inbounds'], [
      {
        'type': 'http',
        'tag': 'codex-local',
        'listen': '127.0.0.1',
        'listen_port': 17891,
      },
    ]);
    expect(config['route']['final'], 'codex-healthy');
    expect(config['outbounds'][0]['interrupt_exist_connections'], false);
    expect(config['outbounds'][0]['outbounds'], ['mihomo', 'native-vless-1']);
    expect(config['outbounds'][1]['server'], '127.0.0.1');
    expect(config['outbounds'][1]['server_port'], 7890);
  });

  test(
    'rejects unsupported nodes and refuses to operate without native fallback',
    () {
      final pinned = {
        'type': 'hysteria2',
        'name': 'pinned',
        'server': 'pinned.example.test',
        'port': 443,
        'password': 'test-only',
        'sni': 'pinned.example.test',
        'fingerprint': 'test-pin',
      };
      expect(
        () => buildCodexEgress([pinned], 17891, 7890),
        throwsFormatException,
      );
      final config = buildCodexEgress(
        [
          pinned,
          vless,
          {...vless, 'name': 'duplicate-origin', 'port': 444},
        ],
        17891,
        7890,
      );
      expect(config['outbounds'], hasLength(3));
    },
  );

  test('rejects overlapping or privileged ports', () {
    expect(() => buildCodexEgress([vless], 7890, 7890), throwsFormatException);
    expect(() => buildCodexEgress([vless], 80, 7890), throwsFormatException);
  });
}
