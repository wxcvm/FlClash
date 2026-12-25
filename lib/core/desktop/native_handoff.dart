import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'native_core.dart';
import 'native_proxy.dart';

typedef MihomoRunSetter = Future<bool> Function(bool running);

/// Coordinates the handoff of network listeners between Mihomo and a native
/// sing-box/Xray process. It does not guess native proxy ports or rewrite
/// native JSON configurations.
final class NativeCoreHandoff {
  final NativeCoreRuntime runtime;
  final bool restartHttpCoreOnCrash;
  final bool Function() isMihomoRunning;
  final MihomoRunSetter setMihomoRunning;
  final Future<void> Function() releaseMihomoProxy;
  final bool Function() useNativeSystemProxy;
  final bool Function() useMihomoTun;
  final Future<NativeHttpEndpoint?> Function(NativeCoreSpec) detectHttpEndpoint;
  final Future<NativeTunConfiguration?> Function(NativeCoreSpec) detectTun;
  final Future<bool?> Function(NativeTunConfiguration) verifyTun;
  final Future<bool> Function(NativeHttpEndpoint) isHttpPortAvailable;
  final Future<bool> Function(NativeHttpEndpoint) waitForHttpEndpoint;
  final Future<bool> Function(int) activateNativeProxy;
  final Future<void> Function() releaseNativeProxy;
  final StreamController<String> _messages =
      StreamController<String>.broadcast();
  final StreamController<bool> _busyChanges =
      StreamController<bool>.broadcast();

  late final StreamSubscription<NativeCoreExit> _exitSubscription;
  bool _busy = false;
  bool _restoreMihomo = false;
  bool Function()? _restoreAllowed;
  bool _unexpectedExit = false;
  bool _nativeProxyOwned = false;
  bool _nativeTunConfigured = false;
  ({NativeCoreSpec spec, NativeHttpEndpoint endpoint, Digest config})? _restart;
  bool _restartAttempted = false;

  NativeCoreHandoff({
    required this.runtime,
    this.restartHttpCoreOnCrash = false,
    required this.isMihomoRunning,
    required this.setMihomoRunning,
    required this.releaseMihomoProxy,
    this.useNativeSystemProxy = _noNativeProxy,
    this.useMihomoTun = _noNativeProxy,
    this.detectHttpEndpoint = detectNativeHttpEndpoint,
    this.detectTun = detectNativeTunConfiguration,
    this.verifyTun = _unverifiedTun,
    this.isHttpPortAvailable = isNativeHttpPortAvailable,
    this.waitForHttpEndpoint = waitForNativeHttpEndpoint,
    this.activateNativeProxy = _noNativeProxyActivation,
    this.releaseNativeProxy = _releaseNothing,
  }) {
    _exitSubscription = runtime.exits.listen((event) {
      if (event.expected) return;
      _unexpectedExit = true;
      if (!_busy) unawaited(_recoverAfterCrash());
    });
  }

  Stream<String> get messages => _messages.stream;

  Stream<bool> get busyChanges => _busyChanges.stream;

  bool get busy => _busy;

  void _setBusy(bool value) {
    _busy = value;
    if (!_busyChanges.isClosed) _busyChanges.add(value);
  }

  bool get hasMihomoToRestore => _restoreMihomo;

  bool get ownsNativeSystemProxy => _nativeProxyOwned;

  /// No child is active, but OS proxy cleanup or Mihomo restart is still due.
  bool get recoveryPending =>
      !_busy && !runtime.isRunning && (_restoreMihomo || _nativeProxyOwned);

  /// True while a running sing-box was launched with auto_route TUN.
  /// This is not an independent assertion of OS route or DNS health.
  bool get nativeTunConfigured => _nativeTunConfigured;

  bool get blocksMihomoStart =>
      _busy || runtime.isRunning || _nativeProxyOwned || _restoreMihomo;

