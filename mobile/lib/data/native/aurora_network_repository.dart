import 'dart:async';

import '../../core/go_bridge.dart';
import '../../core/network_client.dart';
import '../../core/network_ffi_models.dart';
import '../../domain/models/identity.dart';
import '../../domain/models/network_snapshot.dart';
import '../../domain/repositories/network_repository.dart';
import 'aurora_bluez_transport.dart';
import 'ble_transport.dart';

enum _Phase { idle, starting, running, stopping, failed }

const _startBudget = Duration(seconds: 25);
const _stopBudget = Duration(seconds: 15);
const _snapshotInterval = Duration(seconds: 1);
const _sendQueueLimit = 128;
const _sendBudget = Duration(seconds: 8);

/// Cancellation outcome of a launch: null means success, otherwise the
/// operation finished with this error. Completing with a value instead of
/// an error keeps cancelled calls deterministic without unhandled futures.
final class _RunOutcome {
  _RunOutcome(this.error);

  final Object error;
}

/// One start attempt of the network generation. Every START command result and
/// every radio event is tied to this context instead of the current session.
/// The budget starts when the user request starts, so the preliminary power
/// poll is inside it.
final class _Run {
  TransportLaunch? launch;
  int? session;
  Timer? budgetTimer;
  final done = Completer<_RunOutcome?>();

  /// Completes with the cancellation or timeout cause; the bounded
  /// preliminary calls race against it and finish with exactly this error.
  final failed = Completer<Object>();
  _Ticket? startTicket;
}

/// One stop attempt bound to the session it belongs to. Its budget covers
/// radio cleanup plus the Go Engine stop, independent of whatever start or
/// send work was already in flight.
final class _Stop {
  final done = Completer<Object?>();
  Timer? budgetTimer;
  int? session;
  Object? goFailure;
}

/// Guarantees exactly one completion path for every polled command: the first
/// caller of [_completeOnce] wins, later ones (late handlers, budget expiry)
/// are ignored.
final class _Ticket {
  _Ticket(this.command);

  final TransportCommand command;
  bool done = false;
}

/// One queued or in-flight SEND: its deadline timer and abort channel.
final class _SendRun {
  Timer? timer;
  final abort = Completer<Object>();
}

final class _DisposeFailure implements Exception {
  _DisposeFailure(this.errors);

  final List<Object> errors;

  @override
  String toString() =>
      'Освобождение сетевого репозитория завершилось с ошибками: '
      '${errors.join('; ')}';
}

/// Owns the user intent and lifecycle states of the Aurora network. Go keeps
/// owning the Engine, neighbors and FFI queues; the radio keeps owning D-Bus.
final class AuroraNetworkRepository implements NetworkRepository {
  /// Production wiring: the real Go bridge and the real BlueZ transport.
  factory AuroraNetworkRepository(GoBridge bridge) {
    late final AuroraNetworkRepository repository;
    final radio = AuroraBluezTransport(
      onEvent: (launch, event) => repository.onTransportEvent(launch, event),
    );
    repository = AuroraNetworkRepository.raw(
      network: bridge.network,
      radio: radio,
    );
    return repository;
  }

  AuroraNetworkRepository.raw({
    required NetworkClient network,
    required BleTransport radio,
    NetworkClock clock = const SystemNetworkClock(),
  }) : _network = network,
       _radio = radio,
       _clock = clock {
    network.initialize();
    _commands = network.watchCommands().listen(
      _queueCommand,
      onError: _onPollingFailure,
      onDone: () => _onPollingFailure(StateError('Поток команд Go закрылся')),
    );
    unawaited(_refreshPower());
  }

  final NetworkClient _network;
  final BleTransport _radio;
  final NetworkClock _clock;
  final _changes = StreamController<NetworkSnapshot>.broadcast();
  final _diagnostics = <String>[];
  final _sendTickets = <int, _Ticket>{};

