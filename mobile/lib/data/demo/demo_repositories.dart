import 'dart:async';

import '../../domain/models/chat.dart';
import '../../domain/models/identity.dart';
import '../../domain/models/location.dart';
import '../../domain/models/network.dart';
import '../../domain/repositories/chat_repository.dart';
import '../../domain/repositories/location_repository.dart';
import '../../domain/repositories/map_repository.dart';
import '../../domain/repositories/mesh_repository.dart';
import '../../domain/repositories/notification_gateway.dart';
import 'demo_data.dart';

// Subscribe before publishing the initial snapshot: async* { yield current;
// yield* changes; } can lose an update between those two subscriptions.
Stream<T> _snapshots<T, E>(T Function() read, Stream<E> changes) =>
    Stream<T>.multi((sink) {
      final subscription = changes.listen(
        (_) => sink.add(read()),
        onError: sink.addError,
        onDone: sink.close,
      );
      sink.add(read());
      sink.onCancel = subscription.cancel;
    });

/// All demo state is in memory. No radio, GPS, file picker or system alert is
/// implied by these implementations. Replace at the composition root.
final class DemoChatRepository implements ChatRepository {
  DemoChatRepository(DateTime now) : _messages = DemoData.messages(now) {
    for (final participant in [
      DemoData.artem,
      DemoData.maria,
      DemoData.remote,
    ]) {
      _peers[participant.id] = participant;
    }
    _unread[DemoData.artem.id] = 1;
  }
  final Map<NodeId, List<ChatMessage>> _messages;
  final Map<NodeId, Participant> _peers = {};
  final Map<NodeId, int> _unread = {};
  final _changes = StreamController<void>.broadcast();
  bool failNextWrite = false;

  List<ChatThread> get _threads {
    final result = _peers.values.map((peer) {
      final messages = _messages[peer.id] ?? [];
      return ChatThread(
        participant: peer,
        lastMessage: messages.isEmpty ? null : messages.last,
        unread: _unread[peer.id] ?? 0,
      );
    }).toList();
    result.sort(
      (a, b) => (b.lastMessage?.createdAt ?? DateTime(2000)).compareTo(
        a.lastMessage?.createdAt ?? DateTime(2000),
      ),
    );
    return List.unmodifiable(result);
  }

  @override
  Stream<List<ChatThread>> watchThreads() =>
      _snapshots(() => _threads, _changes.stream);

  @override
  Stream<List<ChatMessage>> watchMessages(NodeId peer) => _snapshots(
    () => List<ChatMessage>.unmodifiable(_messages[peer] ?? []),
    _changes.stream,
  );

  @override
  Future<void> openThread(Participant peer) async {
    _peers.putIfAbsent(peer.id, () => peer);
    _messages.putIfAbsent(peer.id, () => []);
    _changes.add(null);
  }

  @override
  Future<void> markRead(NodeId peer) async {
    _unread[peer] = 0;
    _changes.add(null);
  }

  @override
  Future<void> enqueue(ChatMessage message) async {
    if (failNextWrite) {
      failNextWrite = false;
      throw StateError('Не удалось сохранить сообщение. Черновик сохранён.');
    }
    final messages = _messages.putIfAbsent(message.peerId, () => []);
    if (messages.any((m) => m.id == message.id)) {
      return;
    }
    messages.add(message);
    _changes.add(null);
  }

  void acknowledgePending() {
    for (final entry in _messages.entries) {
      _messages[entry.key] = entry.value
          .map((m) => m.outgoing ? m.withStatus(DeliveryStatus.delivered) : m)
          .toList();
    }
    _changes.add(null);
  }

  Future<void> dispose() => _changes.close();
}

final class DemoMeshRepository implements MeshRepository {
  final _changes = StreamController<MeshState>.broadcast();
  bool _enabled = true;
  RadioStatus _radio = RadioStatus.ready;
  bool _notifications = true;
  @override
  NodeId get ownId => DemoData.ownId;
  @override
  MeshState get current => MeshState(
    enabled: _enabled,
    radio: _radio,
    notificationsAllowed: _notifications,
    participants: DemoData.participants,
  );
  @override
  Stream<MeshState> watch() => _snapshots(() => current, _changes.stream);

