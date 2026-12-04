import 'dart:io';

import 'package:fl_clash/core/desktop/network_diagnostics.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() => loadAppLocalizations(const Locale('zh', 'CN')));
  test(
    'AdGuard ownership needs the core marker and external log evidence',
    () async {
      final checks =
          await DesktopNetworkDiagnostics(
            systemDns: (_) async => [InternetAddress('192.0.2.1')],
            windowsRoutes: () async => '',
            coreDnsTrace: () async => {
              'host': 'flclash-core-0123456789abcdef01234567.example.com',
              'state': 'no-address',
              'resolver': 'system-configured',
              'checked-at': 123000,
              'process-id': 789,
            },
          ).run(
            engine: 'Mihomo',
            running: true,
            switching: false,
            systemProxyEnabled: false,
            nativeSystemProxy: false,
            nativeEngine: false,
            proxyPort: null,
            tunConfigured: true,
            followingWindowsDns: true,
          );
      final evidence = checks.singleWhere(
        (check) => check.title == 'AdGuard 内核 DNS 路径证据',
      );
      expect(evidence.state, NetworkCheckState.warning);
      expect(
        evidence.detail,
        contains('flclash-core-0123456789abcdef01234567.example.com'),
      );
      expect(evidence.detail, contains('结果 no-address；解析配置 system-configured'));
      expect(evidence.detail, contains('进程 PID 789'));
    },
  );

  test('native ownership never reuses Mihomo TUN failure evidence', () async {
    final checks =
        await DesktopNetworkDiagnostics(
          systemDns: (_) async => [InternetAddress('192.0.2.1')],
          windowsRoutes: () async => fail(
            'A structured snapshot should not run the IPv4-only fallback',
          ),
          coreDnsTrace: () async => fail('Mihomo DNS is not the active owner'),
          hostSnapshot: () async => {
            'state': 'observed',
            'tun-route-state': 'adapter-missing',
            'interfaces': [{}, {}],
            'routes': [{}],
          },
        ).run(
          engine: 'sing-box',
          running: true,
          switching: false,
          systemProxyEnabled: false,
          nativeSystemProxy: false,
          nativeEngine: true,
          proxyPort: null,
          tunConfigured: true,
          followingWindowsDns: true,
        );
    final snapshot = checks.singleWhere(
      (check) => check.title == 'Windows IP Helper 网卡与双栈路由',
    );
    expect(snapshot.state, NetworkCheckState.warning);
    expect(
      snapshot.detail,
      contains('快照 observed；网卡 2；路由 1；TUN 证据 native-unverified'),
    );
  });
  test(
    'successful proxy request stays distinct from DNS and TUN routing',
    () async {
      final ports = <int>[];
      final diagnostics = DesktopNetworkDiagnostics(
        localPort: (port) async => ports.add(port),
        proxiedHttps: (port) async {
          ports.add(port);
          return 200;
        },
        systemDns: (_) async => [InternetAddress('198.18.0.8')],
        windowsRoutes: () async =>
            ' 0.0.0.0   0.0.0.0   192.0.2.1   192.0.2.2\n'
            ' 0.0.0.0   128.0.0.0   192.0.2.1   192.0.2.2\n'
            ' 128.0.0.0   128.0.0.0   192.0.2.1   192.0.2.2\n',
      );

      final checks = await diagnostics.run(
        engine: 'Mihomo',
        running: true,
        switching: false,
        systemProxyEnabled: true,
        nativeSystemProxy: false,
        nativeEngine: false,
        proxyPort: 7890,
        tunConfigured: true,
      );
      expect(ports, [7890, 7890]);
      expect(checks.map((check) => check.state).toList(), [
        NetworkCheckState.ok,
        NetworkCheckState.warning,
        NetworkCheckState.ok,
        NetworkCheckState.ok,
        NetworkCheckState.ok,
        NetworkCheckState.warning,
      ]);
      expect(checks[4].summary, contains('疑似 Fake-IP'));
      expect(checks[5].summary, contains('成对 /1 分流存在'));
      expect(checks[5].summary, contains('不能证明'));
    },
  );

  test(
    'failed local listener skips HTTPS but still checks system DNS',
    () async {
      var requestedHttps = false;
      final diagnostics = DesktopNetworkDiagnostics(
        localPort: (_) async =>
            throw const SocketException('connection refused'),
        proxiedHttps: (_) async {
          requestedHttps = true;
          return 200;
        },
        systemDns: (_) async => [InternetAddress('93.184.215.14')],
        windowsRoutes: () async => '',
      );

      final checks = await diagnostics.run(
        engine: 'Xray-core',
        running: true,
        switching: false,
        systemProxyEnabled: true,
        nativeSystemProxy: true,
        nativeEngine: true,
        proxyPort: 17890,
        tunConfigured: false,
      );
      expect(requestedHttps, isFalse);
      expect(checks[2].state, NetworkCheckState.failed);
      expect(checks[3].state, NetworkCheckState.skipped);
      expect(checks[4].state, NetworkCheckState.ok);
    },
  );

  test('TUN-only mode is not falsely reported as HTTP failure', () async {
    final diagnostics = DesktopNetworkDiagnostics(
      localPort: (_) async => fail('No listener should be probed'),
      proxiedHttps: (_) async => fail('No HTTPS request should run'),
      systemDns: (_) async => [InternetAddress('93.184.215.14')],
      windowsRoutes: () async => ' 0.0.0.0  0.0.0.0  192.0.2.1',
    );

    final checks = await diagnostics.run(
      engine: 'sing-box',
      running: true,
      switching: false,
      systemProxyEnabled: true,
      nativeSystemProxy: false,
      nativeEngine: true,
      proxyPort: null,
      tunConfigured: true,
    );
    expect(checks[2].state, NetworkCheckState.skipped);
    expect(checks.last.state, NetworkCheckState.warning);
    expect(checks.last.summary, contains('TUN 已配置'));
  });

  test(
    'diagnostic highlights a TUN route mismatch without changing routes',
    () async {
      const routes =
          '0.0.0.0 0.0.0.0 192.0.2.1 192.0.2.20 20\n'
          '198.18.0.0 255.255.255.252 On-link 198.18.0.1 256\n';
      final checks =
          await DesktopNetworkDiagnostics(
            systemDns: (_) async => [InternetAddress('93.184.215.14')],
            windowsRoutes: () async => routes,
          ).run(
            engine: 'Mihomo',
            running: true,
            switching: false,
            systemProxyEnabled: false,
            nativeSystemProxy: false,
            nativeEngine: false,
            proxyPort: null,
            tunConfigured: true,
          );
      expect(checks.last.summary, contains('198.18.0.8'));
      expect(checks.last.summary, contains('疑似 TUN 路由覆盖丢失'));
    },
  );

  test('stopped Mihomo cannot claim TUN route loss', () async {
    const routes =
        '0.0.0.0 0.0.0.0 192.0.2.1 192.0.2.20 20\n'
        '198.18.0.0 255.255.255.252 On-link 198.18.0.1 256\n';
    final checks =
        await DesktopNetworkDiagnostics(
          systemDns: (_) async => [InternetAddress('93.184.215.14')],
          windowsRoutes: () async => routes,
        ).run(
          engine: 'Mihomo',
          running: false,
          switching: false,
          systemProxyEnabled: false,
          nativeSystemProxy: false,
          nativeEngine: false,
          proxyPort: null,
          tunConfigured: true,
        );
    expect(checks.last.summary, isNot(contains('疑似 TUN 路由覆盖丢失')));
  });

  test('DNS failure does not suppress route inspection', () async {
    var routeRead = false;
    final diagnostics = DesktopNetworkDiagnostics(
      systemDns: (_) async => throw const SocketException('dns unavailable'),
      windowsRoutes: () async {
        routeRead = true;
        return '';
      },
    );
    final checks = await diagnostics.run(
      engine: 'Mihomo',
      running: false,
      switching: false,
      systemProxyEnabled: false,
      nativeSystemProxy: false,
      nativeEngine: false,
      proxyPort: null,
      tunConfigured: false,
    );
    expect(checks[3].state, NetworkCheckState.failed);
    expect(routeRead, isTrue);
    expect(checks.last.state, NetworkCheckState.warning);
  });

  test(
    'AdGuard challenge queries a fresh name and never invents ownership',
    () async {
      final names = <String>[];
      Future<List<NetworkCheck>> check(String answer) =>
          DesktopNetworkDiagnostics(
            systemDns: (host) async {
              names.add(host);
              if (host != 'example.com') {
                throw const SocketException('NXDOMAIN');
              }
              return [InternetAddress(answer)];
            },
            windowsRoutes: () async => '',
          ).run(
            engine: 'Mihomo',
            running: true,
            switching: false,
            systemProxyEnabled: false,
            nativeSystemProxy: false,
            nativeEngine: false,
            proxyPort: null,
            tunConfigured: true,
            followingWindowsDns: true,
          );

      final synthetic = await check('198.18.0.8');
      expect(synthetic[3].title, 'Windows 系统 DNS');
      expect(synthetic[3].state, NetworkCheckState.warning);
      expect(synthetic[4].title, 'AdGuard DNS 查询日志');
      expect(synthetic[4].state, NetworkCheckState.warning);
      expect(synthetic[4].summary, contains('查询日志'));
      expect(synthetic[4].summary, contains(names[1]));

      final real = await check('93.184.215.14');
      expect(real[3].state, NetworkCheckState.ok);
      expect(real[4].state, NetworkCheckState.warning);
      expect(names, hasLength(4));
      expect(names[0], 'example.com');
      expect(names[2], 'example.com');
      expect(names[1], startsWith('flclash-check-'));
      expect(names[1], endsWith('.example.com'));
      expect(names[3], isNot(names[1]));
    },
  );

  test(
    'mixed DNS answers still flag a later Fake-IP in AdGuard mode',
    () async {
      final checks =
          await DesktopNetworkDiagnostics(
            systemDns: (host) async {
              if (host != 'example.com') {
                throw const SocketException('NXDOMAIN');
              }
              return [
                InternetAddress('93.184.215.14'),
                InternetAddress('198.19.0.8'),
              ];
            },
            windowsRoutes: () async => '',
          ).run(
            engine: 'Mihomo',
            running: true,
            switching: false,
            systemProxyEnabled: false,
            nativeSystemProxy: false,
            nativeEngine: false,
            proxyPort: null,
            tunConfigured: false,
            followingWindowsDns: true,
          );
      final dns = checks.singleWhere(
        (check) => check.title == 'Windows 系统 DNS',
      );
      expect(dns.state, NetworkCheckState.warning);
      expect(dns.detail, contains('疑似 Fake-IP'));
      expect(dns.detail, contains('93.184.215.14'));
    },
  );

  test('mixed DNS answers do not claim Fake-IP outside AdGuard mode', () async {
    final checks =
        await DesktopNetworkDiagnostics(
          systemDns: (_) async => [
            InternetAddress('93.184.215.14'),
            InternetAddress('198.18.0.8'),
          ],
          windowsRoutes: () async => '',
        ).run(
          engine: 'Mihomo',
          running: true,
          switching: false,
          systemProxyEnabled: false,
          nativeSystemProxy: false,
          nativeEngine: false,
          proxyPort: null,
          tunConfigured: false,
        );
    final dns = checks.singleWhere((check) => check.title == 'Windows 系统 DNS');
    expect(dns.state, NetworkCheckState.ok);
    expect(dns.detail, contains('疑似 Fake-IP'));
  });

  test('stopped Mihomo does not generate an AdGuard DNS challenge', () async {
    final names = <String>[];
    final checks =
        await DesktopNetworkDiagnostics(
          systemDns: (host) async {
            names.add(host);
            return [InternetAddress('93.184.215.14')];
          },
          windowsRoutes: () async => '',
        ).run(
          engine: 'Mihomo',
          running: false,
          switching: false,
          systemProxyEnabled: false,
          nativeSystemProxy: false,
          nativeEngine: false,
          proxyPort: null,
          tunConfigured: false,
          followingWindowsDns: true,
        );
    expect(names, ['example.com']);
    expect(checks[4].state, NetworkCheckState.skipped);
  });

  test(
    'Mihomo DNS success is a historical core lookup, not live node DNS',
    () async {
      final checks =
          await DesktopNetworkDiagnostics(
            coreHealth: () async => {
              'state': 'route-unreachable',
              'dns': 'resolved',
              'checked-at': DateTime.utc(2026, 11, 20).millisecondsSinceEpoch,
            },
            systemDns: (_) async => [InternetAddress('93.184.215.14')],
            windowsRoutes: () async => '',
          ).run(
            engine: 'Mihomo',
            running: true,
            switching: false,
            systemProxyEnabled: false,
            nativeSystemProxy: false,
            nativeEngine: false,
            proxyPort: null,
            tunConfigured: false,
          );
      final evidence = checks.singleWhere(
        (check) => check.title == 'Mihomo 内核 DNS 历史证据',
      );
      expect(evidence.state, NetworkCheckState.warning);
      expect(evidence.detail, contains('核心独立 DNS 查询解析成功'));
      expect(evidence.detail, contains('此前一次测试地址'));
      expect(evidence.detail, contains('不证明当前节点入口域名可解析'));
    },
  );

  test(
    'Mihomo DNS failure is not confused with Windows resolver status',
    () async {
      final checks =
          await DesktopNetworkDiagnostics(
            coreHealth: () async => {
              'state': 'dns-failure',
              'dns': 'failed',
              'checked-at': DateTime.utc(2026, 11, 20).millisecondsSinceEpoch,
            },
            systemDns: (_) async => [InternetAddress('93.184.215.14')],
            windowsRoutes: () async => '',
          ).run(
            engine: 'Mihomo',
            running: true,
            switching: false,
            systemProxyEnabled: false,
            nativeSystemProxy: false,
            nativeEngine: false,
            proxyPort: null,
            tunConfigured: false,
          );
      final system = checks.singleWhere((c) => c.title == 'Windows 系统 DNS');
      final core = checks.singleWhere((c) => c.title == 'Mihomo 内核 DNS 历史证据');
      expect(system.state, NetworkCheckState.ok);
      expect(core.state, NetworkCheckState.warning);
      expect(core.detail, contains('核心独立 DNS 查询解析失败'));
    },
  );

  test('untested core DNS snapshot cannot claim successful lookup', () async {
    final checks =
        await DesktopNetworkDiagnostics(
          coreHealth: () async => {'state': 'reachable', 'dns': 'untested'},
          systemDns: (_) async => [InternetAddress('93.184.215.14')],
          windowsRoutes: () async => '',
        ).run(
          engine: 'Mihomo',
          running: true,
          switching: false,
          systemProxyEnabled: false,
          nativeSystemProxy: false,
          nativeEngine: false,
          proxyPort: null,
          tunConfigured: false,
        );
    final core = checks.singleWhere((c) => c.title == 'Mihomo 内核 DNS 历史证据');
    expect(core.state, NetworkCheckState.skipped);
    expect(core.detail, contains('没有可用'));
  });

  test(
    'native engine does not inspect the inactive Mihomo DNS snapshot',
    () async {
      var called = false;
      final checks =
          await DesktopNetworkDiagnostics(
            coreHealth: () async {
              called = true;
              return {};
            },
            systemDns: (_) async => [InternetAddress('93.184.215.14')],
            windowsRoutes: () async => '',
          ).run(
            engine: 'sing-box',
            running: true,
            switching: false,
            systemProxyEnabled: false,
            nativeSystemProxy: false,
            nativeEngine: true,
            proxyPort: null,
            tunConfigured: true,
          );
      expect(called, isFalse);
      expect(
        checks.singleWhere((c) => c.title == 'Mihomo 内核 DNS 历史证据').state,
        NetworkCheckState.skipped,
      );
    },
  );

  test(
    'selected node DNS answer is not proof of a real upstream address',
    () async {
      String? queried;
      final checks =
          await DesktopNetworkDiagnostics(
            nodeDns: (name) async {
              queried = name;
              return {'state': 'answered'};
            },
            systemDns: (_) async => [InternetAddress('93.184.215.14')],
            windowsRoutes: () async => '',
          ).run(
            engine: 'Mihomo',
            running: true,
            switching: false,
            systemProxyEnabled: false,
            nativeSystemProxy: false,
            nativeEngine: false,
            proxyPort: null,
            tunConfigured: false,
            selectedNodeName: 'selected-leaf',
          );
      expect(queried, 'selected-leaf');
      final node = checks.singleWhere(
        (check) => check.title == '所选策略组节点入口 DNS（Mihomo）',
      );
      expect(node.state, NetworkCheckState.warning);
      expect(node.detail, contains('可能为 Fake-IP'));
      expect(node.detail, contains('未验证真实上游'));
    },
  );

  test('failed node entry DNS does not change Windows DNS result', () async {
    final checks =
        await DesktopNetworkDiagnostics(
          nodeDns: (_) async => {'state': 'failed'},
          systemDns: (_) async => [InternetAddress('93.184.215.14')],
          windowsRoutes: () async => '',
        ).run(
          engine: 'Mihomo',
          running: true,
          switching: false,
          systemProxyEnabled: false,
          nativeSystemProxy: false,
          nativeEngine: false,
          proxyPort: null,
          tunConfigured: false,
          selectedNodeName: 'selected-leaf',
        );
    expect(
      checks.singleWhere((check) => check.title == 'Windows 系统 DNS').state,
      NetworkCheckState.ok,
    );
    expect(
      checks
          .singleWhere((check) => check.title == '所选策略组节点入口 DNS（Mihomo）')
          .state,
      NetworkCheckState.failed,
    );
  });

  test('native engine and missing node never query Mihomo node DNS', () async {
    var calls = 0;
    final diagnostics = DesktopNetworkDiagnostics(
      nodeDns: (_) async {
        calls++;
        return {'state': 'answered'};
      },
      systemDns: (_) async => [InternetAddress('93.184.215.14')],
      windowsRoutes: () async => '',
    );
    for (final (native, name) in [(true, 'selected-leaf'), (false, '')]) {
      final checks = await diagnostics.run(
        engine: native ? 'sing-box' : 'Mihomo',
        running: true,
        switching: false,
        systemProxyEnabled: false,
        nativeSystemProxy: false,
        nativeEngine: native,
        proxyPort: null,
        tunConfigured: false,
        selectedNodeName: name,
      );
      expect(
        checks
            .singleWhere((check) => check.title == '所选策略组节点入口 DNS（Mihomo）')
            .state,
        NetworkCheckState.skipped,
      );
    }
    expect(calls, 0);
  });

  test(
    'selected HTTPS probe is independent of Windows and entry DNS',
    () async {
      String? target;
      final checks =
          await DesktopNetworkDiagnostics(
            nodeDns: (_) async => {'state': 'failed'},
            nodeHttps: (name) async {
              target = name;
              return {'state': 'reachable', 'http-status': 204, 'delay': 12};
            },
            systemDns: (_) async => [InternetAddress('93.184.215.14')],
            windowsRoutes: () async => '',
          ).run(
            engine: 'Mihomo',
            running: true,
            switching: false,
            systemProxyEnabled: false,
            nativeSystemProxy: false,
            nativeEngine: false,
            proxyPort: null,
            tunConfigured: false,
            selectedNodeName: 'selected-leaf',
          );
      expect(target, 'selected-leaf');
      expect(
        checks.singleWhere((check) => check.title == 'Windows 系统 DNS').state,
        NetworkCheckState.ok,
      );
      expect(
        checks
            .singleWhere((check) => check.title == '所选策略组节点入口 DNS（Mihomo）')
            .state,
        NetworkCheckState.failed,
      );
      final https = checks.singleWhere(
        (check) => check.title == '所选策略组节点 HTTPS 通路（Mihomo）',
      );
      expect(https.state, NetworkCheckState.ok);
      expect(https.detail, contains('HTTP 204'));
      expect(https.detail, contains('单一测试地址'));
    },
  );

  test(
    'HTTPS server rejection is not mislabeled as transport failure',
    () async {
      final checks =
          await DesktopNetworkDiagnostics(
            nodeHttps: (_) async => {
              'state': 'http-response',
              'http-status': 403,
            },
            systemDns: (_) async => [InternetAddress('93.184.215.14')],
            windowsRoutes: () async => '',
          ).run(
            engine: 'Mihomo',
            running: true,
            switching: false,
            systemProxyEnabled: false,
            nativeSystemProxy: false,
            nativeEngine: false,
            proxyPort: null,
            tunConfigured: false,
            selectedNodeName: 'selected-leaf',
          );
      final https = checks.singleWhere(
        (check) => check.title == '所选策略组节点 HTTPS 通路（Mihomo）',
      );
      expect(https.state, NetworkCheckState.warning);
      expect(https.detail, contains('HTTP 403'));
      expect(https.detail, contains('无法单凭失败结果断定节点协议握手'));
    },
  );

  test('HTTPS probe is skipped when native engine owns network', () async {
    var called = false;
    final checks =
        await DesktopNetworkDiagnostics(
          nodeHttps: (_) async {
            called = true;
            return {'state': 'reachable'};
          },
          systemDns: (_) async => [InternetAddress('93.184.215.14')],
          windowsRoutes: () async => '',
        ).run(
          engine: 'sing-box',
          running: true,
          switching: false,
          systemProxyEnabled: false,
          nativeSystemProxy: false,
          nativeEngine: true,
          proxyPort: null,
          tunConfigured: false,
          selectedNodeName: 'selected-leaf',
        );
    expect(called, isFalse);
    expect(
      checks
          .singleWhere((check) => check.title == '所选策略组节点 HTTPS 通路（Mihomo）')
          .state,
      NetworkCheckState.skipped,
    );
  });

  test('handoff in progress never reports stale proxy results', () async {
    final diagnostics = DesktopNetworkDiagnostics(
      localPort: (_) async => fail('No probe during handoff'),
      proxiedHttps: (_) async => fail('No probe during handoff'),
      systemDns: (_) async => fail('No probe during handoff'),
      windowsRoutes: () async => fail('No probe during handoff'),
    );
    final checks = await diagnostics.run(
      engine: 'sing-box',
      running: true,
      switching: true,
      systemProxyEnabled: true,
      nativeSystemProxy: true,
      nativeEngine: true,
      proxyPort: 17890,
      tunConfigured: false,
    );
    expect(checks, hasLength(1));
    expect(checks.single.state, NetworkCheckState.warning);
  });
}
