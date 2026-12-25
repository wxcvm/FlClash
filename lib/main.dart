import 'dart:async';
import 'dart:io';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/pages/error.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_api/rust_api.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'application.dart';
import 'bootstrap.dart';
import 'common/app_data.dart';
import 'common/common.dart';
import 'common/preferences_store.dart';
import 'common/portable_data_root.dart';
import 'common/portable_startup_failure.dart';
import 'common/startup_root_gate.dart';
import 'common/windows_portable_storage.dart';
import 'common/window.dart';
import 'common/windows_update.dart';
import 'manager/held_escape_guard.dart';

void main(List<String> args) {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      final storage = await prepareWindowsPortableStorage(args);
      if (storage.mode == StartupRootMode.rejected) {
        exitPortableStartup(storage.failure);
      }
      final portable = storage.mode == StartupRootMode.portable;
      FlutterError.onError = (details) {
        Future.microtask(() {
          commonPrint.log(
            'exception: ${details.exception} stack: ${details.stack}',
            logLevel: LogLevel.warning,
          );
        });
      };
      try {
        if (Platform.isWindows || Platform.isLinux) {
          SharedPreferencesStorePlatform.instance = AtomicFilePreferencesStore(
            appPath.sharedPreferencesPath,
          );
        }
        await RustLib.init();
        final version = await system.init();
        final resume = safeModeBuild || portable
            ? null
            : await WindowsUpdateResume.load(args);
        final container = await bootstrap.init(version, updateResume: resume);
        await FlClashHttpOverrides.trustCoreRoots();
        HttpOverrides.global = FlClashHttpOverrides(container);
        request.attach(container.read);
        runApp(
          HeldEscapeGuard(
            child: UncontrolledProviderScope(
              container: container,
              child: const Application(),
            ),
          ),
        );
      } catch (e, s) {
        if (portable) exitPortableStartup(PortableRootStatus.invalid);
        runApp(HeldEscapeGuard(child: initFailureApp(e, s)));
        unawaited(window?.showInitFailure(onExit: _exitAfterInitFailure));
      }
    },
    (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
    },
  );
}

@visibleForTesting
Widget initFailureApp(Object error, StackTrace stack) {
  commonPrint.log('Startup failed: $error\n$stack', logLevel: LogLevel.error);
  return InitErrorApp(
    error: error,
    stack: stack,
    onClearData: clearAppData,
    onExit: _exitAfterInitFailure,
  );
}

Future<void> _exitAfterInitFailure() async {
  await system.exit();
  window?.forceExit();
}
