enum InstallationOperation { installerUpdate, autostart, protocolRegistration }

final class InstallationOperations {
  final bool portable;

  const InstallationOperations({required this.portable});

  bool allows(InstallationOperation operation) => !portable;

  Future<T> run<T>(
    InstallationOperation operation,
    Future<T> Function() action, {
    required T skipped,
  }) async {
    if (!allows(operation)) return skipped;
    return action();
  }
}
