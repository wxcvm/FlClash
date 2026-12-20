import 'dart:convert';
import 'dart:isolate';

import 'package:fl_clash/plugins/service.dart';

import 'api/core_api.dart';
import 'api/dto.dart';

final class AndroidConcord implements ConcordFeatures {
  AndroidConcord(this._service, this._startedAt);

  final Service _service;
  final int _startedAt;

  @override
  int? get readySession {
    final owner = _service.nativeStatus.value;
    return owner?.engine == 'concord' &&
            owner?.startedAt == _startedAt &&
            owner?.state == 'STARTED' &&
            !_service.nativeStatusUnavailable.value
        ? _startedAt
        : null;
  }

  Future<JsonMap> _read(String method, [String argument = '']) async {
    final text = await _service.concordCommand(_startedAt, method, argument);
    JsonMap decode() => jsonDecode(text) as JsonMap;
    return text.length < 32768 ? decode() : Isolate.run(decode);
  }

  Future<void> _command(String method, [String argument = '']) async {
    await _service.concordCommand(_startedAt, method, argument);
  }

  @override
  Future<UsageBatch> takeUsage() async =>
      UsageBatch.fromJson(await _read('usage.take'));

  @override
  Future<void> ackUsage(int id) => _command('usage.ack', id.toString());

  @override
  Future<void> stopUsage() => _command('usage.stop');

  @override
  Future<MeshStatus> tailnetStatus() async =>
      MeshStatus.fromJson(await _read('mesh.status'));

  @override
  Stream<MeshStatus> watchTailnet() async* {
    while (readySession != null) {
      yield await tailnetStatus();
      await Future<void>.delayed(const Duration(seconds: 3));
    }
  }

  @override
  Future<void> setExitNode(String exitNode) =>
      _command('mesh.setExitNode', exitNode);

  @override
  Future<void> loginTailnet() => _command('mesh.login');

  @override
  Future<void> logoutTailnet() => _command('mesh.logout');

  @override
  Future<MeshPingResult> pingPeer(
    String addr, {
    required Duration timeout,
  }) async =>
      MeshPingResult.fromJson(await _read('mesh.ping', addr).timeout(timeout));

  @override
  Future<JsonMap?> mitmCertificate() async =>
      (await _read('mitm.certificate'))['certificate'] as JsonMap?;

  @override
  Future<JsonMap> generateMitmCertificate() async =>
      (await _read('mitm.generateCertificate'))['certificate'] as JsonMap;

  @override
  Future<JsonMap> validateMitm(JsonMap config) =>
      _read('mitm.validate', jsonEncode(config));

  @override
  Future<String> issueMitmCertificate(String host) async =>
      (await _read('mitm.issueCertificate', host))['pem'] as String;
}
