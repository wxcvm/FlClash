import 'package:fl_clash/core/desktop_usage_authority.dart';
import 'package:flutter_test/flutter_test.dart';

const process = (sessionId: 'session', connectionGeneration: 1);
const acknowledged = (process: process, generation: 1);

void main() {
  test('requires current process and settled listener acknowledgement', () {
    expect(
      desktopMihomoUsageIdentity(
        connectedProcess: process,
        settledListener: acknowledged,
        listenerGeneration: 1,
        listenerTransitionPending: false,
        nativeOwnershipBlocked: false,
      ),
      (engine: 'mihomo', epoch: 'desktop:session:1:1', android: false),
    );
    for (final absent in [null, acknowledged]) {
      expect(
        desktopMihomoUsageIdentity(
          connectedProcess: absent == null ? process : null,
          settledListener: absent,
          listenerGeneration: 1,
          listenerTransitionPending: false,
          nativeOwnershipBlocked: false,
        ),
        isNull,
      );
    }
  });

  test(
    'rejects stale acknowledgement after process or listener replacement',
    () {
      for (final changed in [
        (sessionId: 'replacement', connectionGeneration: 1),
        (sessionId: 'session', connectionGeneration: 2),
      ]) {
        expect(
          desktopMihomoUsageIdentity(
            connectedProcess: changed,
            settledListener: acknowledged,
            listenerGeneration: 1,
            listenerTransitionPending: false,
            nativeOwnershipBlocked: false,
          ),
          isNull,
        );
      }
      expect(
        desktopMihomoUsageIdentity(
          connectedProcess: process,
          settledListener: acknowledged,
          listenerGeneration: 2,
          listenerTransitionPending: false,
          nativeOwnershipBlocked: false,
        ),
        isNull,
      );
      expect(
        desktopMihomoUsageIdentity(
          connectedProcess: process,
          settledListener: (process: process, generation: 2),
          listenerGeneration: 2,
          listenerTransitionPending: false,
          nativeOwnershipBlocked: false,
        ),
        (engine: 'mihomo', epoch: 'desktop:session:1:2', android: false),
      );
    },
  );

  test(
    'pending listener or native ownership invalidates otherwise valid proof',
    () {
      for (final pending in [false, true]) {
        for (final nativeBlocked in [false, true]) {
          if (!pending && !nativeBlocked) continue;
          expect(
            desktopMihomoUsageIdentity(
              connectedProcess: process,
              settledListener: acknowledged,
              listenerGeneration: 1,
              listenerTransitionPending: pending,
              nativeOwnershipBlocked: nativeBlocked,
            ),
            isNull,
          );
        }
      }
    },
  );

  test('rejects malformed identities and generations', () {
    for (final invalid in [
      (sessionId: '', connectionGeneration: 1),
      (sessionId: 'session', connectionGeneration: 0),
      (sessionId: 'session', connectionGeneration: -1),
    ]) {
      expect(
        desktopMihomoUsageIdentity(
          connectedProcess: invalid,
          settledListener: (process: invalid, generation: 1),
          listenerGeneration: 1,
          listenerTransitionPending: false,
          nativeOwnershipBlocked: false,
        ),
        isNull,
      );
    }
    expect(
      desktopMihomoUsageIdentity(
        connectedProcess: process,
        settledListener: (process: process, generation: 0),
        listenerGeneration: 0,
        listenerTransitionPending: false,
        nativeOwnershipBlocked: false,
      ),
      isNull,
    );
  });
}
