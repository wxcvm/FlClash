import 'dart:convert';

import 'package:fl_clash/core/clash_native_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'node-only import is explicit about omissions and has no direct fallback',
    () {
      final plan = planNativeNodes('''
proxies:
  - {type: socks5, name: FlClash, server: example.org, port: 1080}
  - {type: socks5, name: FlClash, server: example.org, port: 2080}
  - {type: invalid, name: other, server: example.org, port: 1234}
rules: [MATCH,DIRECT]
''', ipv6: true);
      final config = jsonDecode(plan.json);
      expect(plan.imported, 1);
      expect(plan.skipped, 2);
      expect(config['route']['final'], 'FlClash+');
      expect(config['outbounds'][0]['default'], plan.first);
      expect(config['outbounds'][0]['outbounds'], ['FlClash']);
      expect(config['inbounds'][0]['address'], hasLength(2));
      expect(config['dns']['servers'][0]['type'], 'local');
    },
  );
  test('does not create a tunnel without usable nodes', () {
    expect(
      () => planNativeNodes('proxies: []', ipv6: false),
      throwsFormatException,
    );
  });
}