  Future<void> activate(
    NativeCoreSpec spec, {
    bool Function()? stillWanted,
    bool Function()? shouldRestorePrevious,
  }) async {
    if (_busy || runtime.isRunning || _restoreMihomo || _nativeProxyOwned) {
      throw StateError('An external core is active or switching');
    }
    _setBusy(true);
    void verifyWanted() {
      if (stillWanted?.call() == false) {
        throw StateError('Connection settings changed');
      }
    }

    try {
      // Reject an invalid configuration before taking down a working route.
      final config = await _fingerprint(spec);
      final validation = await runtime.validate(spec);
      if (!validation.valid) {
        throw StateError('${spec.kind.label}: ${validation.details}');
      }
      final wantsSystemProxy = useNativeSystemProxy();
      final tun = await detectTun(spec);
      if (isMihomoRunning() && useMihomoTun() && tun == null) {
        throw StateError(
          'The current Mihomo connection uses TUN. Select a sing-box '
          'auto_route TUN configuration before switching cores.',
        );
      }
      // A native auto-route TUN owns system routing itself. Do not also claim
      // the OS HTTP proxy even if the original Mihomo setting was enabled.
      final endpoint = wantsSystemProxy && tun == null
          ? await detectHttpEndpoint(spec)
          : null;
      if (wantsSystemProxy && endpoint == null && tun == null) {
        throw StateError(
          'Native config needs a loopback HTTP/mixed inbound or a sing-box '
          'auto_route TUN for system traffic',
        );
      }
      await _checkConfig(spec, config);
      verifyWanted();
      _restoreAllowed = shouldRestorePrevious;
      runtime.setNativeMode(true);
      try {
        if (isMihomoRunning()) {
          var stopped = false;
          try {
            stopped = await setMihomoRunning(false);
            if (!stopped) {
              throw StateError('Could not stop Mihomo network listeners');
            }
          } finally {
            _restoreMihomo = stopped || !isMihomoRunning();
          }
        }
        verifyWanted();
        await releaseMihomoProxy();
        verifyWanted();
        if (endpoint != null) {
          await _startProxy(spec, endpoint, config, verifyWanted: verifyWanted);
        } else {
          await runtime.start(spec);
          verifyWanted();
          await _checkConfig(spec, config);
          verifyWanted();
          if (!runtime.isRunning) {
            throw StateError('Native core exited at startup');
          }
        }
        if (tun != null) {
          // A core that exits immediately cannot be trusted to have set up
          // its TUN. The core itself still owns route creation and cleanup.
          await Future<void>.delayed(const Duration(milliseconds: 250));
          final routeEvidence = await verifyTun(tun);
          verifyWanted();
          if (!runtime.isRunning) {
            throw StateError('sing-box exited while starting native TUN');
          }
          if (routeEvidence == false) {
            throw StateError('Native TUN interface route was not detected');
          }
          if (routeEvidence == true) {
            _emit(
              'Native TUN interface route detected; connectivity unverified',
            );
          }
          _nativeTunConfigured = true;
          _emit(
            'sing-box TUN auto_route configured; actual system routing '
            'is managed by sing-box and is not independently verified',
          );
        } else if (endpoint != null) {
          _emit(
            '${spec.kind.label} system proxy active on 127.0.0.1:${endpoint.port}',
          );
        } else {
          _emit('${spec.kind.label} running without system proxy takeover');
        }
        // Only an HTTP endpoint whose readiness was verified is eligible for
        // automatic restart. Native TUN route health cannot be inferred here.
        _restart = endpoint == null
            ? null
            : (spec: spec, endpoint: endpoint, config: config);
        _restartAttempted = false;
        _restoreAllowed = null;
      } catch (error, stackTrace) {
        _clearRestartCandidate();
        // The external core failed: put the previous route back.
        if (runtime.isRunning) {
          if (!identical(runtime.activeSpec, spec)) {
            Error.throwWithStackTrace(error, stackTrace);
          }
          await runtime.stop();
        }
        _nativeTunConfigured = false;
        await _releaseProxy();
        await _restore();
        Error.throwWithStackTrace(error, stackTrace);
      }
    } finally {
      _setBusy(false);
      if (!runtime.isRunning && !_restoreMihomo && !_nativeProxyOwned) {
        runtime.setNativeMode(false);
        _restoreAllowed = null;
      }
      if (_unexpectedExit) unawaited(_recoverAfterCrash());
    }
  }

  Future<void> deactivate({bool restoreMihomo = true}) async {
    if (_busy) throw StateError('Core switching is already in progress');
    _setBusy(true);
    try {
      // Never re-enable Mihomo while the external process might still own TUN.
      await runtime.stop();
      _clearRestartCandidate();
      await _releaseProxy();
      _nativeTunConfigured = false;
      runtime.setNativeMode(false);
      if (!restoreMihomo) _restoreMihomo = false;
      await _restore();
      _unexpectedExit = false;
    } finally {
      _setBusy(false);
    }
  }

