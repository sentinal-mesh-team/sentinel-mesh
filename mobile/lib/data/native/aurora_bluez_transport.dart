import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dbus/dbus.dart';

import '../../core/network_client.dart';
import '../../core/network_ffi_models.dart';
import 'aurora_bluez_gatt.dart';
import 'ble_frames.dart';
import 'ble_transport.dart';
import 'bluez_client.dart';
import 'network_diagnostics.dart';

const _adapterInterface = 'org.bluez.Adapter1';
const _deviceInterface = 'org.bluez.Device1';
const _gattServiceInterface = 'org.bluez.GattService1';
const _characteristicInterface = 'org.bluez.GattCharacteristic1';
const _gattManagerInterface = 'org.bluez.GattManager1';
const _advertisingManagerInterface = 'org.bluez.LEAdvertisingManager1';

/// Common budget of one full packet send; it covers all fragments instead of
/// restarting for each D-Bus call.
const sendBudget = Duration(seconds: 8);

/// Непродлеваемый срок ожидания готового GATT соседа внутри одной попытки
/// подключения: снимки BlueZ опрашиваются каждые 250 мс, но сам срок не
/// продлевается ни снимками, ни сигналами.
const gattWaitBudget = Duration(seconds: 10);

/// Срок одного снимка ObjectManager: зависший запрос не может остановить
/// попытку подключения дольше этого времени.
const snapshotBudget = Duration(seconds: 5);

/// Reports a failed lifecycle cleanup or a start whose cleanup already
/// reported problems. [cause] keeps the primary reason and [cleanupErrors]
/// keeps every release failure so diagnostics are never lost and an
/// unconfirmed remote release is never reported as success.
final class BleLifecycleException implements Exception {
  BleLifecycleException(
    this.message, {
    this.cause,
    this.cleanupErrors = const [],
  });

  final String message;
  final Object? cause;
  final List<Object> cleanupErrors;

  @override
  String toString() {
    final parts = [message];
    final cause = this.cause;
    if (cause != null) parts.add('reason: $cause');
    for (final error in cleanupErrors) {
      parts.add('cleanup: $error');
    }
    return parts.join('; ');
  }
}

enum _LinkRole { central, peripheral }

/// One physical GATT link. Every new connection — including a reconnect to
/// the same D-Bus path — receives a fresh sequence number, so stale bytes or
/// events of the old link can never be attributed to the new one.
final class _Link {
  _Link(this.role, this.seq, this.path)
    : id = ConnectionId(
        '${role == _LinkRole.central ? 'central' : 'peripheral'}:$seq:$path',
      );

  final _LinkRole role;
  final int seq;
  final String path;
  final ConnectionId id;
  final BleFrameAssembler assembler = BleFrameAssembler();
  DBusObjectPath? peerCharacteristic;
  int mtu = BleFrames.minAttMtu;
  bool alive = true;
}

/// Mutable state of one transport launch; [AuroraBluezTransport._session]
/// holds the current generation and every async boundary compares against it.
/// Сосед не предъявил готовый GATT (подключённое устройство, наш сервис и
/// характеристика с write/notify) за ограниченный срок попытки: планируется
/// ограниченный повтор вместо отказа всего локального Mesh.
final class _PeerServicesUnavailable implements Exception {
  _PeerServicesUnavailable(
    this.device, {
    required this.servicesResolved,
    this.connectPending = false,
  });

  final DBusObjectPath device;

  /// True when the peer reported ServicesResolved while the mesh
  /// characteristic was still absent from its object tree.
  final bool servicesResolved;

  /// True, когда BlueZ всё ещё держит незавершённый Connect (ответ превысил
  /// срок или вернул InProgress): попытка закончилась без новых запросов,
  /// повтор восстанавливается только через свежий снимок.
  final bool connectPending;

  @override
  String toString() {
    if (connectPending) {
      return 'Подключение соседа не завершилось готовым GATT за срок '
          'ожидания (${device.value})';
    }
    return servicesResolved
        ? 'GATT сервис соседа не найден после ServicesResolved (${device.value})'
        : 'GATT сервис соседа не найден (${device.value})';
  }
}

final class _Session {
  _Session(this.id, this.launch, this.client);

  /// Session number for diagnostics records.
  final int id;
  final TransportLaunch launch;
  final BluezClient client;
  DBusObjectPath? adapterPath;

  /// Per-device count of scheduled central connect retries after an
  /// incomplete GATT resolution; bounded and cancelled by teardown or the
  /// peer disappearing.
  final centralRetries = <String, int>{};
  Timer? centralRetryTimer;
  Timer? centralRetryGateTimer;

  /// Устройства с ещё не сработавшим шлюзом повтора: единая проверка по
  /// сигналу не запускает вторую попытку поверх запланированной.
  final centralRetryPending = <String>{};

  /// Устройство, чей повтор занимает единственный слот таймера повтора.
  String? centralRetryTimerDevice;

  /// Устройства с неопределённым Connect: ответ истёг или пришёл InProgress,
  /// поэтому завершение запроса в BlueZ не подтверждено. Пока состояние
  /// держится, попытки не посылают новый Connect и восстанавливаются только
  /// через проверку GATT; снимают его подтверждённые факты — открытый линк,
  /// сигнал Connected=false или исчезновение устройства.
  final connectIndefinite = <String>{};

  /// Last device properties seen for a central attempt path (kept bounded:
  /// one entry per in-flight/retry device).
  final lastDeviceProperties = <String, Map<String, DBusValue>>{};
  final List<MeshBluezObject> objects = <MeshBluezObject>[];

  /// D-Bus calls already sent to BlueZ that may still be awaiting a reply.
  /// Teardown waits for their settlement before releasing by final flags, so
  /// a late success is still unregistered.
  final Set<Future<void>> pendingRemote = <Future<void>>{};

  /// Bytes of every peripheral notification actually emitted, bounded to the
  /// recent history; the observable notify boundary of the transport.
  final notifyLog = <Uint8List>[];