  /// Bounded FIFO chain of in-flight send executions of ONE generation. A
  /// new session replaces the chain: a hung old tail cannot delay its HELLO.
  Future<void> _sendChain = Future<void>.value();
  int? _sendChainSession;
  int _sendChainDepth = 0;

  /// Per-command send run: the absolute deadline (8 s from the moment the
  /// repository issued the command) with a cancelable timer and an abort
  /// channel used by STOP/dispose.
  final _sendRuns = <int, _SendRun>{};

  /// Bounded per-session record of the stop outcome, so a late STOP reports
  /// its own session's cleanup result and a retry never overwrites it.
  final _stopOutcomes = <int, Object?>{};

  StreamSubscription<TransportCommand>? _commands;
  Timer? _snapshotTimer;
  _Phase _phase = _Phase.idle;
  MeshLifecycle _lifecycle = MeshLifecycle.idle;
  String? _lastError;
  bool _powered = false;
  bool _disposed = false;
  bool _ffiUsable = true;
  bool _pollingDead = false;
  int _requestSeq = 0;
  int _lastSession = 0;
  _Run? _run;
  _Stop? _stop;
  Future<void>? _disposeFuture;

  /// Observed failures that were handled without aborting the lifecycle:
  /// unexpected ABI errors, cleanup problems, polling issues, plus the radio
  /// diagnostics (connect attempt causes) from the production transport.
  List<String> get diagnostics =>
      List.unmodifiable([..._diagnostics, ..._radio.diagnostics]);

  bool get _networkActive =>
      _phase == _Phase.starting || _phase == _Phase.running;

  NetworkSnapshot get _snapshot => NetworkSnapshot(
    available: true,
    enabled: _phase == _Phase.running,
    bluetoothEnabled: _powered,
    discovered: !_disposed && _phase == _Phase.running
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
    lifecycle: _lifecycle,
    lastError: _lastError,
  );

  @override
  Stream<NetworkSnapshot> watch() async* {
    yield _snapshot;
    yield* _changes.stream;
  }

  void _publish() {
    if (!_disposed && !_changes.isClosed) _changes.add(_snapshot);
  }

  void _diagnose(Object error) {
    _diagnostics.add('$error');
  }

  /// The failure text without Dart's `Bad state:` / `TimeoutException:` noise.
  String _errorText(Object error) => error
      .toString()
      .replaceFirst(RegExp(r'^(Bad state|TimeoutException): '), '')
      .trim();

  Future<void> _refreshPower() async {
    if (_disposed) return;
    try {
      _powered = await _radio.isPowered();
    } catch (error) {
      _powered = false;
      _diagnose(error);
    }
    _publish();
  }

  @override
  Future<void> setBluetoothEnabled(bool value) async {
    if (_disposed) throw StateError('Network repository closed');
    if (!value && _networkActive) await setEnabled(false);
    await _radio.setPowered(value);
    _powered = await _radio.isPowered();
    _publish();
  }

  @override
  Future<void> setEnabled(bool value) => value ? _enable() : _disable();

