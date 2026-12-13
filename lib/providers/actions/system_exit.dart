import 'dart:async';

typedef ExitStep = Future<void> Function();
typedef ExitHandoff = ({ExitStep begin, ExitStep commit});

final class SystemExitCoordinator {
  final Duration watchdogDuration;
  final ExitStep? restoreSystemProxy;
  final Duration restoreDeadline;
  final ExitStep closeWindow;
  final ExitStep closeCore;
  final ExitStep exitApplication;

  Future<void>? _operation;
  Future<void>? _applicationExitOperation;

  SystemExitCoordinator({
    required this.watchdogDuration,
    this.restoreSystemProxy,
    this.restoreDeadline = const Duration(seconds: 2),
    required this.closeWindow,
    required this.closeCore,
    required this.exitApplication,
  });

  Future<void> exit({
    required ExitStep cleanup,
    ExitHandoff? handoff,
    Duration? handoffTimeout,
  }) {
    final activeOperation = _operation;
    if (activeOperation != null) {
      if (handoff != null) {
        return Future.error(
          StateError('Application exit is already in progress'),
        );
      }
      return activeOperation;
    }
    final operation = _run(cleanup, handoff, handoffTimeout);
    _operation = operation;
    return operation;
  }

  Future<void> _run(
    ExitStep cleanup,
    ExitHandoff? handoff,
    Duration? handoffTimeout,
  ) async {
    if (handoff != null) {
      try {
        await Future<void>.sync(handoff.begin);
      } catch (_) {
        _operation = null;
        rethrow;
      }
    }
    Object? firstError;
    StackTrace? firstStackTrace;

    Future<void> runStep(ExitStep step) async {
      try {
        await step();
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
    }

    final restore = restoreSystemProxy;
    final restored = restore == null
        ? Future<void>.value()
        : runStep(() => Future<void>.sync(restore).timeout(restoreDeadline));
    final watchdog = Timer(
      handoff == null ? watchdogDuration : handoffTimeout ?? watchdogDuration,
      () {
        unawaited(
          restored.then((_) => _exitApplicationOnce()).catchError((_) {}),
        );
      },
    );
    try {
      await Future.wait([runStep(cleanup), restored]);
      if (handoff == null) {
        await runStep(closeWindow);
        await runStep(closeCore);
      } else {
        await runStep(closeCore);
        if (firstError == null && _applicationExitOperation == null) {
          await runStep(handoff.commit);
        }
        await runStep(closeWindow);
      }
    } finally {
      watchdog.cancel();
      await runStep(_exitApplicationOnce);
    }
    final error = firstError;
    if (error != null) {
      Error.throwWithStackTrace(error, firstStackTrace!);
    }
  }

  Future<void> _exitApplicationOnce() {
    final activeOperation = _applicationExitOperation;
    if (activeOperation != null) {
      return activeOperation;
    }
    final operation = Future<void>.sync(exitApplication);
    _applicationExitOperation = operation;
    return operation;
  }
}