  MeshGattCharacteristic? characteristic;
  bool applicationRegistered = false;
  bool advertisementRegistered = false;
  bool discovering = false;
  bool tornDown = false;
  StreamSubscription<BluezSignal>? signals;
  Future<void>? teardownFuture;

  final Completer<void> _aborted = Completer<void>();

  /// Завершается при разборке сессии: отменяемые ожидания попыток (пауза
  /// опроса, ограниченный снимок) заканчиваются вместе с ней, а не ждут
  /// внешнего события после STOP.
  Future<void> get aborted => _aborted.future;
  final List<Object> cleanupErrors = <Object>[];
  final List<_Link> links = <_Link>[];

  /// Generation of the running automatic connect attempt, with the device
  /// path it targets; a gone or disconnected peer invalidates it.
  int? centralAttempt;
  DBusObjectPath? centralAttemptPath;
}

final class _TransportAborted implements Exception {
  const _TransportAborted();

  @override
  String toString() => 'BLE transport operation aborted';
}

/// Aurora-specific BlueZ transport. Each physical GATT link has its own ID;
/// the NodeID is learned only when Go decodes the opaque HELLO packet.
final class AuroraBluezTransport implements BleTransport {
  AuroraBluezTransport({
    required BleEventSink onEvent,
    BluezClient? client,
    NetworkClock clock = const SystemNetworkClock(),
  }) : _onEvent = onEvent,
       _externalClient = client,
       _clock = clock;

  final BleEventSink _onEvent;
  final NetworkClock _clock;
  final BluezClient? _externalClient;
  BluezClient? _client;
  _Session? _session;
  int _linkSeq = 0;
  bool _probeAllowed = true;
  Future<void>? _notifyGate;
  Future<void>? _activeStop;
  int _connectSeq = 0;
  final _diagnostics = <String>[];
  var _sessionSeq = 0;

  /// Holds or releases peripheral notifications. Tests use it to keep the
  /// notify emission pending and observe its timeout and cancellation.
  void holdPeripheralNotifies(Future<void>? gate) => _notifyGate = gate;

  /// Whether power probing is prohibited. Exposed for regression tests on
  /// the concrete class.
  bool get probeProhibited => !_probeAllowed;

  /// Запланирован ли шлюз ограниченного повтора попытки. Тесты ожидают
  /// именно его: у транспорта есть краткоживущие сроки ограниченных снимков,
  /// которые шлюзом повтора не являются.
  bool get centralRetryGatePending => _session?.centralRetryTimer != null;

  @override
  List<String> get diagnostics => List.unmodifiable(_diagnostics);

  /// Writes one diagnostics record into the device-side file sink (see
  /// [NetworkDiagnostics]) and keeps the in-memory copy for the getter.
  void _logDiagnostics(String message, {String? link, Object? error}) {
    _diagnostics.add(error == null ? message : '$message: $error');
    if (_diagnostics.length > 256) {
      _diagnostics.removeRange(0, _diagnostics.length - 256);
    }
    NetworkDiagnostics.log(
      'transport',
      session: _session == null ? null : '${_session!.id}',
      link: link,
      error: error ?? message,
    );
  }

  /// Lifecycle record of the repository-visible transport stage.
  void _logStage(String stage, {String? link, Object? error}) {
    NetworkDiagnostics.log(
      stage,
      session: _session == null ? null : '${_session!.id}',
      link: link,
      error: error,
    );
  }

  /// Number of link objects the current generation still holds. Exposed for
  /// reconnect-cycle regression tests on the concrete class.
  int get heldLinks => _session?.links.length ?? 0;

  BluezClient get _bus => _client ??= _externalClient ?? SystemBluezClient();

  /// Events leave only through the launch that produced them, only while the
  /// session is the current generation. Disconnected events are allowed after
  /// the link died: they describe the end of that link.
  void _emit(
    _Session session,
    _Link link,
    TransportEvent event, {
    bool requireLiveLink = true,
  }) {
    if (session != _session ||
        session.tornDown ||
        !session.launch.active ||
        (requireLiveLink && !link.alive)) {
      return;
    }
    _logStage('event.${event.type.name}', link: link.id.value);
    _onEvent(session.launch, event);
  }

  void _checkCurrent(_Session session) {
    if (session != _session || session.tornDown || !session.launch.active) {
      throw const _TransportAborted();
    }
  }

  bool _attemptCurrent(_Session session, int attempt, DBusObjectPath device) =>
      _isCurrent(session) &&
      session.centralAttempt == attempt &&
      session.centralAttemptPath == device;

  /// Retires a link, reports its Disconnected while the session is still
  /// current and removes the object, so reconnect cycles cannot accumulate
  /// dead link state.
  void _retireLink(_Session session, _Link link) {
    if (!link.alive) return;
    link.alive = false;
    link.assembler.reset();
    _emit(
      session,
      link,
      TransportEvent(TransportEventType.disconnected, link.id),
      requireLiveLink: false,
    );
    session.links.remove(link);
  }

  @override
  Future<bool> isPowered() async {
    // Capture the concrete client owner once: a late continuation must never
    // obtain a fresh client through the lazy getter after a stop or dispose.
    final client = _probeClient();
    final path = await _findAdapter(client);
    _checkProbe(client);
    final value = await client.getProperty(path, _adapterInterface, 'Powered');
    _checkProbe(client);
    return value.asBoolean();
  }

  @override
  Future<void> setPowered(bool value) async {
    final client = _probeClient();
    final path = await _findAdapter(client);
    _checkProbe(client);
    await client.setProperty(
      path,
      _adapterInterface,
      'Powered',
      DBusBoolean(value),
    );
    _checkProbe(client);
  }

  /// The one client this probe operation owns from its start. It is recorded
  /// in the transport, so a concurrent stop invalidates it by identity; the
  /// lazy getter is not consulted again after async boundaries.
  BluezClient _probeClient() {
    if (!_probeAllowed) {
      throw StateError('Power probing is prohibited after repository dispose');
    }
    return _client ??= _externalClient ?? SystemBluezClient();
  }

