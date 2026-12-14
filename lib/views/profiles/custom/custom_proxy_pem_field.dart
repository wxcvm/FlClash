import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart' hide FileInfo;
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Top-level pairs from Mihomo's outbound options, not a CA, fingerprint,
/// WireGuard key, MASQUE key, or a promise of independent-core conversion.
const _tlsSwitch = {'socks5', 'http', 'vmess', 'vless', 'gost-relay'};
const _clientAuth = {
  ..._tlsSwitch,
  'trojan',
  'anytls',
  'hysteria',
  'hysteria2',
  'tuic',
};

enum ProxyPemField {
  certificate('certificate'),
  privateKey('private-key');

  const ProxyPemField(this.path);
  final String path;

  String label(AppLocalizations l) => switch (this) {
    certificate => l.pemLabels.certificate,
    privateKey => l.privateKey,
  };
}

// The seven translations of the two new upstream labels, kept local to
// this view until the rest of the upstream catalogue lands.

extension PemLabels on AppLocalizations {
  String pemHelp(bool paired) => switch (localeName.split('_').first) {
    'zh' =>
      paired
          ? '证书和私钥请成对填写，支持 PEM 正文或文件路径。点“完成”后，还需返回保存节点。'
          : '支持多行私钥或文件路径。点“完成”后，还需返回保存节点。',
    'es' =>
      paired
          ? 'Usa un certificado y su clave en PEM o dos rutas. Guarda el nodo al terminar.'
          : 'Escribe la clave multilínea o su ruta. Guarda el nodo al terminar.',
    'fr' =>
      paired
          ? 'Saisissez le certificat et sa clé en PEM ou deux chemins. Enregistrez ensuite le nœud.'
          : 'Saisissez la clé multiligne ou son chemin. Enregistrez ensuite le nœud.',
    'ja' =>
      paired
          ? '証明書と秘密鍵は PEM 本文またはファイルパスの組で入力し、完了後にノードを保存してください。'
          : '複数行の秘密鍵またはファイルパスを入力し、完了後にノードを保存してください。',
    'ko' =>
      paired
          ? '인증서와 개인 키를 PEM 또는 파일 경로 쌍으로 입력하세요. 완료 후 노드를 저장하세요.'
          : '여러 줄의 개인 키 또는 파일 경로를 입력한 후 노드를 저장하세요.',
    'ru' =>
      paired
          ? 'Укажите сертификат и ключ в формате PEM или два пути. Затем сохраните узел.'
          : 'Введите многострочный ключ или путь к файлу. Затем сохраните узел.',
    _ =>
      paired
          ? 'Enter both the certificate and key as PEM text or two file paths. After Done, save the node.'
          : 'Enter a multiline private key or a file path. After Done, save the node.',
  };

  ({String certificate, String configured, String hide, String stale})
  get pemLabels {
    final (certificate, configured, hide, stale) = switch (localeName
        .split('_')
        .first) {
      'zh' => ('客户端证书', '已设置', '隐藏', '节点已更改，请返回后重新打开。'),
      'es' => (
        'Certificado de cliente',
        'Configurado',
        'Ocultar',
        'El nodo cambió. Vuelve a abrirlo.',
      ),
      'fr' => (
        'Certificat client',
        'Défini',
        'Masquer',
        'Le nœud a changé. Rouvrez-le.',
      ),
      'ja' => ('クライアント証明書', '設定済み', '隠す', 'ノードが変更されました。開き直してください。'),
      'ko' => ('클라이언트 인증서', '설정됨', '숨기기', '노드가 변경되었습니다. 다시 여세요.'),
      'ru' => (
        'Сертификат клиента',
        'Задано',
        'Скрыть',
        'Узел изменён. Откройте его снова.',
      ),
      _ => (
        'Client certificate',
        'Set',
        'Hide',
        'The node changed. Go back and reopen it.',
      ),
    };
    return (
      certificate: certificate,
      configured: configured,
      hide: hide,
      stale: stale,
    );
  }
}

