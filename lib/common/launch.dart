import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:rust_api/rust_api.dart' as rust_api;

import 'constant.dart';
import 'installation_operations.dart';
import 'path.dart';
import 'system.dart';

abstract interface class AutostartEntry {
  Future<bool> isEnabled();

  Future<bool> setEnabled(bool enabled);
}

class _SystemAutostartEntry implements AutostartEntry {
  const _SystemAutostartEntry();

  @override
  Future<bool> isEnabled() => rust_api.isAutostartEnabled(
    id: appName,
    executable: Platform.resolvedExecutable,
  );

  @override
  Future<bool> setEnabled(bool enabled) => rust_api.setAutostart(
    id: appName,
    displayName: appName,
    executable: Platform.resolvedExecutable,
    enabled: enabled,
  );
}

class AutoLaunch {
  static AutoLaunch? _instance;

  AutoLaunch._internal();

  factory AutoLaunch() {
    _instance ??= AutoLaunch._internal();
    return _instance!;
  }

  @visibleForTesting
  static AutostartEntry entry = const _SystemAutostartEntry();

  InstallationOperations get _operations =>
      InstallationOperations(portable: AppPath.isPortable);

  Future<bool> get isEnable => _operations.run(
    InstallationOperation.autostart,
    entry.isEnabled,
    skipped: false,
  );

  Future<bool> enable() => _operations.run(
    InstallationOperation.autostart,
    () => entry.setEnabled(true),
    skipped: false,
  );

  Future<bool> disable() => _operations.run(
    InstallationOperation.autostart,
    () => entry.setEnabled(false),
    skipped: false,
  );

  Future<void> _update = Future.value();

  /// The bridge runs each call on its own worker, so an update waits for the
  /// write of the one before it rather than reading the entry around it.
  Future<void> updateStatus(bool isAutoLaunch) {
    if (kDebugMode || !_operations.allows(InstallationOperation.autostart)) {
      return Future.value();
    }
    final update = _update.then((_) => _apply(isAutoLaunch));
    _update = update.then<void>((_) {}, onError: (Object _) {});
    return update;
  }

  Future<void> _apply(bool isAutoLaunch) async {
    if (await isEnable == isAutoLaunch) return;
    await (isAutoLaunch ? enable() : disable());
  }
}

final autoLaunch = system.isDesktop && !safeModeBuild ? AutoLaunch() : null;
