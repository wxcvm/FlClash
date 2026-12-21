import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/event.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/core/spill.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

final _utf8JsonDecoder = utf8.decoder.fuse(json.decoder);

Object? _decodeUtf8Json(Uint8List data) => _utf8JsonDecoder.convert(data);

Map<String, Object?> _decodeResponseOf((Uint8List, CoreResultModel?) request) {
  final (data, model) = request;
  final decoded = _decodeUtf8Json(data);
  return withResultModel(model, Map<String, Object?>.from(decoded as Map));
}

Future<Map<String, Object?>> _decodeResponse(
  Uint8List data,
  CoreResultModel? model,
) async {
  if (data.length < coreIsolateDecodeBytes) {
    return _decodeResponseOf((data, model));
  }
  return compute(_decodeResponseOf, (data, model));
}

abstract mixin class ServiceListener {
  void onServiceEvent(CoreEvent event) {}

  void onServiceStopped([ServiceStartFailure? failure]) {}
}

class Service {
  static Service? _instance;
  late MethodChannel methodChannel;
  static const _coreChannel = MethodChannel('$packageName/core');

  final ObserverList<ServiceListener> _listeners =
      ObserverList<ServiceListener>();

  // The process-wide Service singleton relays native status for the entire
  // app lifetime, including when no Android dashboard is mounted.
  final nativeStatus = ValueNotifier<AndroidNativeStatus?>(null);

  final nativeStatusUnavailable = ValueNotifier(false);

  int _commandRevision = 0;
  int _nativeStatusRevision = 0;

  bool get nativeOwnsRuntime => nativeStatus.value?.ownsRuntime == true;
  bool _startRequested = false;

  factory Service() {
    _instance ??= Service._internal();
    return _instance!;
  }

