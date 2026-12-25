import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/portable_filesystem.dart';
import 'package:fl_clash/common/portable_startup.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Keeps two processes off one data directory. Raising the running window is
/// the platform's job: LaunchServices reopen, GApplication activation, or the
/// rust_api hand-off in the Windows runner.
class SingleInstanceLock {
  static SingleInstanceLock? _instance;
  RandomAccessFile? _accessFile;
  PortableDataLease? _portableLease;
  String? _portableLockPath;
  bool _acquiring = false;

  SingleInstanceLock._internal();

  factory SingleInstanceLock() {
    _instance ??= SingleInstanceLock._internal();
    return _instance!;
  }

  @visibleForTesting
  static Future<String> Function() resolvePath = () => appPath.lockFilePath;

  bool adoptPortable(StartupDataSelection selection) {
    final lease = selection.lease;
    if (_acquiring ||
        _accessFile != null ||
        _portableLease != null ||
        !selection.portable ||
        lease == null ||
        lease.isReleased ||
        !p.isAbsolute(selection.root)) {
      return false;
    }
    _portableLease = lease;
    _portableLockPath = p.join(selection.root, portableLockFileName);
    return true;
  }

  Future<bool> acquire() async {
    if (_acquiring) return false;
    _acquiring = true;
    final portableLease = _portableLease;
    final portablePath = _portableLockPath;
    try {
      final lockFilePath = await resolvePath();
      if (portableLease != null) {
        return identical(portableLease, _portableLease) &&
            !portableLease.isReleased &&
            p.equals(lockFilePath, portablePath!);
      }
      final lockFile = File(lockFilePath);
      await lockFile.create();
      _accessFile = await lockFile.open(mode: FileMode.write);
      await _accessFile?.lock();
      return true;
    } catch (e) {
      commonPrint.log(
        'single instance lock acquire failed ${e.toString()}',
        logLevel: LogLevel.warning,
      );
      return false;
    } finally {
      _acquiring = false;
    }
  }

  Future<void> release() async {
    final lease = _portableLease;
    if (lease != null) {
      await lease.release();
      _portableLease = null;
      _portableLockPath = null;
    }
    await _accessFile?.close();
    _accessFile = null;
  }
}

final singleInstanceLock = SingleInstanceLock();
