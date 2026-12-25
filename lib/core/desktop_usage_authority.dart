import 'usage_counter_source.dart';

typedef DesktopUsageProcess = ({String sessionId, int connectionGeneration});

typedef DesktopUsageListenerAck = ({
  DesktopUsageProcess process,
  int generation,
});

UsageSourceIdentity? desktopMihomoUsageIdentity({
  required DesktopUsageProcess? connectedProcess,
  required DesktopUsageListenerAck? settledListener,
  required int listenerGeneration,
  required bool listenerTransitionPending,
  required bool nativeOwnershipBlocked,
}) {
  if (connectedProcess == null ||
      settledListener == null ||
      listenerTransitionPending ||
      nativeOwnershipBlocked ||
      connectedProcess.sessionId.isEmpty ||
      connectedProcess.connectionGeneration <= 0 ||
      listenerGeneration <= 0 ||
      settledListener.process != connectedProcess ||
      settledListener.generation != listenerGeneration) {
    return null;
  }
  return (
    engine: 'mihomo',
    epoch:
        'desktop:${connectedProcess.sessionId}:'
        '${connectedProcess.connectionGeneration}:$listenerGeneration',
    android: false,
  );
}
