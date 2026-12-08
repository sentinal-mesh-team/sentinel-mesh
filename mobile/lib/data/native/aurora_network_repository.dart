import 'dart:async';

import '../../core/go_bridge.dart';
import '../../core/network_bridge.dart';
import '../../core/network_ffi_models.dart';
import '../../domain/models/identity.dart';
import '../../domain/models/network_snapshot.dart';
import '../../domain/repositories/network_repository.dart';
import 'aurora_bluez_transport.dart';

/// Owns the Aurora radio and translates platform events to the Go C ABI.
/// The UI only receives immutable snapshots from Go's NetworkNeighbors.
final class AuroraNetworkRepository implements NetworkRepository {
  AuroraNetworkRepository(GoBridge bridge) : _network = bridge.network {
    _radio = AuroraBluezTransport(_emit);
    _network.initialize();
    _commands = _network.watchCommands().listen(_queueCommand);
    _refreshPower();
  }

  final NetworkBridge _network;
  late final AuroraBluezTransport _radio;
  late final StreamSubscription<TransportCommand> _commands;
  final _changes = StreamController<NetworkSnapshot>.broadcast();
  Timer? _snapshotTimer;
  Future<void> _commandTail = Future<void>.value();
  Completer<void>? _startResult;
  Completer<void>? _stopResult;
  int? _session;
  bool _enabled = false;
  bool _powered = false;
  bool _disposed = false;

  NetworkSnapshot get _snapshot => NetworkSnapshot(
    available: true,
    enabled: _enabled,
    bluetoothEnabled: _powered,
    discovered: _enabled
        ? _network
              .neighbors()
              .map(
                (neighbor) => Participant(
                  id: NodeId(neighbor.nodeId),
                  name: neighbor.name,
                  reachability: Reachability.direct,
                ),
              )
              .toList()
        : const [],
  );

  @override
  Stream<NetworkSnapshot> watch() async* {
    yield _snapshot;
    yield* _changes.stream;
  }

  void _publish() {
    if (!_disposed && !_changes.isClosed) _changes.add(_snapshot);
  }

  Future<void> _refreshPower() async {
    try {
      _powered = await _radio.isPowered();
      _publish();
    } catch (_) {
      _powered = false;
      _publish();
    }
  }

  @override
  Future<void> setBluetoothEnabled(bool value) async {
    if (_disposed) throw StateError('Network repository closed');
    if (!value && _enabled) await setEnabled(false);
    await _radio.setPowered(value);
    _powered = await _radio.isPowered();
    _publish();
  }

  @override
  Future<void> setEnabled(bool value) async {
    if (_disposed) throw StateError('Network repository closed');
    if (value == _enabled) return;
    if (value) {
      if (!await _radio.isPowered()) {
        _powered = false;
        _publish();
        throw StateError('Bluetooth выключен в настройках устройства');
      }
      _powered = true;
      _startResult = Completer<void>();
      _session = _network.start();
      try {
        await _startResult!.future.timeout(const Duration(seconds: 25));
        _enabled = true;
        _snapshotTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          _publish();
        });
        _publish();
      } catch (_) {
        _network.stop();
        await _radio.stop();
        _session = null;
        rethrow;
      } finally {
        _startResult = null;
      }
    } else {
      _stopResult = Completer<void>();
      _network.stop();
      try {
        await _stopResult!.future.timeout(const Duration(seconds: 15));
      } finally {
        _snapshotTimer?.cancel();
        _snapshotTimer = null;
        _enabled = false;
        _session = null;
        _stopResult = null;
        _publish();
      }
    }
  }

  Future<void> _emit(TransportEvent event) async {
    final session = _session;
    if (session == null || _disposed) return;
    try {
      _network.emit(session, event);
      _publish();
    } on NetworkFfiException catch (error) {
      // -5 is the expected result for an event after STOP.
      if (error.code != -5) rethrow;
    }
  }

  void _queueCommand(TransportCommand command) {
    _commandTail = _commandTail.then(
      (_) => _handleCommand(command),
      onError: (_, __) => _handleCommand(command),
    );
  }

  Future<void> _handleCommand(TransportCommand command) async {
    String? error;
    try {
      switch (command.type) {
        case TransportCommandType.start:
          if (command.session != _session) {
            throw StateError('Stale BLE START');
          }
          await _radio.start();
        case TransportCommandType.stop:
          await _radio.stop();
        case TransportCommandType.send:
          if (command.session != _session ||
              command.connection == null ||
              command.data == null) {
            throw StateError('Stale or incomplete BLE SEND');
          }
          await _radio.send(command.connection!, command.data!);
      }
    } catch (failure) {
      error = '$failure';
      if (command.type == TransportCommandType.send &&
          command.session == _session &&
          command.connection != null) {
        try {
          await _emit(
            TransportEvent(
              TransportEventType.sendFailed,
              command.connection!,
              error: error,
            ),
          );
        } catch (_) {}
      }
    } finally {
      try {
        _network.complete(command, error: error);
      } on NetworkFfiException catch (failure) {
        if (failure.code != -5) error ??= '$failure';
      }
      if (command.type == TransportCommandType.start &&
          command.session == _session &&
          _startResult != null &&
          !_startResult!.isCompleted) {
        error == null
            ? _startResult!.complete()
            : _startResult!.completeError(StateError(error));
      }
      if (command.type == TransportCommandType.stop &&
          _stopResult != null &&
          !_stopResult!.isCompleted) {
        error == null
            ? _stopResult!.complete()
            : _stopResult!.completeError(StateError(error));
      }
      _publish();
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    if (_enabled) await setEnabled(false);
    _disposed = true;
    _snapshotTimer?.cancel();
    await _commands.cancel();
    _network.stopPolling();
    await _radio.stop();
    await _changes.close();
  }
}