  void _checkProbe(BluezClient client) {
    if (!_probeAllowed || !identical(_client, client)) {
      throw StateError('Power probe cancelled: transport stopped or disposed');
    }
  }

  @override
  void prohibitProbe() {
    _probeAllowed = false;
  }

  Future<DBusObjectPath> _findAdapter(BluezClient client) async {
    final objects = await client.getManagedObjects();
    for (final entry in objects.entries) {
      final interfaces = entry.value.keys.toSet();
      if (interfaces.contains(_adapterInterface) &&
          interfaces.contains(_gattManagerInterface) &&
          interfaces.contains(_advertisingManagerInterface)) {
        return entry.key;
      }
    }
    throw StateError('Адаптер Aurora не поддерживает BLE GATT и рекламу');
  }

  @override
  Future<void> start(TransportLaunch launch) async {
    if (_session != null) throw StateError('BLE transport already started');
    final client = _bus;
    final session = _Session(++_sessionSeq, launch, client);
    _session = session;
    try {
      final adapterPath = await _findAdapter(client);
      _checkCurrent(session);
      session.adapterPath = adapterPath;
      final powered = await client.getProperty(
        adapterPath,
        _adapterInterface,
        'Powered',
      );
      _checkCurrent(session);
      if (!powered.asBoolean()) {
        throw StateError('Bluetooth выключен в настройках устройства');
      }

      final root = MeshGattRoot();
      final service = MeshGattService();
      final characteristic = MeshGattCharacteristic(
        onWrite: (device, frame, mtu) =>
            _receivePeripheral(session, device, frame, mtu),
        onNotifyChanged: (enabled) {
          if (!enabled) _peripheralNotifyGone(session);
        },
        onNotify: (bytes) async {
          // A test may hold the peripheral notification to observe its
          // timeout and cancellation.
          final gate = _notifyGate;
          if (gate != null) await gate;
          session.notifyLog.add(bytes);
          if (session.notifyLog.length > 128) {
            session.notifyLog.removeAt(0);
          }
          final char = session.characteristic;
          if (char != null) {
            await char.emitPropertiesChanged(
              _characteristicInterface,
              changedProperties: {'Value': DBusArray.byte(bytes)},
            );
          }
        },
      );
      final advertisement = MeshAdvertisement();
      session.characteristic = characteristic;
      for (final object in [root, service, characteristic, advertisement]) {
        session.objects.add(object);
        await _trackRemote(session, client.registerObject(object));
        _checkCurrent(session);
      }
      await _acquireRemote(
        session,
        client.callMethod(
          adapterPath,
          _gattManagerInterface,
          'RegisterApplication',
          [DBusObjectPath(meshRootPath), DBusDict.stringVariant({})],
        ),
        getClaim: (s) => s.applicationRegistered,
        setClaim: (s, value) => s.applicationRegistered = value,
        name: 'RegisterApplication',
      );
      await _acquireRemote(
        session,
        client.callMethod(
          adapterPath,
          _advertisingManagerInterface,
          'RegisterAdvertisement',
          [DBusObjectPath(meshAdvertisementPath), DBusDict.stringVariant({})],
        ),
        getClaim: (s) => s.advertisementRegistered,
        setClaim: (s, value) => s.advertisementRegistered = value,
        name: 'RegisterAdvertisement',
      );

      session.signals = client.signals.listen(
        (signal) => _onSignal(session, signal),
      );
      await _trackRemote(
        session,
        client.callMethod(
          adapterPath,
          _adapterInterface,
          'SetDiscoveryFilter',
          [
            DBusDict.stringVariant({
              'UUIDs': DBusArray.string([meshServiceUuid]),
              'Transport': DBusString('le'),
            }),
          ],
        ),
      );
      _checkCurrent(session);
      await _acquireRemote(
        session,
        client.callMethod(adapterPath, _adapterInterface, 'StartDiscovery', []),
        getClaim: (s) => s.discovering,
        setClaim: (s, value) => s.discovering = value,
        name: 'StartDiscovery',
      );

      final objects = await client.getManagedObjects();
      for (final entry in objects.entries) {
        _considerDevice(session, entry.key, entry.value[_deviceInterface]);
      }
    } catch (cause) {
      await _teardown(session);
      if (session != _session) {
        // A concurrent stop already reported this session's cleanup.
        rethrow;
      }
      _session = null;
      if (session.cleanupErrors.isEmpty) rethrow;
      throw BleLifecycleException(
        'BLE start failed and its cleanup reported errors',
        cause: cause,
        cleanupErrors: session.cleanupErrors,
      );
    }
  }

  /// Tracks a remote call that was already sent: teardown waits for its
  /// settlement and then releases by the final registration flags.
  Future<void> _trackRemote(_Session session, Future<void> work) {
    // A client may expose a typed Future through Future<void>; explicitly
    // map to void before swallowing its failure in the background tracker.
    final settled = work.then<void>((_) {}, onError: (Object _) {});
    session.pendingRemote.add(settled);
    unawaited(
      settled.whenComplete(() => session.pendingRemote.remove(settled)),
    );
    return work;
  }

  /// Acquires a remote resource. The claim is recorded before the call, so
  /// teardown releases by the final flag even when the reply settles after
  /// the flag check. A plain failure withdraws the claim; a timeout keeps it
  /// (the system result is indefinite — the release is still attempted) and
  /// stays visible in diagnostics.
  Future<void> _acquireRemote(
    _Session session,
    Future<void> work, {
    required bool Function(_Session session) getClaim,
    required void Function(_Session session, bool value) setClaim,
    required String name,
  }) async {
    setClaim(session, true);
    _logStage('$name.begin', link: _adapterLink(session));
    try {
      await _trackRemote(session, work);
      _checkCurrent(session);
      _logStage('$name.ok', link: _adapterLink(session));
    } on TimeoutException {
      // The reply timeout does not prove the system call failed: the
      // release is still attempted and the indefinite result stays visible.
      _logDiagnostics(
        '$name timed out: the release will still be attempted',
        error: 'result indefinite',
      );
      rethrow;
    } catch (error) {
      setClaim(session, false);
      _logStage('$name.fail', link: _adapterLink(session), error: error);
      rethrow;
    }
  }