  Future<void> _enable() async {
    if (_disposed) throw StateError('Network repository closed');
    if (_pollingDead) {
      throw StateError(
        'Поток команд Go потерян: пересоздайте сетевой репозиторий',
      );
    }
    // A repeated enable joins the active attempt instead of racing it.
    final activeRun = _run;
    if (activeRun != null) {
      final outcome = await activeRun.done.future;
      if (outcome != null) throw outcome.error;
      return;
    }

    // The attempt is created before any waiting, so its budget covers the
    // preliminary poll AND the wait for the previous stop from the moment
    // of the user request.
    final seq = ++_requestSeq;
    final run = _Run();
    _run = run;
    run.budgetTimer = _clock.timer(_startBudget, () => _expireRun(run));
    try {
      // Join a stop that is already running or repeat one for the failed
      // phase; both waits share the attempt budget.
      final stop = _stop;
      if (stop != null) {
        final failure = await _bounded(stop.done.future, run);
        if (failure != null) throw failure;
        if (_disposed || seq != _requestSeq) {
          throw StateError('Запуск сети отменён');
        }
      } else if (_phase == _Phase.failed) {
        // The attempt's own repeated stop must not invalidate the attempt.
        final failure = await _bounded(
          _beginStop(invalidateAttempt: false),
          run,
        );
        if (failure != null) throw failure;
        if (_disposed || seq != _requestSeq) {
          throw StateError('Запуск сети отменён');
        }
      }
      _phase = _Phase.starting;
      _lifecycle = MeshLifecycle.starting;
      _publish();

      final powered = await _bounded(_radio.isPowered(), run);
      if (run.done.isCompleted || _disposed || seq != _requestSeq) {
        throw StateError('Запуск сети отменён');
      }
      if (!powered) {
        _powered = false;
        _publish();
        throw StateError('Bluetooth выключен в настройках устройства');
      }
      _powered = true;
      final session = _network.start();
      run.session = session;
      run.launch = TransportLaunch(session: session);
      _lastSession = session;
      final outcome = await run.done.future;
      if (outcome != null) throw outcome.error;
      _phase = _Phase.running;
      _lifecycle = MeshLifecycle.running;
      _lastError = null;
      _snapshotTimer = _clock.periodic(_snapshotInterval, () => _publish());
      _publish();
    } catch (error) {
      if (run.session == null) {
        // B1: a preliminary START failure (power poll, its exception or a
        // NetworkStart rejection) is terminal for this attempt — every
        // waiter receives the original cause, the timer is released, the
        // probe bus is closed and a retry needs no manual disable. A Go
        // session was never issued, so no Engine stop belongs here.
        if (!run.done.isCompleted) _invalidateRun(run, error);
        if (_run == run) _run = null;
        final radioReleased = await _releaseAfterAbortedStart();
        _lifecycle = MeshLifecycle.failed;
        _lastError = _errorText(error);
        _phase = radioReleased ? _Phase.idle : _Phase.failed;
        _publish();
      }
      rethrow;
    } finally {
      run.budgetTimer?.cancel();
    }
  }

  /// Closes the probe bus after a preliminary START failure. No Go session
  /// existed yet, so no Engine stop belongs here.
  Future<bool> _releaseAfterAbortedStart() async {
    try {
      await _withBudget(
        _radio.stop(),
        _stopBudget,
        TimeoutException('Остановка радио превысила 15 секунд', _stopBudget),
      );
      return true;
    } catch (error) {
      _diagnose(error);
      return false;
    }
  }

  /// Races a preliminary call against the run failure (cancellation or
  /// budget timeout) so a hung answer cannot outlive the START budget or a
  /// concurrent STOP, and the caller receives the exact cause.
  Future<T> _bounded<T>(Future<T> work, _Run run) {
    return Future.any<T>([
      work,
      run.failed.future.then<T>((error) => throw error),
    ]);
  }

  Future<void> _disable() async {
    if (_disposed) throw StateError('Network repository closed');
    ++_requestSeq;
    // Any active attempt (even one still waiting for a previous stop) loses
    // its right to continue.
    _cancelRun('Работа сети остановлена');
    switch (_phase) {
      case _Phase.idle:
        return;
      case _Phase.stopping:
        await _awaitStopOutcome(_stop!);
        return;
      case _Phase.starting:
      case _Phase.running:
      case _Phase.failed:
        final failure = await _beginStop();
        if (failure != null) throw failure;
    }
  }

  /// A FakeClock-friendly budget: the deadline comes from the injected clock,
  /// and a late result of the abandoned work cannot hurt the finished call.
  Future<T> _withBudget<T>(
    Future<T> work,
    Duration budget,
    Object timeoutError,
  ) {
    final expiry = Completer<Object>();
    final timer = _clock.timer(budget, () {
      if (!expiry.isCompleted) expiry.complete(timeoutError);
    });
    final workFuture = work;
    // Swallow a late failure of the abandoned work.
    unawaited(workFuture.then<void>((_) {}, onError: (Object _) {}));
    return Future.any<T>([
      workFuture,
      expiry.future.then<T>((error) => throw error),
    ]).whenComplete(() => timer.cancel());
  }

