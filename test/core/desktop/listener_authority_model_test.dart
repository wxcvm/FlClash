import 'dart:async';

import 'package:fl_clash/core/desktop/lifecycle.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

typedef _Attempt = ({int intent, DesktopCoreSession session});
typedef _Receipt = ({int requestGeneration, int replyGeneration});

final class _AcknowledgedRunModel {
  _AcknowledgedRunModel(this.currentSession);

  final DesktopCoreSession? Function() currentSession;
  int _intent = 0;
  _Attempt? _lease;

  _Attempt? get lease {
    final lease = _lease;
    return lease != null && identical(lease.session, currentSession())
        ? lease
        : null;
  }

  void invalidate() {
    _intent++;
    _lease = null;
  }

  Future<void> start(Future<_Receipt> Function() send) async {
    invalidate();
    final session = currentSession();
    if (session == null) return;
    final attempt = (intent: _intent, session: session);
    final receipt = await send();
    if (_intent != attempt.intent ||
        !identical(currentSession(), attempt.session) ||
        receipt.requestGeneration != session.connectionGeneration ||
        receipt.replyGeneration != session.connectionGeneration) {
      return;
    }
    _lease = attempt;
  }
}

void main() {
  late FakeDesktopCoreTransport transport;
  late FakeLauncher direct;
  late MutableLauncherResolver resolver;
  late DesktopCoreLifecycle lifecycle;
  late _AcknowledgedRunModel model;

  setUp(() async {
    transport = FakeDesktopCoreTransport();
    direct = FakeLauncher(owner: CoreProcessOwner.direct, pid: 42);
    resolver = MutableLauncherResolver(direct);
    lifecycle = DesktopCoreLifecycle(
      transport: transport,
      launcherResolver: resolver,
      verifyPeerPid: true,
      sessionIdFactory: () => direct.lease.sessionId,
    );
    final startup = lifecycle.start();
    transport.ready();
    await direct.started;
    transport.connect(pid: 42, generation: 1);
    await startup;
    model = _AcknowledgedRunModel(() {
      final state = lifecycle.state;
      return state is DesktopCoreRunning &&
              state.session.connectionGeneration ==
                  transport.connection?.generation
          ? state.session
          : null;
    });
  });

  tearDown(() async {
    final closing = lifecycle.close();
    final connection = transport.connection;
    if (connection != null) transport.disconnect(connection.generation);
    await closing;
  });

  Future<_Receipt> ack(int generation) async =>
      (requestGeneration: generation, replyGeneration: generation);

  test(
    'acknowledged current session establishes an observation lease',
    () async {
      expect(model.lease, isNull);
      await model.start(() => ack(1));
      expect(model.lease?.session.pid, 42);
    },
  );

  test('delayed reply after stop intent does not establish a lease', () async {
    final reply = Completer<_Receipt>();
    final pending = model.start(() => reply.future);
    model.invalidate();
    reply.complete(await ack(1));
    await pending;
    expect(model.lease, isNull);
  });

  test('failed start clears the previous acknowledgement', () async {
    await model.start(() => ack(1));
    expect(model.lease, isNotNull);
    await expectLater(
      model.start(() async => throw StateError('fake failure')),
      throwsStateError,
    );
    expect(model.lease, isNull);
  });

  test(
    'suspend and resume on same process create distinct intent leases',
    () async {
      await model.start(() => ack(1));
      final prior = model.lease!;
      model.invalidate();
      expect(model.lease, isNull);
      final reply = Completer<_Receipt>();
      final resume = model.start(() => reply.future);
      expect(model.lease, isNull);
      reply.complete(await ack(1));
      await resume;
      expect(model.lease!.session, same(prior.session));
      expect(model.lease!.intent, greaterThan(prior.intent));
    },
  );

  test(
    'process restart rejects delayed acknowledgement from old session',
    () async {
      final reply = Completer<_Receipt>();
      final pending = model.start(() => reply.future);
      final next = FakeLauncher(owner: CoreProcessOwner.direct, pid: 84);
      resolver.launcher = next;
      final restart = lifecycle.restart();
      await direct.lease.stopStarted;
      transport.disconnect(1);
      await next.started;
      transport.connect(pid: 84, generation: 2);
      await restart;
      reply.complete(await ack(1));
      await pending;
      expect(model.lease, isNull);
      await model.start(() => ack(2));
      expect(model.lease?.session.pid, 84);
    },
  );

  test(
    'different acknowledgement generation is not current authority',
    () async {
      await model.start(() async => (requestGeneration: 1, replyGeneration: 2));
      expect(model.lease, isNull);
      await model.start(() async => (requestGeneration: 2, replyGeneration: 1));
      expect(model.lease, isNull);
    },
  );

  test('live connection loss immediately invalidates readback', () async {
    await model.start(() => ack(1));
    expect(model.lease, isNotNull);
    transport.disconnect(1);
    expect(model.lease, isNull);
  });

  test(
    'stale disconnect event does not invalidate current generation',
    () async {
      await model.start(() => ack(1));
      transport.disconnect(0);
      await pumpEventQueue();
      expect(model.lease, isNotNull);
    },
  );

  test('obsolete start reply cannot replace later acknowledgement', () async {
    final reply = Completer<_Receipt>();
    final first = model.start(() => reply.future);
    await model.start(() => ack(1));
    final latest = model.lease;
    reply.complete(await ack(1));
    await first;
    expect(model.lease, latest);
  });
}