  /// Stable diagnostics link tag of the session adapter (null outside a
  /// start attempt).
  String? _adapterLink(_Session session) => session.adapterPath?.value;

  @override
  Future<void> stop() {
    // Concurrent callers await one cleanup; after it settles a sequential
    // caller starts a fresh attempt.
    return _activeStop ??= _doStop().whenComplete(() => _activeStop = null);
  }

  Future<void> _doStop() async {
    final session = _session;
    final client = _client;
    _session = null;
    _client = null;
    final errors = <Object>[];
    if (session != null) {
      await _teardown(session);
      errors.addAll(session.cleanupErrors);
    }
    if (client != null) {
      try {
        await client.close();
      } catch (error) {
        errors.add(error);
      }
    }
    if (errors.isNotEmpty) {
      throw BleLifecycleException(
        'BLE stop cleanup failed',
        cleanupErrors: errors,
      );
    }
  }

  /// Releases every resource the session acquired. Concurrent callers share
  /// the same teardown future. First, in-flight remote calls settle (a late
  /// success still counts), then every acquired registration is released by
  /// its final flag. The D-Bus client is closed by [stop] only.
  Future<void> _teardown(_Session session) {
    return session.teardownFuture ??= _doTeardown(session);
  }

  Future<void> _doTeardown(_Session session) async {
    session.tornDown = true;
    // Отменяемые ожидания попыток заканчиваются сразу: поздние ответы не
    // должны оживать после разборки.
    session._aborted.complete();
    final client = session.client;
    final signals = session.signals;
    session.signals = null;
    if (signals != null) {
      try {
        await signals.cancel();
      } catch (error) {
        session.cleanupErrors.add(error);
      }
    }
    for (final link in session.links.toList()) {
      link.alive = false;
      link.assembler.reset();
    }
    session.centralAttempt = null;
    // Pending bounded retries must not fire after the teardown.
    session.centralRetryTimer?.cancel();
    session.centralRetryTimer = null;
    session.centralRetryTimerDevice = null;
    session.centralRetries.clear();
    session.centralRetryPending.clear();
    session.lastDeviceProperties.clear();
    if (session.pendingRemote.isNotEmpty) {
      // A late success of an already sent call must still be released below.
      await Future.wait(session.pendingRemote.toList());
    }
    final adapterPath = session.adapterPath;
    if (session.discovering && adapterPath != null) {
      session.discovering = false;
      try {
        await client.callMethod(
          adapterPath,
          _adapterInterface,
          'StopDiscovery',
          [],
        );
        _logStage('stop.discovery.ok', link: adapterPath.value);
      } on TimeoutException catch (error) {
        // The reply timeout does not prove the release: keep the fact that
        // the discovery session may remain allocated.
        session.cleanupErrors.add(error);
        NetworkDiagnostics.log(
          'stop.discovery.timeout',
          session: '${session.id}',
          error: 'release unconfirmed, session may remain',
        );
      } catch (error) {
        session.cleanupErrors.add(error);
        _logStage('stop.discovery.fail', link: adapterPath.value, error: error);
      }
    }
    if (session.advertisementRegistered && adapterPath != null) {
      session.advertisementRegistered = false;
      try {
        await client.callMethod(
          adapterPath,
          _advertisingManagerInterface,
          'UnregisterAdvertisement',
          [DBusObjectPath(meshAdvertisementPath)],
        );
        _logStage('stop.unregister-advertisement.ok', link: adapterPath.value);
      } on Object catch (error) {
        session.cleanupErrors.add(error);
        _logStage(
          'stop.unregister-advertisement.fail',
          link: adapterPath.value,
          error: error,
        );
      }
    }
    if (session.applicationRegistered && adapterPath != null) {
      session.applicationRegistered = false;
      try {
        await client.callMethod(
          adapterPath,
          _gattManagerInterface,
          'UnregisterApplication',
          [DBusObjectPath(meshRootPath)],
        );
        _logStage('stop.unregister-application.ok', link: adapterPath.value);
      } on Object catch (error) {
        session.cleanupErrors.add(error);
        _logStage(
          'stop.unregister-application.fail',
          link: adapterPath.value,
          error: error,
        );
      }
    }
    for (final object in session.objects) {
      try {
        await client.unregisterObject(object);
      } catch (error) {
        session.cleanupErrors.add(error);
      }
    }
    session.objects.clear();
    session.characteristic = null;
    session.links.clear();
  }

  bool _isCurrent(_Session session) => session == _session && !session.tornDown;

  Future<void> _onSignal(_Session session, BluezSignal signal) async {
    if (!_isCurrent(session)) return;
    switch (signal) {
      case BluezInterfacesAdded(:final path, :final interfacesAndProperties):
        _considerDevice(
          session,
          path,
          interfacesAndProperties[_deviceInterface],
        );
        // Появление GATT-объекта соседа может достроить цепочку
        // принадлежности после позднего разрешения сервисов: единая
        // проверка восстанавливает подписку без нового Connect.
        if (interfacesAndProperties.containsKey(_characteristicInterface)) {
          _peerGattAppeared(session, path);
        }
      case BluezInterfacesRemoved(:final path, :final interfaces):
        if (interfaces.contains(_deviceInterface)) {
          _centralAttemptCancelled(session, path);
          _deviceGone(session, path);
        }
      case BluezPropertiesChanged(
        :final path,
        :final interface,
        :final changedProperties,
      ):
        if (interface == _deviceInterface) {
          final connected = changedProperties['Connected'];
          if (connected != null && !connected.asBoolean()) {
            final oldLink = _liveLinkByPath(session, path.value);
            final peer = oldLink?.role == _LinkRole.central
                ? session.lastDeviceProperties[path.value]
                : null;
            _centralAttemptCancelled(session, path);
            _deviceGone(session, path);
            // BlueZ can keep the same device object and UUIDs after a drop.
            // A known central peer must not depend on a new UUIDs signal.
            if (peer != null) {
              session.lastDeviceProperties[path.value] = peer;
              _scheduleCentralRetry(
                session,
                path,
                StateError('BLE peer disconnected'),
              );
            }
          }
          if (changedProperties.containsKey('UUIDs')) {
            _considerDevice(session, path, changedProperties);
          } else if ((connected?.asBoolean() ?? false) ||
              changedProperties.containsKey('ServicesResolved')) {
            // BlueZ сам подключил устройство или разрешил сервисы после
            // разрыва: единая проверка готового GATT без нового Connect.
            _unifiedDeviceCheck(session, path);
          }
        } else if (interface == _characteristicInterface) {
          _centralValue(session, path, changedProperties);
        }
    }
  }