  Future<void> _awaitStopOutcome(_Stop stop) async {
    final failure = await stop.done.future;
    if (failure != null) throw failure;
  }

  /// Common stop path. Never waits for an in-flight START or SEND: it
  /// invalidates their contexts immediately and releases resources itself.
  /// Returns null on success or the failure that must reach the caller. An
  /// attempt's own repeated stop keeps the attempt alive.
  Future<Object?> _beginStop({bool invalidateAttempt = true}) {
    if (_phase == _Phase.stopping && _stop != null) return _stop!.done.future;
    final stop = _Stop();
    stop.session = _lastSession;
    _stop = stop;
    _phase = _Phase.stopping;
    _lifecycle = MeshLifecycle.stopping;
    _publish();
    if (invalidateAttempt) _cancelRun('Работа сети остановлена');
    for (final ticket in _sendTickets.values) {
      _completeOnce(ticket, 'Отправка отменена остановкой сети');
    }
    _sendTickets.clear();
    _cancelSendRuns('Отправка отменена остановкой сети');
    try {
      // A -4 here means Go kept the Engine running: not a successful stop.
      _network.stop();
    } catch (error) {
      stop.goFailure = error;
      _diagnose(error);
    }
    stop.budgetTimer = _clock.timer(_stopBudget, () => _expireStop(stop));
    unawaited(_stopRadio(stop));
    return stop.done.future;
  }

  void _cancelRun(String reason) {
    final run = _run;
    if (run == null) return;
    _run = null;
    _invalidateRun(run, StateError(reason));
  }

  /// Invalidates the run: the launch stops emitting, the budget stops, the
  /// polled START keeps its single result and every waiter receives the
  /// original cause object.
  void _invalidateRun(_Run run, Object cause) {
    run.launch?.active = false;
    run.budgetTimer?.cancel();
    if (!run.failed.isCompleted) run.failed.complete(cause);
    final ticket = run.startTicket;
    if (ticket != null) {
      _completeOnce(ticket, normalizeAbiError(cause));
    }
    if (!run.done.isCompleted) {
      run.done.complete(_RunOutcome(cause));
    }
  }

  void _expireRun(_Run run) {
    if (_run != run || run.done.isCompleted) return;
    final timeout = TimeoutException(
      'Запуск сети превысил 25 секунд',
      _startBudget,
    );
    if (run.launch != null) run.launch!.active = false;
    if (!run.failed.isCompleted) run.failed.complete(timeout);
    final ticket = run.startTicket;
    if (ticket != null) {
      _completeOnce(ticket, 'Запуск сети превысил 25 секунд');
    }
    run.done.complete(_RunOutcome(timeout));
    if (_run == run) _run = null;
    _beginStopInBackground();
  }

  Future<void> _stopRadio(_Stop stop) async {
    Object? failure;
    try {
      await _radio.stop();
    } catch (error) {
      failure = error;
      if (stop.done.isCompleted) _diagnose(error);
    }
    _finishStop(stop, failure);
  }

  void _finishStop(_Stop stop, Object? radioFailure) {
    if (_stop != stop || stop.done.isCompleted) return;
    stop.budgetTimer?.cancel();
    if (_stop == stop) _stop = null;
    // An unconfirmed Go stop or radio cleanup is a failed transition, never
    // a silent success.
    final failure = radioFailure ?? stop.goFailure;
    _phase = failure == null ? _Phase.idle : _Phase.failed;
    _lifecycle = failure == null ? MeshLifecycle.idle : MeshLifecycle.failed;
    // A successful stop resolves the state honestly: an earlier failure
    // reason must not outlive it as a stale diagnosis.
    _lastError = failure == null ? null : _errorText(failure);
    _rememberStopOutcome(stop.session, failure);
    stop.done.complete(failure);
    _snapshotTimer?.cancel();
    _snapshotTimer = null;
    _publish();
  }