extension ProxyPemDraft on CustomProxy {
  bool get _supportsPair => _clientAuth.contains(type);

  String pemText(ProxyPemField field) =>
      stringsOf([field.path]).singleOrNull ?? '';

  // Imported malformed mappings stay untouched for the raw editor.
  bool get hasEditablePem {
    if (!_supportsPair && type != 'ssh') return false;
    for (final field in ProxyPemField.values) {
      if (type == 'ssh' && field == ProxyPemField.certificate) continue;
      final entries = definition.entries.where(
        (e) => e.key.toLowerCase() == field.path,
      );
      if (entries.length > 1 ||
          (entries.isNotEmpty && entries.first.value is! String)) {
        return false;
      }
    }
    return true;
  }

  bool get clientTlsEnabled =>
      !_tlsSwitch.contains(type) || valueOf(ProxyField.tls) == true;

  bool get showClientPair =>
      _supportsPair &&
      hasEditablePem &&
      (clientTlsEnabled ||
          ProxyPemField.values.any((field) => pemText(field).isNotEmpty));

  /// withType handles ordinary fields. Its generic private-key option also
  /// names unrelated credentials. Never move a PEM into another key family,
  /// or drop just one half of a TLS pair while switching TLS types.
  CustomProxy withEditorType(String target) {
    if (type == target) return this;
    final next = withType(target);
    final toTls = _clientAuth.contains(target);
    if (toTls && _supportsPair) {
      return next.copyWith(
        definition: {
          ...next.definition,
          for (final e in definition.entries)
            if (e.key.toLowerCase() == 'private-key') e.key: e.value,
        },
      );
    }
    if (!_supportsPair && !toTls && type != 'ssh' && target != 'ssh') {
      return next;
    }
    return next.copyWith(
      definition: {
        for (final e in next.definition.entries)
          if (e.key.toLowerCase() != 'private-key' &&
              (!(_supportsPair || toTls) ||
                  e.key.toLowerCase() != 'certificate'))
            e.key: e.value,
      },
    );
  }

  /// A malformed inline value may reappear as a path in the core's error.
  /// Never show that diagnostic verbatim on a credential-bearing form.
  String pemIssue(String issue) {
    if (!_supportsPair && type != 'ssh') return issue;
    for (final e in definition.entries) {
      if (e.key.toLowerCase() != 'private-key' &&
          e.key.toLowerCase() != 'certificate') {
        continue;
      }
      if (e.value is! String || (e.value as String).isEmpty) continue;
      if (issue.contains('-----BEGIN') ||
          issue.contains('-----END') ||
          issue.contains('path error:') ||
          (e.value as String)
              .split(RegExp(r'[\r\n]+'))
              .any((s) => s.isNotEmpty && issue.contains(s))) {
        return type == 'ssh'
            ? 'SSH · private-key'
            : 'TLS · certificate / private-key';
      }
    }
    return issue;
  }
}

/// A local, masked draft. Done updates the outer form once, never its store.
/// Submit a TLS pair atomically: the core treats a lone half as a broken pair.
class ProxyPemEditor extends StatefulWidget {
  const ProxyPemEditor({
    super.key,
    required this.proxy,
    required this.field,
    required this.apply,
  });

  final CustomProxy proxy;
  final ProxyPemField field;
  final bool Function(CustomProxy next) apply;

  @override
  State<ProxyPemEditor> createState() => _ProxyPemEditorState();
}

class _ProxyPemEditorState extends State<ProxyPemEditor> {
  static const _limit = 65536;
  late final _certificate = TextEditingController(
    text: widget.proxy.pemText(ProxyPemField.certificate),
  );
  late final _privateKey = TextEditingController(
    text: widget.proxy.pemText(ProxyPemField.privateKey),
  );
  late final ScrollController _scroll;
  late final AppLifecycleListener _lifecycle;
  late ProxyPemField _field = widget.field;
  bool _revealed = false;
  bool _leaving = false;
  int _ticket = 0;

