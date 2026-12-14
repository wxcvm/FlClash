import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart' hide FileInfo;
import 'package:fl_clash/views/profiles/custom/custom_proxy_pem_field.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

CustomProxy _proxy(String type, [Map<String, dynamic> extra = const {}]) =>
    CustomProxy(id: 7, definition: {'type': type, 'name': 'Example', ...extra});

void main() {
  test('offer client PEM only on the pinned top-level TLS options', () {
    const always = {'trojan', 'anytls', 'hysteria', 'hysteria2', 'tuic'};
    const switched = {'socks5', 'http', 'vmess', 'vless', 'gost-relay'};
    for (final type in customProxyTypes) {
      expect(_proxy(type).showClientPair, always.contains(type), reason: type);
      expect(
        _proxy(type, {'tls': true}).showClientPair,
        always.contains(type) || switched.contains(type),
        reason: type,
      );
    }
    final off = _proxy('http', {
      'tls': false,
      'Certificate': 'one',
      'Private-Key': 'two',
    });
    expect(off.showClientPair, isTrue);
    expect(off.clientTlsEnabled, isFalse);
    expect(off.pemText(ProxyPemField.certificate), 'one');
    expect(off.pemText(ProxyPemField.privateKey), 'two');
  });

  test('ambiguous or structured imports are not turned into strings', () {
    expect(
      _proxy('trojan', {
        'certificate': ['one'],
      }).showClientPair,
      isFalse,
    );
    expect(
      _proxy('trojan', {'private-key': 'a', 'Private-Key': 'b'}).showClientPair,
      isFalse,
    );
    expect(_proxy('ssh', {'Private-Key': 1}).hasEditablePem, isFalse);
  });

  test('never reinterpret a shared key name as another credential family', () {
    for (final type in ['wireguard', 'masque', 'ssh', 'vmess', 'trojan']) {
      final source = _proxy(type, {
        'PrIvAtE-KeY': 'demo:$type',
        if (type == 'vmess' || type == 'trojan') 'CERTIFICATE': 'demo-cert',
        'unrelated': 'unchanged',
      });
      expect(source.withEditorType(type), same(source));
      for (final target in [
        'vmess',
        'trojan',
        'wireguard',
        'masque',
        'ssh',
        'ss',
      ]) {
        if (type == target) continue;
        final next = source.withEditorType(target);
        final sameTls =
            ['vmess', 'trojan'].contains(type) &&
            ['vmess', 'trojan'].contains(target);
        final sameRaw =
            ['wireguard', 'masque'].contains(type) &&
            ['wireguard', 'masque'].contains(target);
        expect(
          next.valueOf(ProxyField.privateKey),
          sameTls || sameRaw ? 'demo:$type' : null,
          reason: '$type to $target',
        );
        expect(next.definition['CERTIFICATE'], sameTls ? 'demo-cert' : null);
        expect(next.definition['unrelated'], 'unchanged');
      }
    }
  });

  test('core file-path echoes never reach the editor as key text', () {
    final proxy = _proxy('trojan', {
      'certificate': 'demo.crt',
      'private-key': 'demo-A\ndemo-B\n',
    });
    for (final input in [
      'path error: demo-A',
      'parse: demo-B',
      'file demo.crt',
      '-----BEGIN DEMO-----',
    ]) {
      final issue = proxy.pemIssue(input);
      expect(issue, 'TLS · certificate / private-key');
    }
    expect(proxy.pemIssue('invalid port'), 'invalid port');
  });

  testWidgets('SSH stays masked until requested; preserves long CRLF text', (
    t,
  ) async {
    final original = _proxy('ssh', {
      'Private-Key': 'existing.example',
      'host-key': ['unchanged'],
    });
    final draft = [
      for (var i = 0; i < 100; i++) 'not a real key $i',
      '',
    ].join('\r\n');
    CustomProxy? applied;
    await t.pumpWidget(
      ViewScope(
        size: const Size(800, 600),
        isMobile: false,
        child: TestApp(
          locale: const Locale('en'),
          child: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  PagedSheetRoute<void>(
                    builder: (_) => ProxyPemEditor(
                      proxy: original,
                      field: ProxyPemField.privateKey,
                      apply: (value) {
                        applied = value;
                        return true;
                      },
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.byType(EditableText), findsNothing);
    expect(find.text('existing.example'), findsNothing);
    await t.tap(find.text('Show').hitTestable().first);
    await t.pumpAndSettle();
    final field = find.byType(EditableText);
    final box = t.widget<EditableText>(field);
    expect(box.maxLines, isNull);
    expect(box.keyboardType, TextInputType.multiline);
    expect(box.autofillHints, isNull);
    expect(box.autocorrect, isFalse);
    expect(box.enableSuggestions, isFalse);
    expect(box.enableIMEPersonalizedLearning, isFalse);
    await t.enterText(field, draft);
    await t.pumpAndSettle();
    expect(applied, isNull);
    await t.tap(find.byTooltip('Done').hitTestable().first);
    await t.pumpAndSettle();
    expect(applied!.definition['Private-Key'], draft);
    expect(applied!.definition.containsKey('private-key'), isFalse);
    expect(applied!.definition['host-key'], ['unchanged']);
    expect(original.definition['Private-Key'], 'existing.example');
    await t.pumpWidget(const SizedBox.shrink());
  });
}