  @override
  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
    _changes.add(current);
  }

  @override
  Future<void> requestRadioAccess() async {
    if (_radio == RadioStatus.unsupported) {
      return;
    }
    setRadio(RadioStatus.ready);
  }

  void setRadio(RadioStatus radio) {
    _radio = radio;
    _changes.add(current);
  }

  void setNotifications(bool value) {
    _notifications = value;
    _changes.add(current);
  }

  Future<void> dispose() => _changes.close();
}

final class DemoLocationRepository implements LocationRepository {
  DemoLocationRepository(this.now) : _points = DemoData.points(now()) {
    _ownPoint = DemoData.ownPoint(now());
  }
  final DateTime Function() now;
  final List<GeoPoint> _points;
  final Set<String> _hidden = {};
  final _changes = StreamController<LocationState>.broadcast();
  LocationAccess _access = LocationAccess.allowed;
  GeoPoint? _ownPoint;
  GeoSession? _session;
  Timer? _expiry;
  @override
  LocationState get current => LocationState(
    access: _access,
    ownPoint: _ownPoint,
    points: _points,
    hiddenPointIds: _hidden,
    session: _session != null && _session!.expiresAt.isAfter(now())
        ? _session
        : null,
  );
  @override
  Stream<LocationState> watch() => _snapshots(() => current, _changes.stream);

  @override
  Future<void> requestAccess() async => setAccess(LocationAccess.allowed);
  void setAccess(LocationAccess value) {
    _access = value;
    if (value == LocationAccess.denied || value == LocationAccess.disabled) {
      _expiry?.cancel();
      _session = null;
    }
    _changes.add(current);
  }

  @override
  Future<GeoPoint> currentFix() async {
    if (!current.canShare) {
      throw StateError('Нет доступа к геолокации');
    }
    // Return the existing fix with its ORIGINAL measurement time.
    return _ownPoint!;
  }

  @override
  Future<void> startSession(Set<NodeId> recipients, GeoPoint fix) async {
    if (recipients.isEmpty) {
      throw ArgumentError('Выберите участников');
    }
    _expiry?.cancel();
    final started = now();
    _session = GeoSession(
      recipients: recipients,
      startedAt: started,
      expiresAt: started.add(const Duration(minutes: 15)),
      lastPointAt: fix.measuredAt,
    );
    _expiry = Timer(const Duration(minutes: 15), () {
      _session = null;
      _changes.add(current);
    });
    _changes.add(current);
  }

  @override
  Future<void> stopSession() async {
    _expiry?.cancel();
    _session = null;
    _changes.add(current);
  }

  @override
  Future<void> hidePoint(String pointId) async {
    _hidden.add(pointId);
    _changes.add(current);
  }

  Future<void> dispose() async {
    _expiry?.cancel();
    await _changes.close();
  }
}

final class DemoMapRepository implements MapRepository {
  final _changes = StreamController<MapSource>.broadcast();
  MapSource _source = const MapSource(
    kind: MapSourceKind.demo,
    label: 'Учебный район',
  );
  @override
  MapSource get current => _source;
  @override
  Stream<MapSource> watch() => _snapshots(() => current, _changes.stream);

  @override
  Future<MapSource?> importPackage() async => throw UnsupportedError(
    'Импорт настоящих карт будет подключён через платформенный адаптер.',
  );
  void setDemoAvailable(bool available) {
    _source = MapSource(
      kind: available ? MapSourceKind.demo : MapSourceKind.none,
      label: available ? 'Учебный район' : 'Нет offline-карты',
    );
    _changes.add(_source);
  }

  Future<void> dispose() => _changes.close();
}

final class DemoNotificationGateway implements NotificationGateway {
  final _actions = StreamController<NotificationIntent>.broadcast();
  final DemoMeshRepository mesh;
  DemoNotificationGateway(this.mesh);
  @override
  Stream<NotificationIntent> get actions => _actions.stream;
  void dispatch(NotificationIntent intent) => _actions.add(intent);
  @override
  Future<void> requestPermission() async => mesh.setNotifications(true);
  @override
  Future<void> dispose() => _actions.close();
}