  bool get _paired => widget.proxy.type != 'ssh';
  bool get _isKey => _field == ProxyPemField.privateKey;
  TextEditingController get _active => _isKey ? _privateKey : _certificate;
  bool get _dirty =>
      _privateKey.text != widget.proxy.pemText(ProxyPemField.privateKey) ||
      (_paired &&
          _certificate.text != widget.proxy.pemText(ProxyPemField.certificate));

  @override
  void initState() {
    super.initState();
    _scroll = sheetScrollController(context);
    _certificate.addListener(_invalidatePaste);
    _privateKey.addListener(_invalidatePaste);
    _lifecycle = AppLifecycleListener(onInactive: _hide);
  }

  void _invalidatePaste() => _ticket++;

  @override
  void dispose() {
    _lifecycle.dispose();
    _scroll.dispose();
    _certificate.dispose();
    _privateKey.dispose();
    super.dispose();
  }

  void _show() {
    _invalidatePaste();
    setState(() => _revealed = true);
  }

  void _hide() {
    _invalidatePaste();
    if (!_revealed) return;
    FocusScope.of(context).unfocus();
    setState(() => _revealed = false);
  }

  void _switch(ProxyPemField field) {
    if (_field == field) return;
    _hide();
    setState(() => _field = field);
  }

  Future<void> _alert(String message) =>
      dialogs.showAlert(message: TextSpan(text: message));

  Future<void> _paste() async {
    final l = context.appLocalizations;
    final ticket = ++_ticket;
    bool current() =>
        mounted &&
        !_leaving &&
        ticket == _ticket &&
        ModalRoute.of(context)?.isCurrent == true;
    final ClipboardData? data;
    try {
      data = await Clipboard.getData(Clipboard.kTextPlain);
    } on PlatformException {
      if (current()) await _alert(l.error);
      return;
    }
    if (!current()) return;
    final text = data?.text;
    if (text == null || text.trim().isEmpty) return;
    if (text.characters.length > _limit) {
      await _alert(l.maxLengthTip(_field.label(l), _limit));
      return;
    }
    _hide();
    _active.text = text;
  }

  String _value(TextEditingController c, ProxyPemField field) {
    final raw = c.text;
    if (raw == widget.proxy.pemText(field)) return raw;
    final trimmed = raw.trim();
    return trimmed.contains('\n') || trimmed.contains('\r') ? raw : trimmed;
  }