  void _expireStop(_Stop stop) {
    if (_stop != stop || stop.done.isCompleted) return;
    _stop = null;
    _phase = _Phase.failed;
    _lifecycle = MeshLifecycle.failed;
    final timeout = TimeoutException(
      'Остановка сети превысила 15 секунд',
      _stopBudget,
    );
    _lastError = _errorText(timeout);
    // A timeout is not a confirmed cleanup: later callbacks still report it.
    _rememberStopOutcome(stop.session, timeout);
    stop.done.complete(timeout);
    _publish();
  }

  void _beginStopInBackground() {
    unawaited(
      _beginStop().then((failure) {
        if (failure != null) _diagnose(failure);
      }),
    );
  }

  void _queueCommand(TransportCommand command) {
    switch (command.type) {
      case TransportCommandType.start:
        unawaited(_handleStart(command));
      case TransportCommandType.stop:
        unawaited(_handleStop(command));
      case TransportCommandType.send:
        _queueSend(command);
    }
  }

  /// Commands of a terminated repository keep their single result path until
  /// the FFI right is revoked; afterwards late handlers never touch the
  /// native client again.
  void _queueSend(TransportCommand command) {
    // The queue belongs to the generation: a new session replaces it, so a
    // hung old tail cannot delay the HELLO of the new session.
    if (_sendChainSession != command.session) {
      _sendChainSession = command.session;
      _sendChain = Future<void>.value();
      _sendChainDepth = 0;
      _cancelSendRuns('Отправка отменена сменой поколения');
    }
    if (_sendChainDepth >= _sendQueueLimit) {
      _completeOnce(_Ticket(command), 'Очередь отправок переполнена');
      return;
    }
    _sendChainDepth++;
    final run = _SendRun();
    final remaining = _sendBudget;
    run.timer = _clock.timer(remaining, () => _expireSend(command.id));
    _sendRuns[command.id] = run;
    _sendChain = _sendChain
        .then((_) => _handleSend(command))
        .whenComplete(() => _sendChainDepth--);
  }

  Future<void> _handleStart(TransportCommand command) async {
    final run = _run;
    if (run == null ||
        command.session != run.session ||
        run.launch == null ||
        !run.launch!.active) {
      _completeOnce(_Ticket(command), 'START устарела или отменена');
      return;
    }
    final ticket = _Ticket(command);
    run.startTicket = ticket;
    String? error;
    try {
      await _radio.start(run.launch!);
    } catch (e) {
      error = normalizeAbiError(e);
    }
    final abiFailure = _completeOnce(ticket, error);
    if (!run.done.isCompleted && _run == run) {
      final failure = error ?? _abiTransitionFailure(abiFailure);
      run.done.complete(
        failure == null ? null : _RunOutcome(StateError(failure)),
      );
    }
    if ((error != null || abiFailure != null) &&
        _run == run &&
        (run.launch?.active ?? false)) {
      // Partial start failure or an unaccepted START result still leaves the
      // Engine running: the user transition must not report success.
      _beginStopInBackground();
    }
    _publish();
  }

  Future<void> _handleStop(TransportCommand command) async {
    final ticket = _Ticket(command);
    String? error;
    // The recorded original outcome of this session wins: a retry's success
    // never overwrites it (C1).
    final recorded = _stopOutcomes[command.session];
    if (recorded != null) {
      error = normalizeAbiError(recorded);
    } else {
      final stop = _stop;
      if (stop != null && stop.session == command.session) {
        // This stop belongs to the session the command came from: wait for
        // its own cleanup result.
        final failure = await stop.done.future;
        if (failure != null) error = normalizeAbiError(failure);
      }
      // A stale STOP of another session must not stop the current generation
      // nor touch its radio; with no recorded outcome it simply succeeded.
    }
    if (!_ffiUsable) return;
    final abiFailure = _completeOnce(ticket, error);
    if (abiFailure != null) _diagnose(abiFailure);
    // The record is delivered: keep the history bounded.
    _stopOutcomes.remove(command.session);
    _publish();
  }

