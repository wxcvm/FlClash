class AndroidNativeStatus {
  const AndroidNativeStatus({
    required this.available,
    required this.engine,
    required this.nativeOwner,
    required this.state,
    this.startedAt = 0,
    this.mihomoSuspended = false,
    this.sdk = 0,
    this.concordAdmission = 'unavailable',
  });

  factory AndroidNativeStatus.fromMap(Map<Object?, Object?> data) =>
      AndroidNativeStatus(
        sdk: (data['sdk'] as num?)?.toInt() ?? 0,
        available: data['available'] == true,
        concordAdmission:
            data['engine'] is String &&
                data['state'] is String &&
                data['concordAdmission'] is String
            ? data['concordAdmission']! as String
            : 'unavailable',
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
  final String concordAdmission;

  bool get concordInstalled =>
      sdk >= 29 &&
      const {
        'ready',
        'notReady',
        'vpnDisabled',
        'incompatible',
      }.contains(concordAdmission);

  bool get isConcord => engine == 'concord';

  bool get ownsRuntime =>
      isConcord || engine == 'sing-box' || nativeOwner || mihomoSuspended;
}