  Service._internal() {
    methodChannel = const MethodChannel('$packageName/service');
    methodChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'event':
          final methodCall = CoreMethodCall.fromJson(
            Map<String, Object?>.from(
              _decodeUtf8Json(call.arguments as Uint8List) as Map,
            ),
          );
          for (final event in coreEventsFromData(methodCall.arguments)) {
            _dispatch(
              'Core event ${event.type.name}',
              (listener) => listener.onServiceEvent(event),
            );
          }
          break;
        case 'nativeCoreStatusChanged':
          _nativeStatusRevision++;
          nativeStatusUnavailable.value = false;
          nativeStatus.value = AndroidNativeStatus.fromMap(
            Map<Object?, Object?>.from(call.arguments as Map),
          );
          break;
        case 'stopped':
          final report = call.arguments as Map<Object?, Object?>;
          // A report stamped before the newest command no longer describes it.
          if (report['revision'] != _commandRevision || !_startRequested) {
            break;
          }
          _startRequested = false;
          final failure = ServiceStartFailure.fromCode(report['failure']);
          _dispatch(
            'stop report',
            (listener) => listener.onServiceStopped(failure),
          );
          break;
        default:
          throw MissingPluginException();
      }
    });
  }

  Future<CoreMethodResponse> invokeMethod(
    CoreMethodCall call, {
    CoreResultModel? model,
  }) async {
    model ??= coreResultModelOf(call.method);
    if (nativeOwnsRuntime) {
      throw const CoreMethodException(
        code: 'core_unavailable',
        message: 'Mihomo is unavailable while a native VPN owns the runtime',
      );
    }
    final data = await _coreChannel.invokeMethod<Uint8List>(
      'invokeMethod',
      json.encode(call),
    );
    if (data == null) {
      throw CoreMethodException(
        code: 'no_response',
        message: 'Core did not answer ${call.method.wireName}',
      );
    }
    return resolveSpilledResponse(
      CoreMethodResponse.fromJson(await _decodeResponse(data, model)),
      model: model,
    );
  }

  void _dispatch(String label, void Function(ServiceListener) deliver) {
    for (final listener in List.of(_listeners)) {
      try {
        deliver(listener);
      } catch (error) {
        commonPrint.log(
          'Unable to dispatch Android $label: $error',
          logLevel: LogLevel.error,
        );
      }
    }
  }

  Future<bool> takeQuickStart() async =>
      await methodChannel.invokeMethod<bool>('takeQuickStart') ?? false;

  Future<AndroidNativeStatus> getNativeStatus() async {
    final revision = ++_nativeStatusRevision;
    final command = _commandRevision;
    bool current() =>
        revision == _nativeStatusRevision && command == _commandRevision;
    try {
      final data = await methodChannel
          .invokeMapMethod<Object?, Object?>('nativeCoreStatus')
          .timeout(const Duration(seconds: 3));
      final status = AndroidNativeStatus.fromMap(data ?? const {});
      if (!current()) return nativeStatus.value ?? status;
      nativeStatusUnavailable.value = false;
      nativeStatus.value = status;
      return status;
    } catch (_) {
      if (current()) nativeStatusUnavailable.value = true;
      rethrow;
    }
  }

  Future<void> _refreshNativeStatusAfterCommand(int revision) async {
    if (revision != _commandRevision) return;
    try {
      final status = await getNativeStatus();
      if (revision == _commandRevision) {
        _startRequested = status.engine != 'idle' || status.nativeOwner;
      }
    } catch (error) {
      commonPrint.log(
        'Unable to refresh Android core status after a command: $error',
        logLevel: LogLevel.warning,
      );
    }
  }

  Future<void> startNativeQuality(String tag) async {
    await methodChannel.invokeMethod<bool>('startNativeQuality', {'tag': tag});
  }

  Future<Map<String, dynamic>> getNativeQuality() async {
    final data = await methodChannel.invokeMethod<String>(
      'nativeQualitySnapshot',
    );
    return Map<String, dynamic>.from(jsonDecode(data ?? '{}') as Map);
  }

  Future<void> cancelNativeQuality() async {
    await methodChannel.invokeMethod<bool>('cancelNativeQuality');
  }

  Future<Map<String, dynamic>> getNativeStatusSnapshot() async {
    final json = await methodChannel.invokeMethod<String>(
      'nativeStatusSnapshot',
    );
    return Map<String, dynamic>.from(jsonDecode(json ?? '{}') as Map);
  }

  Future<String> concordCommand(
    int startedAt,
    String method,
    String argument,
  ) async {
    final current = nativeStatus.value;
    if (current?.engine != 'concord' ||
        current?.state != 'STARTED' ||
        current?.startedAt != startedAt ||
        nativeStatusUnavailable.value) {
      throw StateError('Concord session ended');
    }
    final result = await methodChannel.invokeMethod<String>('concordCommand', {
      'startedAt': startedAt,
      'method': method,
      'argument': argument,
    });
    final latest = nativeStatus.value;
    if (latest?.startedAt != startedAt ||
        latest?.state != 'STARTED' ||
        latest?.engine != 'concord' ||
        nativeStatusUnavailable.value ||
        result == null) {
      throw StateError('Concord session changed');
    }
    return result;
  }

  Future<Map<String, dynamic>> getNativeSnapshot() async {
    final json = await methodChannel.invokeMethod<String>('nativeSnapshot');
    return Map<String, dynamic>.from(jsonDecode(json ?? '{}') as Map);
  }

  Future<void> resetNativeNetwork() async {
    await methodChannel.invokeMethod<bool>('resetNativeNetwork');
  }

  Future<void> selectNativeOutbound(
    String group,
    String tag, {
    int generation = -1,
  }) async {
    await methodChannel.invokeMethod<bool>('selectNativeOutbound', {
      'group': group,
      'tag': tag,
      'generation': generation,
    });
  }

  Future<void> testNativeOutbound(String tag) async {
    await methodChannel.invokeMethod<bool>('testNativeOutbound', {'tag': tag});
  }

  Future<String> validateNativeCore(String path) async =>
      await methodChannel.invokeMethod<String>('validateNativeCore', {
        'path': path,
      }) ??
      '';

  Future<AndroidNativeStartResult> startNativeCore(
    String path, {
    bool allowFallback = false,
  }) async {
    final revision = ++_commandRevision;
    _startRequested = true;
    try {
      final data = await methodChannel.invokeMapMethod<Object?, Object?>(
        'startNativeCore',
        {'path': path, 'revision': revision, 'allowFallback': allowFallback},
      );
      return AndroidNativeStartResult.fromMap(data ?? const {});
    } finally {
      await _refreshNativeStatusAfterCommand(revision);
    }
  }

  Future<bool> startMihomoCore() async {
    final revision = ++_commandRevision;
    _startRequested = true;
    try {
      return await methodChannel.invokeMethod<bool>('startMihomoCore', {
            'revision': revision,
          }) ??
          false;
    } finally {
      await _refreshNativeStatusAfterCommand(revision);
    }
  }

  Future<bool> stopNativeCore() async {
    final revision = ++_commandRevision;
    _startRequested = false;
    try {
      return await methodChannel.invokeMethod<bool>('stopNativeCore', {
            'revision': revision,
          }) ??
          false;
    } finally {
      await _refreshNativeStatusAfterCommand(revision);
    }
  }

  Future<bool> start() async {
    _startRequested = true;
    return await methodChannel.invokeMethod<bool>(
          'start',
          ++_commandRevision,
        ) ??
        false;
  }

  Future<bool> stop() async {
    _startRequested = false;
    return await methodChannel.invokeMethod<bool>('stop', ++_commandRevision) ??
        false;
  }

  Future<String> init() async {
    final error = await methodChannel.invokeMethod<String>('init') ?? '';
    if (error.isEmpty) await getNativeStatus();
    return error;
  }

  Future<String> syncState(SharedState state) async {
    return await methodChannel.invokeMethod<String>(
          'syncState',
          json.encode(state),
        ) ??
        '';
  }

  Future<bool> shutdown() async {
    return await methodChannel.invokeMethod<bool>('shutdown') ?? true;
  }

  Future<DateTime?> getRunTime() async {
    final ms = await methodChannel.invokeMethod<int>('getRunTime') ?? 0;
    if (ms == 0) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }

  bool get hasListeners {
    return _listeners.isNotEmpty;
  }

  void addListener(ServiceListener listener) {
    _listeners.add(listener);
  }

  void removeListener(ServiceListener listener) {
    _listeners.remove(listener);
  }
}