  Future<void> _handleSend(TransportCommand command) async {
    final run = _run;
    // A valid HELLO may arrive while the transport start is still finishing
    // (the GATT application is already registered): it must not be lost.
    final usable =
        run != null &&
        command.session == run.session &&
        (run.launch?.active ?? false) &&
        (_phase == _Phase.starting || _phase == _Phase.running);
    if (!usable || command.connection == null || command.data == null) {
      _cancelSendRun(command.id, StateError('SEND устарела или неполна'));
      _completeOnce(_Ticket(command), 'SEND устарела или неполна');
      return;
    }
    final sendRun = _sendRuns[command.id];
    // One absolute 8-second deadline counted from the moment the command was
    // issued, queue waiting included. The transport receives the remaining
    // budget; the repository additionally enforces the same deadline.
    final remaining = _sendBudget;
    final ticket = _Ticket(command);
    _sendTickets[command.id] = ticket;
    String? error;
    try {
      await Future.any<Object?>([
        _radio.send(command.connection!, command.data!, budget: remaining),
        if (sendRun != null)
          sendRun.abort.future.then<Object?>((cause) => throw cause),
      ]);
    } catch (e) {
      error = normalizeAbiError(e);
    }
    _cancelSendRun(command.id, StateError('SEND завершена'));
    if (_sendTickets.remove(command.id) != null) {
      _completeOnce(ticket, error);
    }
    _publish();
  }

  /// Deadline of one SEND: the result is delivered with the timeout cause,
  /// and late fragments cannot start new work (their abort is complete).
  void _expireSend(int id) {
    final run = _sendRuns[id];
    if (run == null || run.abort.isCompleted) return;
    run.abort.complete(
      TimeoutException('Отправка превысила общий срок 8 секунд', _sendBudget),
    );
  }

  /// Cancels one send run: its deadline timer stops and the in-flight
  /// execution (if any) receives the cause.
  void _cancelSendRun(int id, Object cause) {
    final run = _sendRuns.remove(id);
    if (run == null) return;
    run.timer?.cancel();
    if (!run.abort.isCompleted) run.abort.complete(cause);
  }

  /// Cancels every send run of the current generation (STOP / dispose).
  void _cancelSendRuns(Object cause) {
    for (final id in _sendRuns.keys.toList()) {
      _cancelSendRun(id, cause);
    }
  }

  /// Bounded per-session record of a stop outcome; a retry of the cleanup
  /// never overwrites the original session's result (C1).
  void _rememberStopOutcome(int? session, Object? failure) {
    if (session == null) return;
    // The original outcome of the session wins: a repeated cleanup never
    // overwrites it before the session's STOP command is answered (C1).
    if (_stopOutcomes.containsKey(session)) return;
    _stopOutcomes[session] = failure;
    while (_stopOutcomes.length > 4) {
      final oldest = _stopOutcomes.keys.reduce((a, b) => a < b ? a : b);
      _stopOutcomes.remove(oldest);
    }
  }

  String? _abiTransitionFailure(Object? abiFailure) {
    if (abiFailure == null) return null;
    return 'Go отклонил результат START: $abiFailure';
  }

  /// The one completion path for a polled command. The expected -5 for a
  /// stale command after a stop is swallowed; every other ABI failure is
  /// returned to the caller (and diagnosed) so it cannot hide behind a
  /// successful user transition.
  Object? _completeOnce(_Ticket ticket, Object? error) {
    if (ticket.done) return null;
    if (!_ffiUsable) return null;
    ticket.done = true;
    final text = normalizeAbiError(error);
    try {
      _network.complete(ticket.command, error: text);
      return null;
    } on NetworkFfiException catch (failure) {
      if (failure.code != -5) {
        _diagnose(failure);
        return failure;
      }
      return null;
    } catch (failure) {
      _diagnose(failure);
      return failure;
    }
  }

