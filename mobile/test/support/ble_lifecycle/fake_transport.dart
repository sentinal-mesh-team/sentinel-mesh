import 'dart:async';
import 'dart:typed_data';

import 'package:mobile/core/network_ffi_models.dart';
import 'package:mobile/core/network_client.dart';
import 'package:mobile/data/native/ble_transport.dart';

/// A single deferred point a test can hold and resolve later, to model a hung
/// operation and its late completion.
final class Deferred {
  final _completer = Completer<void>();

  Future<void> get future => _completer.future;
  bool get isCompleted => _completer.isCompleted;

  void complete() {
    if (!_completer.isCompleted) _completer.complete();
  }

  void completeError(Object error) {
    if (!_completer.isCompleted) _completer.completeError(error);
  }
}

/// Radio stand-in for repository tests: start, stop and send can hang until
/// the test resolves them; events are delivered through the launch captured
/// from the last start.
final class FakeTransport implements BleTransport {
  FakeTransport({
    required BleEventSink onEvent,
    this.clock = const SystemNetworkClock(),
  }) : _onEvent = onEvent;

  final BleEventSink _onEvent;
  final NetworkClock clock;
  bool powered = true;
  bool probeProhibited = false;
  bool stopped = false;
  int isPoweredCalls = 0;
  int startCalls = 0;
  int stopCalls = 0;
  int sendCalls = 0;
  Object? startError;
  Object? stopError;
  Object? sendError;
  Object? powerError;
  TransportLaunch? lastLaunch;
  Deferred? powerGate;
  Deferred? startGate;
  Deferred? stopGate;
  final sendGates = <String, Deferred>{};
  @override
  final diagnostics = <String>[];
  final List<Duration?> sendBudgets = <Duration?>[];
  final List<(ConnectionId, Uint8List)> sent = <(ConnectionId, Uint8List)>[];
  final List<(TransportLaunch, TransportEvent)> delivered =
      <(TransportLaunch, TransportEvent)>[];

  @override
  Future<bool> isPowered() async {
    isPoweredCalls++;
    if (probeProhibited) {
      diagnostics.add('probe prohibited');
      throw StateError('power probe prohibited after dispose');
    }
    final gate = powerGate;
    if (gate != null) await gate.future;
    final error = powerError;
    if (error != null) {
      diagnostics.add('power poll failed: $error');
      throw error;
    }
    return powered;
  }

  @override
  void prohibitProbe() {
    probeProhibited = true;
  }

  @override
  Future<void> setPowered(bool value) async {
    powered = value;
  }

  @override
  Future<void> start(TransportLaunch launch) async {
    startCalls++;
    lastLaunch = launch;
    final error = startError;
    if (error != null) throw error;
    stopped = false;
    final gate = startGate;
    if (gate != null) await gate.future;
    if (!launch.active || stopped) {
      throw StateError('transport stopped during start');
    }
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    stopped = true;
    final gate = stopGate;
    if (gate != null) await gate.future;
    final error = stopError;
    if (error != null) throw error;
  }

  @override
  Future<void> send(
    ConnectionId connection,
    Uint8List packet, {
    Duration? budget,
  }) async {
    sendCalls++;
    sendBudgets.add(budget);
    final error = sendError;
    if (error != null) throw error;
    final gate = sendGates[connection.value];
    if (gate != null) {
      // The radio honours the remaining budget: a held reply cannot extend
      // the send past its deadline.
      final allowance = budget;
      final expiry = Completer<void>();
      final timer = allowance == null
          ? null
          : clock.timer(allowance, () {
              if (!expiry.isCompleted) expiry.complete();
            });
      try {
        await Future.any<void>([
          gate.future,
          if (allowance != null)
            expiry.future.then<void>((_) {
              throw TimeoutException(
                'Отправка превысила оставшийся бюджет',
                allowance,
              );
            }),
        ]);
      } finally {
        timer?.cancel();
      }
    }
    if (stopped) throw StateError('transport stopped during send');
    sent.add((connection, packet));
  }

  /// Delivers a transport event through the launch of the last start, the way
  /// the real radio does.
  void emitEvent(TransportEvent event) {
    final launch = lastLaunch;
    if (launch == null) return;
    delivered.add((launch, event));
    _onEvent(launch, event);
  }

  /// Delivers an event through a launch captured earlier, to prove a stopped
  /// generation cannot reach the session of a newer run.
  void emitStaleEvent(TransportLaunch launch, TransportEvent event) {
    delivered.add((launch, event));
    _onEvent(launch, event);
  }
}