  /// A gone or disconnected peer invalidates the running connect attempt
  /// before a link exists, so its late StartNotify reply stays inert.
  void _centralAttemptCancelled(_Session session, DBusObjectPath device) {
    if (session.centralAttemptPath == device &&
        session.centralAttempt != null) {
      session.centralAttempt = null;
    }
    _cancelCentralRetry(session, device);
  }

  void _centralValue(
    _Session session,
    DBusObjectPath path,
    Map<String, DBusValue> properties,
  ) {
    final value = properties['Value'];
    if (value == null) return;
    final link = _liveLinkByCharacteristic(session, path);
    if (link == null) return;
    try {
      final packet = link.assembler.accept(
        Uint8List.fromList(value.asByteArray().toList()),
      );
      if (packet != null) {
        _emit(
          session,
          link,
          TransportEvent(TransportEventType.received, link.id, data: packet),
        );
      }
    } catch (error) {
      // Bad remote frames affect only their own link, never the signal loop.
      _emit(
        session,
        link,
        TransportEvent(TransportEventType.sendFailed, link.id, error: '$error'),
      );
    }
  }

  _Link? _liveLinkByCharacteristic(_Session session, DBusObjectPath path) {
    for (final link in session.links) {
      if (link.alive &&
          link.role == _LinkRole.central &&
          link.peerCharacteristic == path) {
        return link;
      }
    }
    return null;
  }

  void _considerDevice(
    _Session session,
    DBusObjectPath path,
    Map<String, DBusValue>? properties,
  ) {
    if (!_isCurrent(session) ||
        properties == null ||
        session.centralAttempt != null ||
        _liveCentralLink(session) != null) {
      return;
    }
    if (_liveLinkByPath(session, path.value) != null) return;
    final uuids = properties['UUIDs'];
    if (uuids == null ||
        !uuids.asStringArray().any(
          (uuid) => uuid.toLowerCase() == meshServiceUuid,
        )) {
      return;
    }
    // Keep the device properties for bounded retries after an incomplete
    // peer GATT resolution.
    session.lastDeviceProperties[path.value] = properties;
    final attempt = ++_connectSeq;
    session.centralAttempt = attempt;
    session.centralAttemptPath = path;
    _logStage('central.attempt.begin', link: path.value);
    unawaited(
      _connectCentral(session, path, attempt).whenComplete(() {
        if (session.centralAttempt == attempt) {
          session.centralAttempt = null;
        }
      }),
    );
  }

  /// Единая проверка по сигналу об изменении состояния устройства
  /// (Connected, ServicesResolved) или появлении его GATT-объекта. Без
  /// активной попытки, живого central-линка и шлюза повтора сохранённые
  /// свойства устройства запускают новую попытку, которая перед любым
  /// Connect сверяет готовность GATT по свежему снимку.
  void _unifiedDeviceCheck(_Session session, DBusObjectPath device) {
    if (session.centralRetryPending.contains(device.value)) return;
    final properties = session.lastDeviceProperties[device.value];
    if (properties == null) return;
    _considerDevice(session, device, properties);
  }

  /// Выводит путь устройства из пути появившейся характеристики соседа
  /// (…/dev_XX/serviceYYYY/charZZZZ) и запускает единую проверку.
  void _peerGattAppeared(_Session session, DBusObjectPath characteristic) {
    final value = characteristic.value;
    final serviceCut = value.lastIndexOf('/');
    final deviceCut = serviceCut <= 0
        ? -1
        : value.lastIndexOf('/', serviceCut - 1);
    if (deviceCut <= 0) return;
    _unifiedDeviceCheck(session, DBusObjectPath(value.substring(0, deviceCut)));
  }

  /// A central attempt finished while the peer GATT service/characteristic
  /// was not fully resolved. BlueZ keeps discovering: the characteristic may
  /// appear shortly afterwards, so a bounded retry is scheduled instead of
  /// leaving the peer undiscovered until it re-appears. Retries are cancelled
  /// by teardown, the session or the peer disappearing; the per-device count
  /// keeps them finite.
  void _scheduleCentralRetry(
    _Session session,
    DBusObjectPath device,
    Object cause,
  ) {
    if (!_isCurrent(session)) return;
    final retries = session.centralRetries[device.value] ?? 0;
    if (retries >= 2) {
      _logDiagnostics(
        'central retry limit reached',
        link: device.value,
        error: cause,
      );
      return;
    }
    session.centralRetries[device.value] = retries + 1;
    // Освобождаем слот таймера за предыдущим устройством, чтобы его шлюз
    // не блокировал единую проверку по сигналу для других устройств.
    final previous = session.centralRetryTimerDevice;
    if (previous != null && previous != device.value) {
      session.centralRetryPending.remove(previous);
    }
    session.centralRetryTimer?.cancel();
    session.centralRetryTimerDevice = device.value;
    session.centralRetryPending.add(device.value);
    session.centralRetryTimer = _clock.timer(const Duration(seconds: 3), () {
      session.centralRetryTimer = null;
      session.centralRetryPending.remove(device.value);
      session.centralRetryTimerDevice = null;
      if (!_isCurrent(session)) return;
      final properties = session.lastDeviceProperties[device.value];
      if (properties == null) return;
      _logStage(
        'central.retry.start',
        link: device.value,
        error: 'attempt ${retries + 1}',
      );
      _considerDevice(session, device, properties);
    });
  }