  /// Events arrive tied to the launch that produced them; only launches that
  /// are still active can reach their own Go session.
  void onTransportEvent(TransportLaunch launch, TransportEvent event) {
    if (_disposed || !launch.active || !_ffiUsable) return;
    try {
      _network.emit(
        launch.session,
        TransportEvent(
          event.type,
          event.connection,
          data: event.data,
          error: normalizeAbiError(event.error),
        ),
      );
    } on NetworkFfiException catch (error) {
      // -5 is the expected result for events of a stopped session.
      if (error.code != -5) _diagnose(error);
    } catch (error) {
      _diagnose(error);
    }
    _publish();
  }

  /// A polling error or an unexpected stream close is one fatal loss: the
  /// first callback runs the single coordinated stop and finishes every
  /// pending wait; later callbacks (done after error) do nothing, and new
  /// enables are rejected until the repository is recreated.
  void _onPollingFailure(Object error) {
    _diagnose(error);
    if (_pollingDead) return;
    _pollingDead = true;
    if (_disposed) return;
    final run = _run;
    if (run != null && !run.done.isCompleted) {
      _invalidateRun(run, StateError('Поток команд Go прервался: $error'));
      if (_run == run) _run = null;
    }
    for (final ticket in _sendTickets.values) {
      _completeOnce(ticket, 'Поток команд Go прервался');
    }
    _sendTickets.clear();
    _beginStopInBackground();
    _publish();
  }

  Future<void> dispose() {
    return _disposeFuture ??= _disposeNow();
  }

  Future<void> _disposeNow() async {
    if (_disposed) return;
    _disposed = true;
    // B2: the probe ban acts from the very beginning of the dispose.
    _radio.prohibitProbe();
    final errors = <Object>[];
    _cancelRun('Репозиторий закрыт');
    for (final ticket in _sendTickets.values) {
      _completeOnce(ticket, 'Репозиторий закрыт');
    }
    _sendTickets.clear();
    _cancelSendRuns('Репозиторий закрыт');
    Object? stopFailure;
    final stop = _stop;
    if (stop != null) {
      // Join the running stop: it keeps its own budget, joining extends
      // nothing.
      try {
        stopFailure = await stop.done.future;
      } catch (error) {
        stopFailure = error;
      }
    } else if (_phase != _Phase.idle) {
      try {
        stopFailure = await _withBudget(
          _beginStop(),
          _stopBudget,
          TimeoutException(
            'Остановка сети превысила 15 секунд при dispose',
            _stopBudget,
          ),
        );
      } catch (error) {
        stopFailure = error;
      }
    }
    if (stopFailure != null) errors.add(stopFailure);
    if (stopFailure is TimeoutException) {
      // The stop budget expired: the radio reply is still held. Finish this
      // caller with the failure, run the release in the background and keep
      // it observable; never await the same radio.stop() again.
      unawaited(
        _radio.stop().catchError((Object error) {
          _diagnose(error);
        }),
      );
    } else {
      // Best-effort bounded cleanup of whatever the stop path left behind.
      try {
        await _withBudget(
          _radio.stop(),
          _stopBudget,
          TimeoutException(
            'Остановка радио превысила 15 секунд при dispose',
            _stopBudget,
          ),
        );
      } catch (error) {
        errors.add(error);
      }
    }
    if (_network.state == NetworkEngineState.running) {
      // GoBridge.close refuses to run while the Engine is alive; only stop,
      // never any close bypass.
      try {
        _network.stop();
      } catch (error) {
        errors.add(error);
      }
    }
    // Independent steps run even after a held radio reply.
    try {
      await _commands?.cancel();
    } catch (error) {
      errors.add(error);
    }
    try {
      _network.stopPolling();
    } catch (error) {
      errors.add(error);
    }
    _snapshotTimer?.cancel();
    _snapshotTimer = null;
    _stopOutcomes.clear();
    try {
      await _changes.close();
    } catch (error) {
      errors.add(error);
    }
    // Revoke the FFI right last: every permitted complete attempt above had
    // its chance, late callbacks must not touch the native client anymore.
    _ffiUsable = false;
    if (errors.isNotEmpty) throw _DisposeFailure(errors);
  }
}