  Future<void> _submit() async {
    if (_leaving || !_dirty || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _invalidatePaste();
    final l = context.appLocalizations;
    final key = _value(_privateKey, ProxyPemField.privateKey);
    final cert = _value(_certificate, ProxyPemField.certificate);
    for (final f in ProxyPemField.values) {
      if (!_paired && f == ProxyPemField.certificate) continue;
      final raw = f == ProxyPemField.privateKey
          ? _privateKey.text
          : _certificate.text;
      if (raw.characters.length > _limit && raw != widget.proxy.pemText(f)) {
        _switch(f);
        await _alert(l.maxLengthTip(f.label(l), _limit));
        return;
      }
    }
    if (_paired && key.trim().isEmpty != cert.trim().isEmpty) {
      final missing = key.trim().isEmpty
          ? ProxyPemField.privateKey
          : ProxyPemField.certificate;
      _switch(missing);
      await _alert('${missing.label(l)}: ${l.required}');
      return;
    }
    var next = widget.proxy.withValue('private-key', key);
    if (_paired) next = next.withValue('certificate', cert);
    _hide();
    if (!widget.apply(next)) {
      await _alert(l.pemLabels.stale);
      return;
    }
    _leaving = true;
    if (mounted) Navigator.of(context).pop();
  }

  Future<bool> _discard(BuildContext context) async {
    if (_leaving) return false;
    _hide();
    _leaving = true;
    final discard = await dialogs.showMessage(
      message: TextSpan(text: context.appLocalizations.discardChanges),
      destructive: true,
    );
    _leaving = discard == true;
    return _leaving;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    return ValueListenableBuilder(
      valueListenable: _active,
      builder: (context, value, _) => PopGuard(
        onPop: _dirty ? _discard : null,
        child: Scaffold(
          title: _paired ? 'TLS' : 'SSH',
          backAction: () => Navigator.maybePop(context),
          confirmationAction: IconButtonData(
            glyph: AppGlyphs.check,
            tooltip: l.done,
            onPressed: _dirty ? _submit : null,
          ),
          iconActions: [
            IconButtonData(
              glyph: AppGlyphs.paste,
              tooltip: l.paste,
              onPressed: _paste,
            ),
            IconButtonData(
              glyph: AppGlyphs.clearAll,
              tooltip: l.clearAll,
              onPressed: value.text.isEmpty
                  ? null
                  : () {
                      _hide();
                      _active.clear();
                    },
            ),
          ],
          body: Builder(builder: _body),
        ),
      ),
    );
  }

  Widget _masked(BuildContext context, bool empty) {
    final l = context.appLocalizations;
    final colors = context.colorScheme;
    return Center(
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DecoratedBox(
                  decoration: ShapeDecoration(
                    color: colors.primaryContainer,
                    shape: AppShape.full,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: GlyphIcon(
                      _isKey ? AppGlyphs.lock : AppGlyphs.certificate,
                      color: colors.onPrimaryContainer,
                      size: 30,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text('Mihomo · PEM', style: AppTextStyle.headline.of(context)),
                const SizedBox(height: 8),
                Text(
                  l.pemHelp(_paired),
                  style: AppTextStyle.subheadline
                      .of(context)
                      .copyWith(color: colors.onSurfaceVariant),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    TonalButton(
                      size: TonalButtonSize.bar,
                      glyph: AppGlyphs.eye,
                      label: empty ? l.edit : l.show,
                      onPressed: _show,
                    ),
                    FilledButton.icon(
                      onPressed: _paste,
                      icon: const GlyphIcon(AppGlyphs.paste, fill: 1),
                      label: Text(l.paste),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final l = context.appLocalizations;
    final empty = _active.text.isEmpty;
    return Padding(
      padding: context.listInsets.page(
        top: context.contentTopPadding,
        bottom: 16 + context.bottomInset,
      ),
      child: Column(
        children: [
          if (_paired)
            SegmentedControl<ProxyPemField>(
              segments: [
                (ProxyPemField.certificate, l.pemLabels.certificate),
                (ProxyPemField.privateKey, l.privateKey),
              ],
              value: _field,
              onChanged: _switch,
            ),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${_field.label(l)} · ${empty ? l.hotkeyNotSet : l.pemLabels.configured}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote.of(context),
                ),
              ),
              IconButton(
                tooltip: _revealed
                    ? l.pemLabels.hide
                    : empty
                    ? l.edit
                    : l.show,
                onPressed: _revealed ? _hide : _show,
                icon: GlyphIcon(_revealed ? AppGlyphs.eyeOff : AppGlyphs.eye),
              ),
            ],
          ),
          Expanded(
            child: _revealed
                ? FilledInputTheme(
                    borderRadius: AppRadius.xl,
                    contentPadding: const EdgeInsets.all(16),
                    child: TextField(
                      key: ValueKey(_field),
                      controller: _active,
                      scrollController: _scroll,
                      expands: true,
                      maxLines: null,
                      maxLength: _limit,
                      maxLengthEnforcement: MaxLengthEnforcement.none,
                      textAlignVertical: TextAlignVertical.top,
                      textDirection: TextDirection.ltr,
                      keyboardType: TextInputType.multiline,
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      autocorrect: false,
                      autofillHints: null,
                      enableSuggestions: !_isKey,
                      enableIMEPersonalizedLearning: false,
                      style: AppTextStyle.footnote.of(context).toJetBrainsMono,
                    ),
                  )
                : _masked(context, empty),
          ),
        ],
      ),
    );
  }
}
