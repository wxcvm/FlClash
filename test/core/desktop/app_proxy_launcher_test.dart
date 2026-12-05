import 'dart:io';

import 'package:fl_clash/core/desktop/app_proxy_launcher.dart';
import 'package:flutter_test/flutter_test.dart';

AppProxyEntry app({
  String id = '0123456789abcdef0123456789abcdef',
  String executable = r'C:\Program Files\Example\client.exe',
  AppProxyMode mode = AppProxyMode.environment,
  AppProxyRoute route = AppProxyRoute.mihomo,
}) => AppProxyEntry(
  id: id,
  name: 'Example',
  executable: executable,
  mode: mode,
  route: route,
);

void main() {
  test(
    'serializes concurrent edits, reloads routes and removes only the selected entry',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'app-proxy-store-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = AppProxyStore(() async => directory);
      final native = app(
        id: '1123456789abcdef0123456789abcdef',
        route: AppProxyRoute.native,
      );
      await Future.wait([store.save(app()), store.save(native)]);
      final reload = AppProxyStore(() async => directory);
      expect((await reload.read()).map((entry) => entry.route), [
        AppProxyRoute.mihomo,
        AppProxyRoute.native,
      ]);
      final edited = app(
        mode: AppProxyMode.chromium,
        route: AppProxyRoute.independent,
      );
      await store.save(edited);
      expect((await reload.read()).first.toJson(), edited.toJson());
      await store.remove(native.id);
      expect((await reload.read()).single.id, edited.id);
    },
  );

  test('invalid storage is reported and never silently replaced', () async {
    final directory = await Directory.systemTemp.createTemp(
      'app-proxy-invalid-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final store = AppProxyStore(() async => directory);
    final file = File.fromUri(directory.uri.resolve('app-proxy-launcher.json'));
    await file.writeAsString('{"version":6,"apps":[]}');
    await expectLater(store.save(app()), throwsFormatException);
    expect(await file.readAsString(), '{"version":6,"apps":[]}');
  });

  test(
    'local executable entries reject network shares, commands and device paths',
    () {
      for (final invalid in [
        r'\\server\share\client.exe',
        r'C:\Apps\client.cmd',
        r'C:\Apps\client.exe:stream',
        r'\\?\C:\Apps\client.exe',
        'client.exe',
      ]) {
        expect(app(executable: invalid).isValid, isFalse, reason: invalid);
      }
      expect(app().isValid, isTrue);
    },
  );

  test(
    'passes proxy settings only to the child and uses an isolated Chromium profile',
    () async {
      final args = <List<String>>[];
      final routes = <AppProxyRoute>[];
      final envs = <Map<String, String>>[];
      const profileRoot = r'C:\Data\Proxy Profiles';
      final launcher = AppProxyLauncher(
        isElevated: () => false,
        fileExists: (_) async => true,
        appRunning: (_) async => false,
        portListening: (port) async => port == 17891,
        start: (exe, arguments, environment) async {
          expect(exe, app().executable);
          args.add(arguments);
          envs.add(environment);
        },
      );
      Future<AppProxyTarget?> resolve(AppProxyRoute route) async {
        routes.add(route);
        return AppProxyTarget(17891, () => true);
      }

      for (final entry in [
        app(),
        app(mode: AppProxyMode.chromium, route: AppProxyRoute.independent),
      ]) {
        expect(
          await launcher.launch(
            entry,
            selectTarget: resolve,
            profileRoot: profileRoot,
            isAllowed: () => true,
          ),
          AppProxyLaunchResult.requested,
        );
      }
      expect(routes, [AppProxyRoute.mihomo, AppProxyRoute.independent]);
      expect(args.first, isEmpty);
      expect(args.last, [
        '--proxy-server=http://127.0.0.1:17891',
        '--proxy-bypass-list=localhost;127.0.0.1;[::1]',
        '--user-data-dir=$profileRoot\\${app().id}',
      ]);
      expect(envs.last, {
        'HTTP_PROXY': 'http://127.0.0.1:17891',
        'HTTPS_PROXY': 'http://127.0.0.1:17891',
        'ALL_PROXY': 'http://127.0.0.1:17891',
        'NO_PROXY': 'localhost,127.0.0.1,::1',
      });
    },
  );

  test(
    'does not activate a singleton or launch after the target changes',
    () async {
      var isRunning = true;
      var current = true;
      var targetLookups = 0;
      final launcher = AppProxyLauncher(
        isElevated: () => false,
        fileExists: (_) async => true,
        appRunning: (_) async => isRunning,
        portListening: (_) async {
          current = false;
          return true;
        },
        start: (_, _, _) async => fail('No child may launch'),
      );
      Future<AppProxyLaunchResult> launch() => launcher.launch(
        app(),
        selectTarget: (_) async {
          targetLookups++;
          return AppProxyTarget(7890, () => current);
        },
        profileRoot: r'C:\Profiles',
        isAllowed: () => true,
      );
      expect(await launch(), AppProxyLaunchResult.alreadyRunning);
      expect(targetLookups, 0);
      isRunning = false;
      expect(await launch(), AppProxyLaunchResult.unavailable);
      expect(targetLookups, 1);
    },
  );
}
