import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/network_ffi_models.dart';
import 'package:mobile/data/native/aurora_bluez_transport.dart';
import 'package:mobile/data/native/aurora_network_repository.dart';
import 'package:mobile/data/native/ble_transport.dart';
import 'package:mobile/domain/models/network_snapshot.dart';

import 'support/ble_lifecycle/fake_bluez_client.dart';
import 'support/ble_lifecycle/fake_clock.dart';
import 'support/ble_lifecycle/fake_network_client.dart';
import 'support/ble_lifecycle/fake_transport.dart';

void main() {
  late FakeClock clock;
  late FakeNetworkClient client;
  late FakeTransport radio;
  late AuroraNetworkRepository repository;

  setUp(() {
    clock = FakeClock();
    client = FakeNetworkClient();
    radio = FakeTransport(
      onEvent: (launch, event) => repository.onTransportEvent(launch, event),
    );
    repository = AuroraNetworkRepository.raw(
      network: client,
      radio: radio,
      clock: clock,
    );
  });

  Future<void> pumpUntil(
    bool Function() condition, [
    String reason = '',
  ]) async {
    for (var i = 0; i < 200 && !condition(); i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(condition(), isTrue, reason: reason);
  }

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  TransportCommand queuedSend(int session, String connection) {
    final command = client.makeSend(session, connection);
    client.enqueue(command);
    return command;
  }

  List<(TransportCommand, String?)> resultsOf(TransportCommandType type) =>
      client.completed.where((entry) => entry.$1.type == type).toList();

  test('repeated enable requests create a single launch', () async {
    final first = repository.setEnabled(true);
    final second = repository.setEnabled(true);
    await first;
    await second;

    expect(client.startCalls, 1, reason: 'Go Engine must start once');
    expect(radio.startCalls, 1);
    expect(client.session, 1);
  });

  test(
    'STOP during START cancels the launch; late completion stays off',
    () async {
      radio.startGate = Deferred();
      final startFuture = repository.setEnabled(true);
      // Register the expectation immediately: the cancelled call is expected
      // to finish with this exact failure.
      final startFailure = expectLater(startFuture, throwsStateError);
      await pumpUntil(() => radio.startCalls == 1, 'radio start must begin');

      await repository.setEnabled(false);
      await startFailure;

      final snapshot = await repository.watch().first;
      expect(snapshot.enabled, isFalse);

      await pumpUntil(
        () => resultsOf(TransportCommandType.start).isNotEmpty,
        'the polled START must still receive exactly one result',
      );
      expect(resultsOf(TransportCommandType.start).single.$2, isNotNull);
      expect(radio.sent, isEmpty);

      // The hung radio start completes after everything stopped: it must not
      // enable the network nor emit any event.
      radio.startGate!.complete();
      await settle();
      expect(client.emitted, isEmpty, reason: 'late start must not emit');
      final lateSnapshot = await repository.watch().first;
      expect(lateSnapshot.enabled, isFalse);
    },
  );

  test(
    'STOP during a hung SEND fits the stop budget and stops fragments',
    () async {
      await repository.setEnabled(true);
      final session = client.session;
      final connection = 'central:1:$session';
      final gate = Deferred();
      radio.sendGates[connection] = gate;
      queuedSend(session, connection);
      await pumpUntil(() => radio.sendCalls == 1, 'send must hang on the gate');

      // The stop path never waits for the hung send and keeps its own budget.
      await repository.setEnabled(false);
      expect(
        clock.hasPendingTimers,
        isFalse,
        reason: 'stop budget timer closed',
      );

      // The hung fragment completes late; no further work leaves the transport.
      gate.complete();
      await pumpUntil(() => resultsOf(TransportCommandType.send).isNotEmpty);
      expect(radio.sent, isEmpty, reason: 'no fragment may leave after stop');
      expect(resultsOf(TransportCommandType.send).single.$2, isNotNull);
    },
  );

  test(
    'START → STOP → START isolates sessions, events and resources',
    () async {
      await repository.setEnabled(true);
      final firstSession = client.session;
      final firstLaunch = radio.lastLaunch!;
      await repository.setEnabled(false);

      await repository.setEnabled(true);
      final secondSession = client.session;
      expect(secondSession, greaterThan(firstSession));
      expect(client.startCalls, 2);
      expect(radio.startCalls, 2);
      expect(radio.stopCalls, 1);

      // An event of the retired launch never reaches the new session.
      radio.emitStaleEvent(
        firstLaunch,
        TransportEvent(
          TransportEventType.connected,
          ConnectionId('central:9:/org/bluez/hci0/dev_OLD'),
        ),
      );
      await pumpUntil(() => radio.delivered.length == 1);
      expect(client.emitted, isEmpty);

      // An event of the current launch reaches exactly the current session.
      radio.emitEvent(
        TransportEvent(
          TransportEventType.connected,
          ConnectionId('central:2:/org/bluez/hci0/dev_NEW'),
        ),
      );
      await pumpUntil(() => client.emitted.isNotEmpty);
      expect(client.emitted.single.$1, secondSession);
      expect(client.emitted.single.$2.type, TransportEventType.connected);
    },
  );

  test(
    'one SEND failure produces one failed result and no SendFailed',
    () async {
      await repository.setEnabled(true);
      final session = client.session;
      radio.sendError = StateError('радио не ответило');
      queuedSend(session, 'peripheral:1:/org/bluez/hci0/dev_PEER');

      await pumpUntil(
        () => resultsOf(TransportCommandType.send).isNotEmpty,
        'the failed send must be completed once',
      );
      final sendResults = resultsOf(TransportCommandType.send);
      expect(sendResults, hasLength(1));
      expect(sendResults.single.$2, isNotNull);
      expect(
        client.emitted.where(
          (entry) => entry.$2.type == TransportEventType.sendFailed,
        ),
        isEmpty,
        reason: 'Go already derives SendFailed from the failed result',
      );
    },
  );

  test(
    'partial start failure and cleanup failure still release the rest',
    () async {
      radio.startError = StateError('нет GATT менеджера');
      radio.stopError = StateError('UnregisterApplication отверг вызов');

      await expectLater(repository.setEnabled(true), throwsStateError);
      await pumpUntil(
        () => client.stopCalls == 1,
        'failed start must stop the Engine',
      );

      await expectLater(repository.dispose(), throwsA(isA<Exception>()));
      // Every release step still ran: the radio release retried, polling and
      // the snapshot stream closed, and both failures stayed observable.
      expect(radio.stopCalls, greaterThanOrEqualTo(2));
      expect(client.stopCalls, greaterThanOrEqualTo(1));
      expect(
        repository.diagnostics.join(' '),
        contains('UnregisterApplication'),
        reason: 'cleanup errors must remain observable',
      );
    },
  );

  test('polling failure finishes pending waits and starts the stop', () async {
    radio.startGate = Deferred();
    final startFuture = repository.setEnabled(true);
    final startFailure = expectLater(startFuture, throwsStateError);
    await pumpUntil(() => radio.startCalls == 1, 'the launch must be pending');

    client.failPolling(const NetworkFfiException('poll command', -6));

    await startFailure;
    expect(
      repository.diagnostics.join(' '),
      contains('poll command'),
      reason: 'DBG polling error diagnosed',
    );
    expect(client.stopCalls, 1, reason: 'DBG go stop called');
    await settle();
    expect(
      radio.stopCalls,
      1,
      reason:
          'DBG radio after settle: radio=${radio.stopCalls} '
          'client=${client.stopCalls} diag=${repository.diagnostics.length}',
    );
    await pumpUntil(() => radio.stopCalls == 1, 'radio must be released');
    expect(client.stopCalls, 1, reason: 'Engine must be stopped');
    expect(repository.diagnostics.join(' '), contains('poll command'));
    radio.startGate!.complete();
    await settle();
    expect(client.emitted, isEmpty, reason: 'the cancelled launch stays off');
  });

  test(
    'unexpected ABI errors are kept in diagnostics, stale -5 stays silent',
    () async {
      await repository.setEnabled(true);
      final session = client.session;
      final command = queuedSend(session, 'central:1:$session');
      client.completeFailures[command.id] = -4;

      // The result path ran once (the ABI rejected the delivery), the
      // failure stays observable, and no second completion attempt follows.
      await pumpUntil(
        () => repository.diagnostics.join(' ').contains('-4'),
        'the ABI failure must remain observable',
      );
      await settle();
      expect(
        client.completed.where((entry) => entry.$1.id == command.id),
        isEmpty,
        reason: 'a rejected result is not reported as delivered',
      );
      expect(radio.sent, hasLength(1));
    },
  );

  test('long multi-byte failures match the C ABI error limits', () async {
    await repository.setEnabled(true);
    final session = client.session;
    radio.sendError = Exception('Ошибка ' * 90 + '🛰️' * 40);
    queuedSend(session, 'central:1:$session');

    await pumpUntil(() => resultsOf(TransportCommandType.send).isNotEmpty);
    final error = resultsOf(TransportCommandType.send).single.$2;
    expect(error, isNotNull);
    final bytes = utf8.encode(error!);
    expect(bytes.length, lessThanOrEqualTo(512));
    expect(error.contains('\x00'), isFalse);
    // The text stays valid UTF-8 ending on a whole character.
    expect(utf8.decode(bytes), error);
  });

  test('dispose during START finishes the lifecycle; repeat is safe', () async {
    radio.startGate = Deferred();
    final startFuture = repository.setEnabled(true);
    final startFailure = expectLater(startFuture, throwsStateError);
    await pumpUntil(() => radio.startCalls == 1);

    await repository.dispose();
    await repository.dispose();
    await startFailure;

    radio.startGate!.complete();
    await settle();
    expect(client.emitted, isEmpty, reason: 'late start must not emit');
    expect(clock.hasPendingTimers, isFalse);
  });

  test(
    'dispose during a hung SEND releases resources without hanging',
    () async {
      await repository.setEnabled(true);
      final session = client.session;
      final gate = Deferred();
      final connection = 'central:1:$session';
      radio.sendGates[connection] = gate;
      final command = queuedSend(session, connection);
      await pumpUntil(() => radio.sendCalls == 1);

      await repository.dispose();
      gate.complete();
      await settle();
      expect(radio.sent, isEmpty);
      final sendResults = resultsOf(TransportCommandType.send);
      expect(sendResults, hasLength(1));
      expect(sendResults.single.$1.id, command.id);
      expect(sendResults.single.$2, isNotNull);
      expect(clock.hasPendingTimers, isFalse);
    },
  );

  test(
    'the expected -5 of a stale event stays silent in diagnostics',
    () async {
      await repository.setEnabled(true);
      final firstSession = client.session;
      await repository.setEnabled(false);

      // The event still claims an active launch, but the Go session is gone:
      // the ABI answers -5 and the repository treats it as expected.
      radio.emitStaleEvent(
        TransportLaunch(session: firstSession),
        TransportEvent(
          TransportEventType.connected,
          ConnectionId('central:1:/org/bluez/hci0/dev_PEER'),
        ),
      );
      await settle();
      expect(client.emitted, isEmpty);
      expect(repository.diagnostics, isEmpty);
    },
  );

  test(
    'R1: a SEND with a restored ConnectionId reaches the transport',
    () async {
      await repository.setEnabled(true);
      final session = client.session;
      radio.emitEvent(
        TransportEvent(
          TransportEventType.connected,
          ConnectionId('central:1:/org/bluez/hci0/dev_PEER'),
        ),
      );
      await pumpUntil(() => client.emitted.isNotEmpty);

      // The FFI boundary rebuilds ConnectionId from the string: the command
      // must still address the open link through the repository boundary.
      final restored = ConnectionId('central:1:/org/bluez/hci0/dev_PEER');
      final command = client.makeSend(session, restored.value);
      client.enqueue(command);
      await pumpUntil(() => radio.sendCalls == 1);
      expect(radio.sent.single.$1.value, restored.value);
      expect(resultsOf(TransportCommandType.send).single.$2, isNull);
    },
  );

  test('R2/A3: the START budget covers a hung Bluetooth poll', () async {
    radio.powerGate = Deferred();
    final startFuture = repository.setEnabled(true);
    // 1 constructor poll + 1 enable poll hang on the same gate.
    await pumpUntil(
      () => radio.isPoweredCalls == 2,
      'the power poll must hang',
    );

    // No gate is released: the deadline still finishes the operation.
    clock.elapse(const Duration(seconds: 26));
    await expectLater(startFuture, throwsA(isA<TimeoutException>()));
    expect(client.startCalls, 0, reason: 'Go must not start without the poll');
    await settle();
    expect(clock.hasPendingTimers, isFalse);

    // Releasing the gate late must not produce a second poll or a launch.
    radio.powerGate!.complete();
    await settle();
    expect(radio.isPoweredCalls, 2);
    expect(client.startCalls, 0);
  });

  test(
    'R2/A3: a late poll after dispose neither starts Go nor re-opens the bus',
    () async {
      radio.powerGate = Deferred();
      final startFuture = repository.setEnabled(true);
      await pumpUntil(() => radio.isPoweredCalls == 2);
      final startFailure = expectLater(startFuture, throwsStateError);

      await repository.dispose();
      radio.powerGate!.complete();
      await settle();
      await startFailure;

      expect(client.startCalls, 0, reason: 'Go must stay stopped');
      expect(radio.isPoweredCalls, 2, reason: 'no repeated power poll');
      expect(radio.probeProhibited, isTrue);
      await expectLater(radio.isPowered(), throwsStateError);
      expect(clock.hasPendingTimers, isFalse);
    },
  );

  test('R3: an early HELLO during START is not lost', () async {
    radio.startGate = Deferred();
    final startFuture = repository.setEnabled(true);
    await pumpUntil(() => radio.startCalls == 1, 'radio start must be pending');

    // The GATT application is already registered: the peer writes and the
    // transport reports Connected while the start is still finishing.
    radio.emitEvent(
      TransportEvent(
        TransportEventType.connected,
        ConnectionId('peripheral:1:/org/bluez/hci0/dev_PEER'),
      ),
    );
    await pumpUntil(() => client.emitted.isNotEmpty);
    final session = client.session;
    final command = client.makeSend(
      session,
      'peripheral:1:/org/bluez/hci0/dev_PEER',
    );
    client.enqueue(command);
    await pumpUntil(() => resultsOf(TransportCommandType.send).isNotEmpty);

    final sendResult = resultsOf(TransportCommandType.send).single;
    expect(sendResult.$1.id, command.id);
    expect(sendResult.$2, isNull, reason: 'a valid HELLO must not be dropped');
    expect(radio.sent, hasLength(1));

    // The start finishes normally afterwards.
    radio.startGate!.complete();
    await startFuture;
    final snapshot = await repository.watch().first;
    expect(snapshot.enabled, isTrue);
  });

  test('R3: a buffered stale STOP does not stop the new generation', () async {
    await repository.setEnabled(true);
    client.buffered = true;
    await repository.setEnabled(false); // STOP of session 1 stays buffered
    expect(client.queuedCount, 1, reason: 'STOP(1) buffered');
    final second = repository.setEnabled(true); // START of session 2 buffered
    await pumpUntil(() => client.queuedCount == 2, 'START(2) buffered');
    client.deliverAll(); // FIFO: STOP(1), then START(2)
    await second;
    await settle();

    expect(
      resultsOf(TransportCommandType.stop),
      hasLength(1),
      reason: 'the buffered STOP(1) result',
    );
    final startResults = resultsOf(TransportCommandType.start);
    expect(startResults, hasLength(2), reason: 'START(1) and START(2) results');
    expect(
      startResults.where((entry) => entry.$1.session == client.session),
      hasLength(1),
      reason: 'the buffered START(2) result',
    );
    expect(radio.stopCalls, 1, reason: 'the stale STOP must not stop again');
    final snapshot = await repository.watch().first;
    expect(snapshot.enabled, isTrue, reason: 'the new generation stays up');
  });

  test(
    'R3: after dispose no late FFI call happens even after gates release',
    () async {
      radio.startGate = Deferred();
      final startFuture = repository.setEnabled(true);
      final startFailure = expectLater(startFuture, throwsStateError);
      await pumpUntil(() => radio.startCalls == 1);

      await repository.dispose();
      final completedBefore = client.completed.length;
      final emittedBefore = client.emitted.length;

      radio.startGate!.complete();
      await settle();

      await startFailure;
      expect(client.completed.length, completedBefore);
      expect(client.emitted.length, emittedBefore);
      expect(radio.isPoweredCalls, 2, reason: 'no late power poll');
      expect(clock.hasPendingTimers, isFalse);
    },
  );

  test('R5: polling error then close is one fatal loss', () async {
    await repository.setEnabled(true);
    client.fatalPollingLoss(const NetworkFfiException('poll command', -6));

    await pumpUntil(() => radio.stopCalls == 1, 'one coordinated stop');
    await settle();
    expect(radio.stopCalls, 1, reason: 'error and done must not double-stop');
    expect(client.stopCalls, 1);

    await expectLater(
      repository.setEnabled(true),
      throwsStateError,
      reason: 'enables are rejected until the repository is recreated',
    );
    expect(radio.startCalls, 1, reason: 'no Go start without polling');
  });

  test(
    'R5: an ABI-rejected START result is not a successful transition',
    () async {
      client.failNextComplete = -4;
      await expectLater(
        repository.setEnabled(true),
        throwsStateError,
        reason: 'the unaccepted START result must fail the transition',
      );
      await pumpUntil(() => repository.diagnostics.join(' ').contains('-4'));
      final snapshot = await repository.watch().first;
      expect(snapshot.enabled, isFalse);
      await pumpUntil(() => radio.stopCalls == 1);
    },
  );

  test(
    'R5: an ABI failure of NetworkStop is not a successful disable',
    () async {
      await repository.setEnabled(true);
      client.stopFailure = const NetworkFfiException('stop', -4);
      await expectLater(
        repository.setEnabled(false),
        throwsA(isA<NetworkFfiException>()),
      );
      final snapshot = await repository.watch().first;
      expect(snapshot.enabled, isFalse);
      expect(client.stopCalls, 1);
      // dispose still finishes the lifecycle and reports the failure.
      await expectLater(repository.dispose(), throwsA(isA<Exception>()));
    },
  );

  test(
    'R2: a STOP timeout still allows a fresh start after the cleanup settles',
    () async {
      radio.stopGate = Deferred();
      await repository.setEnabled(true);
      final disableFuture = repository.setEnabled(false);
      clock.elapse(const Duration(seconds: 16));
      await expectLater(disableFuture, throwsA(isA<TimeoutException>()));

      radio.stopGate!.complete();
      await pumpUntil(() => radio.stopCalls == 1);
      await repository.setEnabled(true);

      expect(
        client.startCalls,
        2,
        reason: 'a new session after the settled cleanup',
      );
      expect(radio.startCalls, 2);
      final snapshot = await repository.watch().first;
      expect(snapshot.enabled, isTrue);
    },
  );

  test('R7: FakeClock periodic cancels after the first tick', () {
    final clock = FakeClock();
    var ticks = 0;
    final timer = clock.periodic(const Duration(seconds: 1), () => ticks++);
    clock.elapse(const Duration(seconds: 1));
    expect(ticks, 1);
    timer.cancel();
    clock.elapse(const Duration(seconds: 5));
    expect(ticks, 1, reason: 'cancelled periodic must not tick again');
    expect(clock.hasPendingTimers, isFalse);
  });

  // ===== FIX-02 =====

  test(
    'B1: a powered=false failure is terminal and a retry succeeds',
    () async {
      radio.powered = false;
      final pollsBefore = radio.isPoweredCalls;
      await expectLater(
        repository.setEnabled(true),
        throwsStateError,
        reason: 'the original cause must reach the caller',
      );
      expect(
        radio.isPoweredCalls,
        pollsBefore + 1,
        reason: 'one terminal attempt with a single power poll',
      );
      await settle();
      expect(clock.hasPendingTimers, isFalse, reason: 'the timer is released');

      radio.powered = true;
      await repository.setEnabled(true); // retry without a manual disable
      final snapshot = await repository.watch().first;
      expect(snapshot.enabled, isTrue);
      expect(client.startCalls, 1, reason: 'Go starts on the retried attempt');
    },
  );

  test('B1: a failed power poll is terminal and a retry succeeds', () async {
    radio.powerError = StateError('radio отказал в опросе');
    await expectLater(repository.setEnabled(true), throwsA(isA<StateError>()));
    expect(
      repository.diagnostics.join(' '),
      contains('radio отказал'),
      reason: 'the original cause stays observable',
    );
    await settle();

    radio.powerError = null;
    await repository.setEnabled(true);
    final snapshot = await repository.watch().first;
    expect(snapshot.enabled, isTrue);
  });

  test(
    'B1: a NetworkStart rejection is terminal and a retry succeeds',
    () async {
      client.startFailure = const NetworkFfiException('start', -3);
      await expectLater(
        repository.setEnabled(true),
        throwsA(isA<NetworkFfiException>()),
      );
      await settle();

      client.startFailure = null;
      await repository.setEnabled(true);
      final snapshot = await repository.watch().first;
      expect(snapshot.enabled, isTrue);
      expect(client.startCalls, 2, reason: 'the retry issues a fresh START');
    },
  );

  test(
    'B3: dispose finishes inside the stop budget with a held radio reply',
    () async {
      radio.stopGate = Deferred();
      await repository.setEnabled(true);
      final startedAt = clock.now();
      final disableFuture = repository.setEnabled(false);
      final disableFailure = expectLater(
        disableFuture,
        throwsA(isA<TimeoutException>()),
      );
      await pumpUntil(() => radio.stopCalls == 1, 'the stop must be running');

      clock.elapse(const Duration(seconds: 14));
      final disposeFuture = repository.dispose();
      clock.elapse(const Duration(seconds: 1)); // the stop budget expires
      await disableFailure;
      await expectLater(
        disposeFuture,
        throwsA(isA<Exception>()),
        reason: 'an unconfirmed release is not a success',
      );
      // dispose joined the running stop and did not wait a second budget.
      expect(
        clock.now().difference(startedAt),
        lessThan(const Duration(seconds: 16)),
      );

      // The independent steps finished even with the held reply.
      expect(client.pollingClosed, isTrue, reason: 'polling is stopped');
      await expectLater(
        repository.setEnabled(true),
        throwsStateError,
        reason: 'the FFI right is revoked',
      );

      // The radio release keeps running in the background, exactly once more.
      radio.stopGate!.complete();
      await settle();
      expect(
        radio.stopCalls,
        2,
        reason: 'background release, no extra attempts',
      );
      expect(clock.hasPendingTimers, isFalse);
    },
  );

  test('B3: the START budget covers waiting for the previous stop', () async {
    radio.stopGate = Deferred();
    await repository.setEnabled(true);
    final disableFuture = repository.setEnabled(false);
    await pumpUntil(() => radio.stopCalls == 1, 'the stop must be running');

    // The enable joins the running stop: its 25-second budget starts NOW,
    // and the ten-second stop wait consumes part of it.
    final startFuture = repository.setEnabled(true);
    final startFailure = expectLater(
      startFuture,
      throwsA(isA<TimeoutException>()),
    );

    clock.elapse(const Duration(seconds: 10));
    radio.stopGate!.complete();
    await disableFuture; // the stop settles cleanly within its own budget
    radio.startGate = Deferred();
    await pumpUntil(
      () => radio.startCalls == 2,
      'the retried start is pending',
    );

    clock.elapse(const Duration(seconds: 15)); // 25 s in total from the request
    await startFailure;
    await settle();
    expect(clock.hasPendingTimers, isFalse);
  });

  test(
    'C1: a late STOP reports the original timeout, not the retry success',
    () async {
      await repository.setEnabled(true);
      client.buffered = true;
      radio.stopGate = Deferred();
      final disableFuture = repository.setEnabled(false);
      await pumpUntil(() => radio.stopCalls == 1, 'the first cleanup hangs');

      clock.elapse(const Duration(seconds: 15));
      await expectLater(disableFuture, throwsA(isA<TimeoutException>()));

      // The repeated cleanup succeeds, then the buffered STOP(1) is delivered.
      radio.stopGate!.complete();
      final second = repository.setEnabled(true);
      await pumpUntil(
        () => client.queuedCount == 2,
        'STOP(1) and START(2) queued',
      );
      client.deliverAll();
      await second;

      final stopResults = resultsOf(TransportCommandType.stop);
      expect(stopResults, hasLength(1));
      expect(
        stopResults.single.$2,
        isNotNull,
        reason: 'the original timeout is reported, not the retry success',
      );
      expect(stopResults.single.$2, contains('15 секунд'));
      final snapshot = await repository.watch().first;
      expect(snapshot.enabled, isTrue);
    },
  );

  test('C2: the absolute send deadline covers the queue', () async {
    await repository.setEnabled(true);
    final session = client.session;
    radio.emitEvent(
      TransportEvent(
        TransportEventType.connected,
        ConnectionId('central:1:/org/bluez/hci0/dev_PEER'),
      ),
    );
    await pumpUntil(() => client.emitted.isNotEmpty);

    radio.sendGates['central:1:/org/bluez/hci0/dev_PEER'] = Deferred();
    final first = client.makeSend(
      session,
      'central:1:/org/bluez/hci0/dev_PEER',
    );
    client.enqueue(first);
    await pumpUntil(
      () => radio.sendCalls == 1,
      'the first HELLO hangs on send',
    );

    final second = client.makeSend(
      session,
      'central:1:/org/bluez/hci0/dev_PEER',
    );
    client.enqueue(second); // waits in the queue behind the hung first
    await settle();
    expect(radio.sendCalls, 1, reason: 'the queued SEND waits for the FIFO');

    clock.elapse(const Duration(seconds: 8));
    await settle();
    expect(
      resultsOf(TransportCommandType.send).length,
      2,
      reason:
          'DBG sends=${resultsOf(TransportCommandType.send).length} '
          'radioSendCalls=${radio.sendCalls} '
          'completedDetail=${client.completed.map((entry) => '${entry.$1.type}#${entry.$1.id}=[${entry.$2}]').join('|')} '
          'goQueue=${client.queuedCount} pending=${client.pendingCount}',
    );
    await pumpUntil(() => resultsOf(TransportCommandType.send).length == 2);
    for (final result in resultsOf(TransportCommandType.send)) {
      expect(result.$2, isNotNull, reason: 'both expire within one budget');
      expect(result.$2, contains('срок'));
    }
    expect(
      radio.sent,
      isEmpty,
      reason: 'the second SEND is cancelled before any bytes reach the radio',
    );
    radio.sendGates['central:1:/org/bluez/hci0/dev_PEER']!.complete();
    await settle();
  });

  // ===== FIX-02 integration pairs: real repository + real transport =====

  test(
    'B2: a late power poll after dispose opens no new bus (real transport)',
    () async {
      final bluez = FakeBluezClient();
      final client = FakeNetworkClient();
      final events = <TransportEvent>[];
      final radio = AuroraBluezTransport(
        onEvent: (launch, event) => events.add(event),
        client: bluez,
        clock: clock,
      );
      final repository = AuroraNetworkRepository.raw(
        network: client,
        radio: radio,
        clock: clock,
      );

      bluez.managedObjectsGate = Deferred();
      final startFuture = repository.setEnabled(true);
      final startFailure = expectLater(startFuture, throwsStateError);
      await pumpUntil(
        () => bluez.called('GetManagedObjects'),
        'the poll hangs',
      );

      await repository.dispose();
      expect(
        radio.probeProhibited,
        isTrue,
        reason: 'the ban acts from dispose',
      );

      bluez.managedObjectsGate!.complete();
      await settle();
      await startFailure;

      expect(
        bluez.methodCalls.where((call) => call == 'GetManagedObjects'),
        hasLength(2),
        reason: 'constructor poll + enable poll; the cancelled probe adds none',
      );
      expect(bluez.closed, isTrue, reason: 'the probe bus is closed');
      await expectLater(radio.isPowered(), throwsStateError);
      await expectLater(radio.setPowered(true), throwsStateError);
      expect(bluez.methodCalls, isNot(contains('Set')));
      expect(client.startCalls, 0, reason: 'Go never started');
    },
  );

  test(
    'B4: a late RegisterApplication success is still unregistered (real transport)',
    () async {
      final bluez = FakeBluezClient();
      final client = FakeNetworkClient();
      final events = <TransportEvent>[];
      final radio = AuroraBluezTransport(
        onEvent: (launch, event) => events.add(event),
        client: bluez,
        clock: clock,
      );
      final repository = AuroraNetworkRepository.raw(
        network: client,
        radio: radio,
        clock: clock,
      );

      bluez.callGates['RegisterApplication'] = Deferred();
      final startFuture = repository.setEnabled(true);
      await pumpUntil(() => bluez.called('RegisterApplication'));

      final disposeFuture = repository.dispose(); // teardown waits for it
      bluez.callGates['RegisterApplication']!.complete();
      await expectLater(startFuture, throwsA(isA<Object>()));
      await expectLater(disposeFuture, completes);

      expect(
        bluez.methodCalls,
        contains('UnregisterApplication'),
        reason: 'the late success is released in the valid context',
      );
      expect(events, isEmpty);
      expect(client.startCalls, 1);
      expect(client.stopCalls, 1);
    },
  );

  test(
    'B4: a late RegisterAdvertisement success is still unregistered',
    () async {
      final bluez = FakeBluezClient();
      final client = FakeNetworkClient();
      final events = <TransportEvent>[];
      final radio = AuroraBluezTransport(
        onEvent: (launch, event) => events.add(event),
        client: bluez,
        clock: clock,
      );
      final repository = AuroraNetworkRepository.raw(
        network: client,
        radio: radio,
        clock: clock,
      );

      bluez.callGates['RegisterAdvertisement'] = Deferred();
      final startFuture = repository.setEnabled(true);
      await pumpUntil(() => bluez.called('RegisterAdvertisement'));

      final disposeFuture = repository.dispose();
      bluez.callGates['RegisterAdvertisement']!.complete();
      await expectLater(startFuture, throwsA(isA<Object>()));
      await expectLater(disposeFuture, completes);

      expect(bluez.methodCalls, contains('UnregisterAdvertisement'));
      expect(events, isEmpty);
    },
  );

  test('B4: a late StartDiscovery success is still stopped', () async {
    final bluez = FakeBluezClient();
    final client = FakeNetworkClient();
    final events = <TransportEvent>[];
    final radio = AuroraBluezTransport(
      onEvent: (launch, event) => events.add(event),
      client: bluez,
      clock: clock,
    );
    final repository = AuroraNetworkRepository.raw(
      network: client,
      radio: radio,
      clock: clock,
    );

    bluez.callGates['StartDiscovery'] = Deferred();
    final startFuture = repository.setEnabled(true);
    await pumpUntil(() => bluez.called('StartDiscovery'));

    final disposeFuture = repository.dispose();
    bluez.callGates['StartDiscovery']!.complete();
    await expectLater(startFuture, throwsA(isA<Object>()));
    await expectLater(disposeFuture, completes);

    expect(bluez.methodCalls, contains('StopDiscovery'));
    expect(events, isEmpty);
  });

  test(
    'C2: a new-generation HELLO is not delayed by the hung old tail',
    () async {
      final bluez = FakeBluezClient();
      final client = FakeNetworkClient();
      final events = <TransportEvent>[];
      final radio = AuroraBluezTransport(
        onEvent: (launch, event) => events.add(event),
        client: bluez,
        clock: clock,
      );
      final repository = AuroraNetworkRepository.raw(
        network: client,
        radio: radio,
        clock: clock,
      );

      bluez.addPeerDevice();
      bluez.addPeerCharacteristic();
      await repository.setEnabled(true);
      await pumpUntil(
        () => events.any((event) => event.type == TransportEventType.connected),
        'the peer is connected in the first generation',
      );
      final firstLink = events.first.connection;

      bluez.callGates['WriteValue'] = Deferred();
      final stale = client.makeSend(client.session, firstLink.value);
      client.enqueue(stale);
      await pumpUntil(
        () => bluez.called('WriteValue'),
        'the stale HELLO hangs',
      );

      // STOP → START: the new generation must not wait for the hung tail.
      await repository.setEnabled(false);
      bluez.callGates.remove('WriteValue');
      await repository.setEnabled(true);
      await pumpUntil(
        () =>
            events.any((event) => event.type == TransportEventType.connected) &&
            events.last.connection != firstLink,
        'a fresh link of the new session',
      );
      final freshLink = events.last.connection;
      final hello = client.makeSend(client.session, freshLink.value);
      client.enqueue(hello);

      await pumpUntil(
        () =>
            bluez.methodCalls.where((call) => call == 'WriteValue').length >= 2,
        'the new HELLO reaches WriteValue despite the hung old reply',
      );
      await settle();
      final helloResults = client.completed
          .where((entry) => entry.$1.type == TransportCommandType.send)
          .toList();
      expect(
        helloResults.where((entry) => entry.$1.id == hello.id),
        hasLength(1),
        reason: 'the fresh HELLO received its own result',
      );
      final helloResult = helloResults.firstWhere(
        (entry) => entry.$1.id == hello.id,
      );
      expect(helloResult.$2, isNull, reason: 'the fresh HELLO is delivered');

      bluez.callGates['WriteValue']?.complete();
      await settle();
    },
  );

  test('C3: connect failure causes reach the repository diagnostics', () async {
    final bluez = FakeBluezClient();
    final client = FakeNetworkClient();
    final events = <TransportEvent>[];
    final radio = AuroraBluezTransport(
      onEvent: (launch, event) => events.add(event),
      client: bluez,
      clock: clock,
    );
    final repository = AuroraNetworkRepository.raw(
      network: client,
      radio: radio,
      clock: clock,
    );

    bluez.addPeerDevice();
    bluez.addPeerCharacteristic();
    bluez.callErrors['StartNotify'] = StateError('право на notify отклонено');
    await repository.setEnabled(true);
    await pumpUntil(
      () => repository.diagnostics.join(' ').contains('право на notify'),
      'the connect cause is observable through the repository',
    );
    expect(events, isEmpty, reason: 'no link, no events, no fake SendFailed');
  });

  test('успешный и ошибочный STOP дают честный lifecycle и причину', () async {
    await repository.setEnabled(true);
    var snapshot = await repository.watch().first;
    expect(snapshot.lifecycle, MeshLifecycle.running);
    expect(snapshot.lastError, isNull);

    // Успешная остановка: экран не может остаться в stopping.
    await repository.setEnabled(false);
    snapshot = await repository.watch().first;
    expect(snapshot.lifecycle, MeshLifecycle.idle);
    expect(snapshot.lastError, isNull);

    // Ошибка очистки радио: failed с сохранённой причиной.
    radio.stopError = StateError('UnregisterApplication отверг вызов');
    await repository.setEnabled(true);
    await expectLater(repository.setEnabled(false), throwsStateError);
    snapshot = await repository.watch().first;
    expect(snapshot.lifecycle, MeshLifecycle.failed);
    expect(snapshot.lastError, contains('UnregisterApplication'));

    // Повторная успешная остановка решает состояние: прежняя причина
    // не должна переживать её как устаревший диагноз.
    radio.stopError = null;
    await repository.setEnabled(false);
    snapshot = await repository.watch().first;
    expect(snapshot.lifecycle, MeshLifecycle.idle);
    expect(snapshot.lastError, isNull,
        reason: 'успешный STOP обязан очищать прежнюю причину');

    // Повторное успешное включение остаётся без причины.
    await repository.setEnabled(true);
    snapshot = await repository.watch().first;
    expect(snapshot.lifecycle, MeshLifecycle.running);
    expect(snapshot.lastError, isNull);
  });
}