  /// Cancels a pending retry for [path] (peer gone or connection dropped).
  void _cancelCentralRetry(_Session session, DBusObjectPath path) {
    final key = path.value;
    if (session.centralRetries.containsKey(key)) {
      session.centralRetries.remove(key);
    }
    if (session.centralRetryTimerDevice == key) {
      session.centralRetryTimer?.cancel();
      session.centralRetryTimer = null;
      session.centralRetryTimerDevice = null;
    }
    session.centralRetryPending.remove(key);
  }

  _Link? _liveCentralLink(_Session session) {
    for (final link in session.links) {
      if (link.alive && link.role == _LinkRole.central) return link;
    }
    return null;
  }

  _Link? _liveLinkByPath(_Session session, String path) {
    for (final link in session.links) {
      if (link.alive && link.path == path) return link;
    }
    return null;
  }

  /// Одна попытка подключения central-линка. Перед любым новым Connect
  /// сверяется свежий снимок BlueZ: готовый GATT (сервис и характеристика
  /// Mesh при подключённом устройстве) восстанавливает собственную подписку
  /// без нового запроса — повторный Connect к уже подключённому устройству
  /// давал тайм-ауты, InProgress и profile-unavailable в журнале 1.3.0-1.
  /// Ответ Connect с AlreadyConnected уходит в проверку GATT, тайм-аут и
  /// InProgress — в ограниченное ожидание текущего подключения без нового
  /// запроса поверх него. Неопределённое состояние Connect сохраняется между
  /// попытками сессии: последующие попытки восстанавливаются только проверкой
  /// GATT. Подписка подтверждается только собственным успешным StartNotify;
  /// линк открывается после повторной сверки сессии, попытки и GATT.
  Future<void> _connectCentral(
    _Session session,
    DBusObjectPath device,
    int attempt,
  ) async {
    // Собственная подписка этой попытки: только её успешный ответ открывает
    // линк; чужое Notifying=true доказательством не служит.
    var subscribed = false;
    try {
      final initial = await _boundedSnapshot(session);
      if (!_attemptCurrent(session, attempt, device)) return;
      _checkCurrent(session);
      var characteristic = _ownedPeerCharacteristic(initial, device);
      // Неопределённое состояние предыдущей попытки сохраняется между
      // попытками: пока Connect в BlueZ не подтверждён, новый запрос не
      // запускается.
      var connectPending = session.connectIndefinite.contains(device.value);
      var peerResolved = false;
      if (characteristic == null) {
        final connected =
            initial[device]?[_deviceInterface]?['Connected']?.asBoolean() ??
            false;
        if (!connected && !connectPending) {
          // Ровно один Connect на попытку: уже подключённое устройство
          // повторным запросом не дёргается.
          try {
            await session.client.callMethod(
              device,
              _deviceInterface,
              'Connect',
              [],
            );
          } on DBusMethodResponseException catch (error) {
            final message = error.toString();
            if (message.contains('AlreadyConnected')) {
              // BlueZ держит линк: решение принимает проверка GATT ниже.
            } else if (message.contains('org.bluez.Error.InProgress')) {
              // Поздний ответ отменённого поколения состояние сессии
              // не меняет: актуальность попытки проверяется до записи.
              if (!_attemptCurrent(session, attempt, device)) return;
              connectPending = true;
              session.connectIndefinite.add(device.value);
            } else {
              rethrow;
            }
          } on TimeoutException {
            // Ответ с тайм-аутом не отменяет Connect в BlueZ: ждём текущее
            // подключение, а не начинаем новое. Поздний ответ отменённого
            // поколения состояние сессии не меняет.
            if (!_attemptCurrent(session, attempt, device)) return;
            connectPending = true;
            session.connectIndefinite.add(device.value);
          }
          if (!_attemptCurrent(session, attempt, device)) return;
          _checkCurrent(session);
        }
      }
      // Ограниченное ожидание готового GATT: опрос 250 мс, срок 10 секунд.
      final deadline = _clock.now().add(gattWaitBudget);
      while (characteristic == null &&
          _attemptCurrent(session, attempt, device) &&
          _clock.now().isBefore(deadline)) {
        // Снимок ограничен оставшимся временем срока: его собственный ответ
        // не может продлить ожидание за дедлайн.
        final objects = await _boundedSnapshot(
          session,
          budget: deadline.difference(_clock.now()),
        );
        if (!_attemptCurrent(session, attempt, device)) return;
        _checkCurrent(session);
        // Ответ снимка не продлевает срок: после возврата дедлайн
        // перепроверяется, даже если в снимке нашлась характеристика.
        if (!_clock.now().isBefore(deadline)) break;
        characteristic = _ownedPeerCharacteristic(objects, device);
        if (characteristic != null) break;
        if (!connectPending) {
          // Explicit ServicesResolved observation: after the peer finished
          // resolving, longer polling cannot reveal the characteristic. The
          // bounded retry below re-checks the object tree instead.
          final resolved =
              objects[device]?[_deviceInterface]?['ServicesResolved']
                  ?.asBoolean() ??
              false;
          if (resolved) {
            peerResolved = true;
            _logStage(
              'central.services.resolved',
              link: device.value,
              error: 'mesh characteristic not found yet',
            );
            break;
          }
        }
        await _wait(session, const Duration(milliseconds: 250));
        if (!_attemptCurrent(session, attempt, device)) return;
        _checkCurrent(session);
      }
      if (!_attemptCurrent(session, attempt, device) ||
          characteristic == null) {
        // Bounded: an unresolved peer may still finish resolving, and a
        // pending BlueZ connect may still complete; the bounded retry
        // recovers through a fresh snapshot without new requests on top.
        throw _PeerServicesUnavailable(
          device,
          servicesResolved: peerResolved,
          connectPending: connectPending,
        );
      }
      _logStage('central.characteristic.found', link: characteristic.value);
      try {
        await session.client.callMethod(
          characteristic,
          _characteristicInterface,
          'StartNotify',
          [],
        );
        _logStage('central.startnotify.ok', link: characteristic.value);
      } on Object catch (error) {
        _logStage(
          'central.startnotify.fail',
          link: characteristic.value,
          error: error,
        );
        rethrow;
      }
      subscribed = true;
      if (!_attemptCurrent(session, attempt, device)) {
        // The peer vanished during the attempt: its late reply must not
        // publish a Connected for a connection that no longer exists.
        return;
      }
      _checkCurrent(session);
      // После успешного ответа сверяем актуальность GATT: дерево соседа могло
      // измениться, пока StartNotify был в полёте.
      final fresh = await _boundedSnapshot(session);
      if (!_attemptCurrent(session, attempt, device)) return;
      _checkCurrent(session);
      // Линк открывается только на ту характеристику, на которую эта попытка
      // сама подписалась: замена характеристики соседом без нашей подписки
      // не подтверждает линк, попытка повторяется заново.
      if (_ownedPeerCharacteristic(fresh, device) != characteristic) {
        throw _PeerServicesUnavailable(device, servicesResolved: true);
      }
      // An incoming write may already have opened this physical link while
      // StartNotify was pending. Keep its identity and partially read packet.
      final existing = _liveLinkByPath(session, device.value);
      if (existing != null) {
        session.centralRetries.remove(device.value);
        session.connectIndefinite.remove(device.value);
        _logStage('central.existing-link-retained', link: existing.id.value);
        return;
      }
      final link = _openLink(session, _LinkRole.central, device.value)
        ..peerCharacteristic = characteristic;
      session.centralRetries.remove(device.value);
      // Линк открыт: состояние неопределённого Connect подтверждено и снято.
      session.connectIndefinite.remove(device.value);
      _emit(
        session,
        link,
        TransportEvent(TransportEventType.connected, link.id),
      );
      _logStage('central.connected-published', link: link.id.value);
    } on _TransportAborted {
      return;
    } on _PeerServicesUnavailable catch (error) {
      _logStage(
        error.connectPending
            ? 'central.gatt.pending'
            : 'central.services-unresolved',
        link: device.value,
        error: error,
      );
      _scheduleCentralRetry(session, device, error);
      if (session.centralAttempt == attempt) session.centralAttempt = null;
    } catch (error) {
      // The cause stays observable for diagnostics without fabricating a
      // SendFailed for a link that was never opened.
      _logDiagnostics(
        'central connect failed',
        link: device.value,
        error: error,
      );
      // Возобновляется только временная неудача до собственной подписки:
      // отказ прав, чужой профиль или пропавший GATT повтором не лечится.
      final transient =
          error is TimeoutException ||
          (error is DBusMethodResponseException &&
              error.toString().contains('org.bluez.Error.InProgress'));
      if (!subscribed &&
          transient &&
          _attemptCurrent(session, attempt, device)) {
        _scheduleCentralRetry(session, device, error);
      }
      if (session.centralAttempt == attempt) session.centralAttempt = null;
    }
  }