  Future<Digest> _fingerprint(NativeCoreSpec spec) =>
      sha256.bind(File(spec.absoluteConfigPath).openRead()).first;

  Future<void> _checkConfig(NativeCoreSpec spec, Digest expected) async {
    if (await _fingerprint(spec) != expected) {
      throw StateError('Native configuration changed during handoff');
    }
  }

  Future<void> _startProxy(
    NativeCoreSpec spec,
    NativeHttpEndpoint endpoint,
    Digest config, {
    void Function()? verifyWanted,
  }) async {
    if (!await isHttpPortAvailable(endpoint)) {
      throw StateError(
        '${spec.kind.label} HTTP port ${endpoint.port} remains occupied',
      );
    }
    await _checkConfig(spec, config);
    verifyWanted?.call();
    await runtime.start(spec);
    verifyWanted?.call();
    if (!await waitForHttpEndpoint(endpoint) || !runtime.isRunning) {
      throw StateError(
        '${spec.kind.label} HTTP proxy did not pass a traffic check',
      );
    }
    await _checkConfig(spec, config);
    verifyWanted?.call();
    if (!runtime.isRunning) {
      throw StateError('Native proxy exited before takeover');
    }
    _nativeProxyOwned = true;
    if (!await activateNativeProxy(endpoint.port) || !runtime.isRunning) {
      throw StateError('Could not activate native system proxy');
    }
    verifyWanted?.call();
  }

  Future<void> _releaseProxy() async {
    if (!_nativeProxyOwned) return;
    await releaseNativeProxy();
    _nativeProxyOwned = false;
  }

  Future<void> _restore() async {
    if (!_restoreMihomo || _restoreAllowed?.call() == false) {
      _restoreMihomo = false;
      _restoreAllowed = null;
      return;
    }
    runtime.setNativeMode(false);
    try {
      if (!await setMihomoRunning(true)) {
        throw StateError(
          'Mihomo could not be restarted after native core exit',
        );
      }
    } catch (_) {
      // Keep the failed handoff pending until an explicit retry succeeds.
      runtime.setNativeMode(true);
      rethrow;
    }
    _restoreMihomo = false;
    _restoreAllowed = null;
    _emit('Mihomo network listeners restored');
  }

  Future<void> _recoverAfterCrash() async {
    if (_busy || !_unexpectedExit || runtime.isRunning) return;
    _setBusy(true);
    // Consume this exit so a second unexpected exit during restart can be
    // handled after the current recovery completes.
    _unexpectedExit = false;
    try {
      final candidate = _restart;
      if (restartHttpCoreOnCrash && !_restartAttempted && candidate != null) {
        final spec = candidate.spec;
        _restartAttempted = true;
        _emit('${spec.kind.label} exited unexpectedly; retrying native core');
        try {
          await _releaseProxy();
          await _startProxy(spec, candidate.endpoint, candidate.config);
          _emit('${spec.kind.label} automatically restarted');
          return;
        } catch (error) {
          _emit('${spec.kind.label} restart failed: $error; restoring Mihomo');
          if (runtime.isRunning) await runtime.stop();
        }
      }
      await _releaseProxy();
      _nativeTunConfigured = false;
      runtime.setNativeMode(false);
      await _restore();
      _clearRestartCandidate();
    } catch (error) {
      _emit('Native core exited; Mihomo recovery failed: $error');
    } finally {
      _setBusy(false);
      if (_unexpectedExit && !runtime.isRunning) {
        unawaited(_recoverAfterCrash());
      }
    }
  }

  void _clearRestartCandidate() {
    _restart = null;
    _restartAttempted = false;
  }

  void _emit(String message) {
    if (!_messages.isClosed) _messages.add(message);
  }

  Future<void> close() async {
    await _exitSubscription.cancel();
    await _busyChanges.close();
    await _messages.close();
  }
}

bool _noNativeProxy() => false;

Future<bool> _noNativeProxyActivation(int _) async => false;

Future<void> _releaseNothing() async {}

Future<bool?> _unverifiedTun(NativeTunConfiguration _) async => null;
