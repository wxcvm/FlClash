import 'package:fl_clash/bootstrap.dart';
import 'package:fl_clash/common/boot_record.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

const _ready = Config(
  currentProfileId: 42,
  themeProps: defaultThemeProps,
  patchClashConfig: PatchClashConfig(
    externalController: ExternalControllerStatus.open,
    secret: 'fixture-secret',
  ),
);

void main() {
  test(
    'a healthy startup keeps the profile and controller credentials',
    () async {
      final result = await resolveStartupConfig(
        storedConfig: null,
        migrate: () async => _ready,
        evaluate: ({required int? profileId}) async {
          expect(profileId, 42);
          return const BootDecision();
        },
        save: (_) async => fail('Healthy startup must not rewrite preferences'),
      );

      expect(result.config, same(_ready));
      expect(result.boot.recovery, BootRecovery.none);
      expect(result.resetMixedPort, isNull);
    },
  );

  test('saves the migrated port before evaluating startup recovery', () async {
    const raw = {
      'patchClashConfig': {'mixed-port': 70000},
    };
    final events = <String>[];
    final result = await resolveStartupConfig(
      storedConfig: raw,
      migrate: () async {
        events.add('migrate');
        return _ready;
      },
      evaluate: ({required int? profileId}) async {
        expect(profileId, _ready.currentProfileId);
        events.add('boot');
        return const BootDecision();
      },
      save: (config) async {
        expect(config.patchClashConfig.mixedPort, defaultMixedPort);
        events.add('save');
        return true;
      },
    );

    expect(events, ['migrate', 'save', 'boot']);
    expect(result.resetMixedPort, 70000);
  });

  test(
    'clears the failed profile without replacing the controller secret',
    () async {
      final writes = <Config>[];
      const recovery = BootDecision(
        recovery: BootRecovery.clearProfile,
        failedProfileId: 42,
        failureCount: 2,
      );
      final result = await resolveStartupConfig(
        storedConfig: null,
        migrate: () async => _ready,
        evaluate: ({required int? profileId}) async {
          expect(profileId, recovery.failedProfileId);
          return recovery;
        },
        save: (config) async {
          writes.add(config);
          return true;
        },
      );

      expect(result.boot, same(recovery));
      expect(result.config, _ready.copyWith(currentProfileId: null));
      expect(writes, [result.config]);
    },
  );

  test(
    'persists controller authentication before a degraded boot proceeds',
    () async {
      final writes = <Config>[];
      final input = _ready.copyWith.patchClashConfig(secret: '');
      final result = await resolveStartupConfig(
        storedConfig: null,
        migrate: () async => input,
        evaluate: ({required int? profileId}) async =>
            const BootDecision(recovery: BootRecovery.skipAutoSetup),
        save: (config) async {
          writes.add(config);
          return true;
        },
      );

      expect(result.boot.isDegraded, isTrue);
      expect(result.config.currentProfileId, input.currentProfileId);
      expect(result.config.patchClashConfig.secret, hasLength(32));
      expect(writes, [result.config]);
    },
  );
}