  /// Проверка принадлежности GATT по снимку: устройство подключено, под его
  /// путём опубликован сервис Sentinel Mesh, а под сервисом — характеристика
  /// пакета с возможностями write и notify. Одного UUID под похожим путём
  /// недостаточно. Возвращает путь характеристики или null.
  DBusObjectPath? _ownedPeerCharacteristic(
    BluezObjects objects,
    DBusObjectPath device,
  ) {
    final deviceProperties = objects[device]?[_deviceInterface];
    if (deviceProperties == null) return null;
    if (deviceProperties['Connected']?.asBoolean() != true) return null;
    final devicePrefix = '${device.value}/';
    for (final entry in objects.entries) {
      final path = entry.key.value;
      if (!path.startsWith(devicePrefix)) continue;
      final relative = path.substring(devicePrefix.length);
      final serviceCut = relative.lastIndexOf('/');
      if (serviceCut <= 0) continue;
      final characteristic = entry.value[_characteristicInterface];
      if (characteristic == null) continue;
      if (characteristic['UUID']?.asString().toLowerCase() != meshPacketUuid) {
        continue;
      }
      final flags =
          characteristic['Flags']?.asStringArray() ?? const <String>[];
      if (!flags.contains('write') || !flags.contains('notify')) continue;
      final service =
          objects[DBusObjectPath(
            '${device.value}/${relative.substring(0, serviceCut)}',
          )]?[_gattServiceInterface];
      if (service == null) continue;
      if (service['UUID']?.asString().toLowerCase() != meshServiceUuid) {
        continue;
      }
      return entry.key;
    }
    return null;
  }

  /// Управляемое ожидание: FakeClock в тестах проходит его через elapse,
  /// системное время использует реальные таймеры. Разборка сессии завершает
  /// ожидание отменой — попытка не висит после STOP.
  Future<void> _wait(_Session session, Duration duration) {
    final completer = Completer<void>();
    final timer = _clock.timer(duration, () {
      if (!completer.isCompleted) completer.complete();
    });
    unawaited(
      session.aborted.then((_) {
        timer.cancel();
        if (!completer.isCompleted) {
          completer.completeError(const _TransportAborted());
        }
      }),
    );
    return completer.future;
  }

  /// Один ограниченный снимок ObjectManager: зависший запрос завершается по
  /// сроку [budget] (по умолчанию [snapshotBudget]), а разборка сессии
  /// завершает ожидание отменой вместе с отменой таймера срока. Поздний
  /// результат снимка, оставшегося за сроком, на попытку не влияет.
  Future<BluezObjects> _boundedSnapshot(_Session session, {Duration? budget}) {
    final allowance = budget ?? snapshotBudget;
    final work = session.client.getManagedObjects();
    final expiry = Completer<void>();
    final timer = _clock.timer(allowance, () {
      if (!expiry.isCompleted) expiry.complete();
    });
    // Поздний результат зависшего снимка не влияет на завершённую попытку.
    unawaited(
      work
          .then<void>((_) {}, onError: (Object _) {})
          .whenComplete(timer.cancel),
    );
    unawaited(expiry.future.whenComplete(timer.cancel));
    return Future.any<BluezObjects>([
      work,
      expiry.future.then<BluezObjects>((_) {
        throw TimeoutException('Снимок BlueZ не завершился за срок', allowance);
      }),
      session.aborted.then<BluezObjects>((_) {
        // STOP завершает ожидание вместе с его таймером: зависший ответ не
        // оставляет активных таймеров после разборки.
        timer.cancel();
        throw const _TransportAborted();
      }),
    ]);
  }

