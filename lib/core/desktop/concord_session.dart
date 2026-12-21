import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:fl_clash/common/mitm_trust.dart';
import 'package:fl_clash/enum/enum.dart' show MitmTrust;
import 'package:fl_clash/database/usage.dart';
import 'concord_usage.dart';
import 'concord_requests.dart';
import '../api/core_api.dart';
import '../api/core_client.dart';
import '../api/frame_channel.dart';
import '../api/dto.dart';
import '../api/mapping.dart';
import 'package:fl_clash/models/models.dart' show TrackerInfo, MitmCertificate;
import '../api/rpc_core_api.dart';

/// One authenticated loopback socket per child, never reused on a restart.
final class ConcordSession {
  final _LocalChannel _channel;
  final CoreClient _client;
  final RpcCoreApi api;
  late final requests = ConcordRequests(api);
  late final usage = ConcordUsage(api, usageDatabase);

  ConcordSession._(this._channel, this._client) : api = RpcCoreApi(_client);

  static Future<ConcordSession> attach(
    ServerSocket listener,
    Process child, {
    required String home,
    required String config,
    required Map<String, String> selection,
  }) async {
    final channel = _LocalChannel();
    final client = CoreClient(channel);
    final session = ConcordSession._(channel, client);
    try {
      final random = Random.secure();
      List<int> randomBytes() => List.generate(16, (_) => random.nextInt(256));
      final token = randomBytes()
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      child.stdin.writeln(token);
      await child.stdin.close();
      final socket = await listener.first.timeout(const Duration(seconds: 10));
      await channel
          .authenticate(socket, token, randomBytes())
          .timeout(const Duration(seconds: 5));
      await session.api.init(home: home);
      final inspected = await session.api.inspectProfile(config);
      final port = inspected.config['mixed-port'];
      if (port is! int ||
          port < 1 ||
          port > 65535 ||
          inspected.config['allow-lan'] != false ||
          inspected.config['bind-address'] != '127.0.0.1') {
        throw const FormatException('Expected an isolated Concord listener');
      }
      String? trustedCa;
      final mitm = inspected.config['mitm'];
      if (mitm is Map && mitm['enable'] == true) {
        final ca = await session.api.mitmCertificate();
        final store = mitmTrustStoreForPlatform();
        if (ca != null && store != null) {
          final certificate = MitmCertificate.fromJson(ca);
          final trust = await store.check(
            certificate,
            () => session.api.issueMitmCertificate(mitmCheckHost),
          );
          if (trust.trust == MitmTrust.ready) {
            trustedCa = certificate.fingerprint;
          }
        }
      }
      await session.api.applyCandidate(
        trustedCa: trustedCa,
        inspected: inspected.config,
        path: config,
        selection: selection,
        options: const CoreOptionsArg(
          testUrl: 'https://www.gstatic.com/generate_204',
        ),
      );
      final settings = (await session.api.general()).general;
      if (settings.mixedPort != port || settings.allowLan) {
        throw StateError('Concord did not apply the loopback listener');
      }
      await session.api.startEngine();
      return session;
    } catch (_) {
      await session.close();
      rethrow;
    }
  }

  Future<List<TrackerInfo>> connections() async {
    final reset =
        await api
                .watchConnections(counters: false)
                .where((item) => item is ConnectionsReset)
                .timeout(const Duration(seconds: 10))
                .first
            as ConnectionsReset;
    return reset.snapshot.connections.map(trackerOf).toList(growable: false);
  }

  Future<List<GroupInfo>> groups() async {
    final reset =
        await api
                .watchProxies()
                .where((item) => item is ProxiesReset)
                .timeout(const Duration(seconds: 10))
                .first
            as ProxiesReset;
    return reset.groups.groups
        .where((group) => !group.hidden)
        .toList(growable: false);
  }