class AndroidNativeStatus {
  const AndroidNativeStatus({
    this.concordAvailable = false,
    required this.available,
    required this.engine,
    required this.nativeOwner,
    required this.state,
    this.startedAt = 0,
    this.mihomoSuspended = false,
    this.sdk = 0,
  });

  factory AndroidNativeStatus.fromMap(Map<Object?, Object?> data) =>
      AndroidNativeStatus(
        concordAvailable: data['concordAvailable'] == true,
        sdk: (data['sdk'] as num?)?.toInt() ?? 0,
        available: data['available'] == true,
        engine: data['engine'] as String? ?? 'idle',
        nativeOwner: data['nativeOwner'] == true,
        state: data['state'] as String? ?? 'STOPPED',
        startedAt: (data['startedAt'] as num?)?.toInt() ?? 0,
        mihomoSuspended: data['mihomoSuspended'] == true,
      );

  final bool available;
  final String engine;
  final bool nativeOwner;
  final String state;
  final int startedAt;
  final bool mihomoSuspended;
  final int sdk;

  final bool concordAvailable;
  bool get nativeEngine => engine == 'sing-box' || engine == 'concord';

  bool get ownsRuntime => nativeEngine || nativeOwner || mihomoSuspended;
}

enum AndroidNativeStartFailure {
  config,
  unavailable,
  stopFirst,
  handoff,
  preflight,
  superseded,
  permission,
  start,
  unknown;

  static AndroidNativeStartFailure fromWire(Object? value) => switch (value) {
    'config' => config,
    'unavailable' => unavailable,
    'stopFirst' => stopFirst,
    'handoff' => handoff,
    'preflight' => preflight,
    'superseded' => superseded,
    'permission' => permission,
    'start' => start,
    _ => unknown,
  };

  String describe(AppLocalizations l) => switch (this) {
    config => l.engineAndroidMissingConfig,
    unavailable => l.engineMissing,
    stopFirst => l.engineStopFirst,
    handoff => l.engineAndroidHandoff,
    superseded => l.engineUpdated,
    permission => l.engineVpn,
    preflight => l.engineAndroidPreflightFailed,
    start => l.engineAndroidStartFailed,
    unknown => l.engineRejected,
  };
}

class AndroidNativeStartResult {
  const AndroidNativeStartResult({
    required this.started,
    required this.restoredMihomo,
    required this.failure,
  });

  factory AndroidNativeStartResult.fromMap(Map<Object?, Object?> data) =>
      AndroidNativeStartResult(
        started: data['started'] == true,
        restoredMihomo: data['restoredMihomo'] == true,
        failure: AndroidNativeStartFailure.fromWire(data['failureKind']),
      );

  final bool started;
  final bool restoredMihomo;
  final AndroidNativeStartFailure failure;
}

Service? get service => system.isAndroid ? Service() : null;