  /// Opens a fresh physical link for [path], retiring any earlier link that
  /// used the same path so late bytes cannot cross links.
  _Link _openLink(_Session session, _LinkRole role, String path) {
    for (final link in session.links.toList()) {
      if (link.alive && link.path == path) _retireLink(session, link);
    }
    final link = _Link(role, ++_linkSeq, path);
    session.links.add(link);
    return link;
  }

  Future<void> _receivePeripheral(
    _Session session,
    String device,
    Uint8List frame,
    int mtu,
  ) async {
    if (!_isCurrent(session)) return;
    // A peer can initiate GATT at the same time as us. Its writes belong
    // to the existing physical connection, regardless of our send direction.
    var link = _liveLinkByPath(session, device);
    if (link == null) {
      // One Peripheral link limit: a second peer is rejected without a link
      // or an assembler buffer.
      if (_livePeripheralCount(session) >= 1) {
        throw StateError('Peripheral link limit reached: $device rejected');
      }
      link = _openLink(session, _LinkRole.peripheral, device);
      _emit(
        session,
        link,
        TransportEvent(TransportEventType.connected, link.id),
      );
    }
    link.mtu = math.max(
      BleFrames.minAttMtu,
      math.min(mtu, BleFrames.maxAttMtu),
    );
    final packet = link.assembler.accept(frame);
    if (packet != null) {
      _emit(
        session,
        link,
        TransportEvent(TransportEventType.received, link.id, data: packet),
      );
    }
  }

  int _livePeripheralCount(_Session session) {
    var count = 0;
    for (final link in session.links) {
      if (link.alive && link.role == _LinkRole.peripheral) count++;
    }
    return count;
  }

  void _peripheralNotifyGone(_Session session) {
    if (!_isCurrent(session)) return;
    for (final link in session.links.toList()) {
      if (link.alive && link.role == _LinkRole.peripheral) {
        _retireLink(session, link);
      }
    }
  }

  void _deviceGone(_Session session, DBusObjectPath device) {
    if (!_isCurrent(session)) return;
    _cancelCentralRetry(session, device);
    // Устройство исчезло: неопределённый Connect больше не действует, новая
    // попытка не будет запросом поверх него.
    session.connectIndefinite.remove(device.value);
    session.lastDeviceProperties.remove(device.value);
    for (final link in session.links.toList()) {
      if (link.alive && link.path == device.value) {
        _retireLink(session, link);
      }
    }
  }

  @override
  Future<void> send(
    ConnectionId connection,
    Uint8List packet, {
    Duration? budget,
  }) async {
    final session = _session;
    if (session == null || session.tornDown) {
      throw StateError('BLE transport stopped');
    }
    _Link? link;
    for (final candidate in session.links) {
      // The FFI boundary rebuilds ConnectionId from the string, so the link
      // is addressed by its textual value, not by object identity.
      if (candidate.alive && candidate.id.value == connection.value) {
        link = candidate;
        break;
      }
    }
    if (link == null) throw StateError('BLE link closed');
    // The repository passes the remaining share of its absolute 8-second
    // send deadline; without it the full budget applies.
    final allowance = budget ?? sendBudget;
    final expiry = Completer<void>();
    final timer = _clock.timer(allowance, () {
      if (!expiry.isCompleted) expiry.complete();
    });
    try {
      final mtu = link.role == _LinkRole.peripheral
          ? link.mtu
          : BleFrames.minAttMtu;
      final target = link;
      for (final frame in BleFrames.split(packet, mtu: mtu)) {
        if (expiry.isCompleted) {
          throw TimeoutException(
            'Отправка BLE пакета превысила срок',
            allowance,
          );
        }
        if (!target.alive || session != _session || session.tornDown) {
          throw StateError('BLE link closed during send');
        }
        await _boundedSend(() => _sendFrame(session, target, frame), expiry);
        if (!target.alive || session != _session || session.tornDown) {
          throw StateError('BLE link closed during send');
        }
        if (expiry.isCompleted) {
          throw TimeoutException(
            'Отправка BLE пакета превысила срок',
            allowance,
          );
        }
      }
      _logStage('packet.sent', link: target.id.value);
    } finally {
      timer.cancel();
    }
  }

  /// Races the fragment against the packet deadline: the operation finishes
  /// at the deadline even if the D-Bus reply is still hanging in a test gate.
  /// A late failure of the abandoned reply is swallowed, it can no longer
  /// influence the finished operation.
  Future<void> _boundedSend(
    Future<void> Function() work,
    Completer<void> expiry,
  ) {
    final pending = work();
    unawaited(pending.then<void>((_) {}, onError: (Object _) {}));
    return Future.any<void>([
      pending,
      expiry.future.then<void>((_) {
        throw TimeoutException(
          'Отправка BLE пакета превысила 8 секунд',
          sendBudget,
        );
      }),
    ]);
  }

  Future<void> _sendFrame(_Session session, _Link link, Uint8List frame) {
    final client = session.client;
    if (link.role == _LinkRole.central) {
      final path = link.peerCharacteristic;
      if (path == null) throw StateError('BLE link has no peer characteristic');
      return client.callMethod(path, _characteristicInterface, 'WriteValue', [
        DBusArray.byte(frame),
        DBusDict.stringVariant({'type': DBusString('request')}),
      ]);
    }
    final characteristic = session.characteristic;
    if (characteristic == null) {
      throw StateError('BLE link has no local characteristic');
    }
    return characteristic.notify(frame);
  }
}
