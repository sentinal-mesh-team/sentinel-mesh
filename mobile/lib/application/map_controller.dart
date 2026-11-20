import 'dart:async';
import '../domain/models/chat.dart';
import '../domain/models/identity.dart';
import '../domain/models/location.dart';
import '../domain/repositories/chat_repository.dart';
import '../domain/repositories/location_repository.dart';
import '../domain/repositories/map_repository.dart';
import '../domain/repositories/mesh_repository.dart';
import 'support.dart';

final class MapController extends ViewModel {
  MapController(
    this.locationRepository,
    this.mapRepository,
    this.chats,
    this.mesh,
    this.now,
  ) : location = locationRepository.current,
      source = mapRepository.current {
    _locationSub = locationRepository.watch().listen(
      (value) {
        location = value;
        changed();
      },
      onError: (Object _) {
        error = 'Геоданные недоступны';
        changed();
      },
    );
    _mapSub = mapRepository.watch().listen(
      (value) {
        source = value;
        changed();
      },
      onError: (Object _) {
        error = 'Карта недоступна';
        changed();
      },
    );
    // Refresh age/countdown using wall-clock time, including after resume.
    _clock = Timer.periodic(const Duration(seconds: 15), (_) => changed());
  }
  final LocationRepository locationRepository;
  final MapRepository mapRepository;
  final ChatRepository chats;
  final MeshRepository mesh;
  final DateTime Function() now;
  late final StreamSubscription<LocationState> _locationSub;
  late final StreamSubscription<MapSource> _mapSub;
  late final Timer _clock;
  LocationState location;
  MapSource source;
  String? error;
  final Map<String, String> _shareIds = {};
  final Map<String, GeoPoint> _shareFixes = {};
  GeoSession? get activeSession {
    final session = location.session;
    return session != null && session.remaining(now()) > Duration.zero
        ? session
        : null;
  }

  List<GeoPoint> get visiblePoints => location.points
      .where((p) => !location.hiddenPointIds.contains(p.id))
      .toList();

  Future<void> share(
    Set<NodeId> recipients,
    ShareMode mode,
    String operationId,
  ) async {
    if (recipients.isEmpty) {
      throw ArgumentError('Выберите хотя бы одного участника');
    }
    if (recipients.contains(mesh.ownId)) {
      throw ArgumentError('Нельзя отправить себе');
    }
    if (!location.canShare) {
      throw StateError('Нет доступа к геолокации');
    }
    if (!mesh.current.running && mode == ShareMode.fifteenMinutes) {
      throw StateError('Включите сеть для передачи в течение 15 минут');
    }
    final fix =
        _shareFixes[operationId] ?? await locationRepository.currentFix();
    _shareFixes[operationId] = fix;
    if (mode == ShareMode.once) {
      for (final recipient in recipients) {
        final peer = mesh.current.participants.firstWhere(
          (p) => p.id == recipient,
          orElse: () =>
              Participant(id: recipient, reachability: Reachability.unknown),
        );
        await chats.openThread(peer);
        final key = '$operationId:${recipient.value}';
        final id = _shareIds.putIfAbsent(key, newMessageId);
        await chats.enqueue(
          ChatMessage(
            id: id,
            peerId: recipient,
            outgoing: true,
            createdAt: now(),
            status: DeliveryStatus.queued,
            point: fix,
          ),
        );
      }
    } else {
      await locationRepository.startSession(recipients, fix);
    }
    _shareFixes.remove(operationId);
    _shareIds.removeWhere((key, _) => key.startsWith('$operationId:'));
  }

  Future<void> stopSharing() => locationRepository.stopSession();
  Future<void> hide(GeoPoint point) => locationRepository.hidePoint(point.id);
  @override
  void dispose() {
    _clock.cancel();
    unawaited(_locationSub.cancel());
    unawaited(_mapSub.cancel());
    super.dispose();
  }
}
