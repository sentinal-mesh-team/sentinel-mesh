import 'dart:async';
import 'dart:typed_data';

import 'package:mobile/core/network_client.dart';
import 'package:mobile/core/network_ffi_models.dart';

/// In-memory Go C ABI stand-in that follows the real adapter semantics the
/// repository depends on: a SEND result after a stop fails with -5, events of
/// a stopped session fail with -5, every polled command keeps its pending
/// slot until exactly one result arrives.
final class FakeNetworkClient implements NetworkClient {
  FakeNetworkClient();

  bool _running = false;
  int _session = 0;
  int _nextId = 0;
  final _pending = <int, TransportCommand>{};
  final _commands = StreamController<TransportCommand>.broadcast();

  /// The Go-side command queue: it exists independently of the Dart stream,
  /// so a command issued after a polling loss (error → done) is still a
  /// queued Go command, not an exception on a closed stream.
  final _goQueue = <TransportCommand>[];

  /// When true, newly issued commands wait in a FIFO buffer until the test
  /// delivers them with [deliverNext]/[deliverAll], modelling polling ticks.
  bool buffered = false;

  /// Forces the next `complete` call to fail with this ABI code, checking
  /// that the repository reports the failure instead of a silent success.
  int? failNextComplete;

  NetworkEngineState _state = NetworkEngineState.uninitialized;

  @override
  NetworkEngineState get state => _state;

  int startCalls = 0;
  int stopCalls = 0;
  Object? startFailure;
  final List<TransportCommand> polled = <TransportCommand>[];
  final List<(TransportCommand, String?)> completed =
      <(TransportCommand, String?)>[];
  final List<(int session, TransportEvent event)> emitted =
      <(int session, TransportEvent event)>[];
  final completeFailures = <int, int>{};
  Object? stopFailure;

  int get session => _session;
  int get queuedCount => _goQueue.length;
  int get pendingCount => _pending.length;
  bool get pollingClosed => _commands.isClosed;

  @override
  void initialize() {
    _state = NetworkEngineState.initialized;
  }

  @override
  int start() {
    startCalls++;
    final failure = startFailure;
    if (failure != null) throw failure;
    if (_running) throw const NetworkFfiException('start', -3);
    _running = true;
    _session++;
    _state = NetworkEngineState.running;
    _issue(_command(TransportCommandType.start, _session));
    return _session;
  }

  @override
  void stop() {
    stopCalls++;
    // Idempotent: a stopped Engine issues no second STOP command.
    if (!_running) return;
    final failure = stopFailure;
    if (failure != null) throw failure;
    _running = false;
    _state = NetworkEngineState.stopped;
    _issue(_command(TransportCommandType.stop, _session));
  }

  TransportCommand _command(TransportCommandType type, int session) {
    _nextId++;
    return TransportCommand(type: type, session: session, id: _nextId);
  }

  TransportCommand makeSend(int sessionId, String connection) {
    _nextId++;
    return TransportCommand(
      type: TransportCommandType.send,
      session: sessionId,
      id: _nextId,
      connection: ConnectionId(connection),
      data: Uint8List(16),
    );
  }

  /// A test injects platform commands the way the real Engine would, e.g. a
  /// HELLO SEND after a Connected event.
  void enqueue(TransportCommand command) {
    if (_nextId < command.id) _nextId = command.id;
    _issue(command);
  }

  void _issue(TransportCommand command) {
    _pending[command.id] = command;
    _goQueue.add(command);
    _pump();
  }

  /// Issues queued commands to the polling stream while it is alive; after
  /// a fatal polling loss the queue simply keeps the commands.
  void _pump() {
    if (buffered) return;
    while (_goQueue.isNotEmpty && !_commands.isClosed) {
      _commands.add(_goQueue.removeAt(0));
    }
  }

  /// Delivers the next queued command, preserving FIFO order.
  void deliverNext() {
    if (_goQueue.isEmpty) return;
    final command = _goQueue.removeAt(0);
    if (!_commands.isClosed) {
      _commands.add(command);
    }
  }

  void deliverAll() {
    while (_goQueue.isNotEmpty) {
      deliverNext();
    }
  }

  @override
  void emit(int session, TransportEvent event) {
    if (!_running || session != _session) {
      throw const NetworkFfiException('emit', -5);
    }
    emitted.add((session, event));
  }

  @override
  void complete(TransportCommand command, {String? error}) {
    final forced = completeFailures[command.id] ?? failNextComplete;
    if (forced != null) throw NetworkFfiException('command result', forced);
    final pending = _pending[command.id];
    final isSend = pending?.type == TransportCommandType.send;
    if (pending == null ||
        pending.session != command.session ||
        (isSend && (!_running || command.session != _session))) {
      throw const NetworkFfiException('command result', -5);
    }
    _pending.remove(command.id);
    completed.add((command, error));
  }

  /// Emulates the real polling bridge losing its timer: first the error, then
  /// the stream closes for good.
  void fatalPollingLoss(Object error) {
    _commands.addError(error);
    _commands.close();
  }

  /// Forces an unexpected failure of the polling loop, like a broken FFI.
  void failPolling(Object error) {
    _commands.addError(error);
  }

  @override
  List<DirectNeighbor> neighbors() => const <DirectNeighbor>[];

  @override
  NetworkError? lastError() => null;

  @override
  Stream<TransportCommand> watchCommands({
    Duration interval = const Duration(milliseconds: 50),
  }) => _commands.stream;

  @override
  void stopPolling() {
    _commands.close();
  }
}