  Future<void> close() async {
    await requests.dispose();
    if (!usage.closed) {
      try {
        await usage.close().timeout(const Duration(seconds: 2));
      } catch (_) {
        // A disconnected child cannot acknowledge its last batch.
      }
    }
    await _client.close();
    await _channel.close();
  }
}

final class _LocalChannel implements TargetedFrameChannel {
  final _events = StreamController<ChannelEvent>.broadcast();
  final _frames = StreamController<Uint8List>.broadcast();
  Socket? _socket;
  bool _ready = false;
  bool _closed = false;

  @override
  Stream<ChannelEvent> get events => _events.stream;
  @override
  Stream<Uint8List> get frames => _frames.stream;
  @override
  int? get generation => _ready ? 1 : null;

  @override
  Future<int> waitUntilConnected(Duration timeout) async {
    if (!_ready) throw StateError('Concord disconnected');
    return 1;
  }

  // The protocol uses a 32-bit little-endian prefix even during authentication.
  Future<void> authenticate(Socket socket, String token, List<int> nonce) {
    _socket = socket;
    final done = Completer<void>();
    final key = Hmac(sha256, ascii.encode(token));
    Uint8List? proof;
    final header = ByteData(4);
    var offset = 0;
    Uint8List? body;
    void receive(Uint8List frame) {
      if (_ready) {
        _frames.add(frame);
        return;
      }
      if (proof == null) {
        Uint8List mac(int role) => Uint8List.fromList(
          key.convert([
            ...ascii.encode('concord-ipc/1'),
            role,
            ...frame,
            ...nonce,
          ]).bytes,
        );
        proof = mac(1);
        _write([...nonce, ...mac(2)]);
        return;
      }
      var difference = 0;
      for (var i = 0; i < 32; i++) {
        difference |= proof![i] ^ frame[i];
      }
      if (difference != 0) throw const FormatException('Invalid Concord proof');
      _ready = true;
      _events.add(const ChannelConnected(1));
      done.complete();
    }

    void disconnect(Object error) {
      if (_closed) return;
      if (!done.isCompleted) done.completeError(error);
      if (_ready) _events.add(ChannelDisconnected(1, error: error));
      _ready = false;
      socket.destroy();
    }

    socket.listen(
      (chunk) {
        if (_closed) return;
        var i = 0;
        try {
          while (i < chunk.length) {
            if (body == null) {
              while (offset < 4 && i < chunk.length) {
                header.setUint8(offset++, chunk[i++]);
              }
              if (offset != 4) return;
              final size = header.getUint32(0, Endian.little);
              if (size == 0 ||
                  size > 1 << 30 ||
                  (!_ready && size != (proof == null ? 16 : 32))) {
                throw const FormatException('Invalid Concord frame length');
              }
              body = Uint8List(size);
              offset = 0;
            }
            final current = body!;
            final n = min(chunk.length - i, current.length - offset);
            current.setRange(offset, offset + n, chunk, i);
            offset += n;
            i += n;
            if (offset == current.length) {
              offset = 0;
              body = null;
              receive(current);
            }
          }
        } catch (error) {
          disconnect(error);
        }
      },
      onError: disconnect,
      onDone: () => disconnect(StateError('Concord socket closed')),
      cancelOnError: true,
    );
    unawaited(socket.done.catchError((Object error) => disconnect(error)));
    return done.future;
  }

  void _write(List<int> bytes) {
    if (bytes.length > 1 << 26) {
      throw ArgumentError('Concord request too large');
    }
    final header = ByteData(4)..setUint32(0, bytes.length, Endian.little);
    _socket!
      ..add(header.buffer.asUint8List())
      ..add(bytes);
  }

  @override
  void send(List<int> frame) {
    if (!sendTo(frame, 1)) throw StateError('Concord disconnected');
  }

  @override
  bool sendTo(List<int> frame, int generation) {
    if (!_ready || generation != 1) return false;
    _write(frame);
    return true;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _ready = false;
    _socket?.destroy();
    await _events.close();
    await _frames.close();
  }
}
