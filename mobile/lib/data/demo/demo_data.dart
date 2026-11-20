import '../../domain/models/chat.dart';
import '../../domain/models/identity.dart';
import '../../domain/models/location.dart';

abstract final class DemoData {
  static final ownId = NodeId(
    '91ab4e0d902e4aab1e9238b6f2f7a51dc159eb33a0dcd9860d5fe518e481702e',
  );
  static final artem = Participant(
    id: NodeId('b4e9${'0' * 56}a12f'),
    name: 'Артём',
    reachability: Reachability.direct,
  );
  static final maria = Participant(
    id: NodeId('c04f${'0' * 56}be91'),
    name: 'Мария',
    reachability: Reachability.stale,
  );
  static final remote = Participant(
    id: NodeId('7c31${'0' * 56}84af'),
    reachability: Reachability.mesh,
  );
  static final neighbor = Participant(
    id: NodeId('81ab${'0' * 56}904d'),
    reachability: Reachability.direct,
  );
  static List<Participant> get participants => [artem, neighbor, remote, maria];

  static List<GeoPoint> points(DateTime now) => [
    GeoPoint(
      id: 'point-artem',
      owner: artem.id,
      latitude: 61.79032,
      longitude: 34.36080,
      accuracyMeters: 18,
      measuredAt: now.subtract(const Duration(minutes: 1)),
      receivedAt: now.subtract(const Duration(seconds: 20)),
    ),
    GeoPoint(
      id: 'point-maria',
      owner: maria.id,
      latitude: 61.78762,
      longitude: 34.36050,
      accuracyMeters: 45,
      measuredAt: now.subtract(const Duration(minutes: 8)),
      receivedAt: now.subtract(const Duration(minutes: 7)),
    ),
  ];

  static GeoPoint ownPoint(DateTime now) => GeoPoint(
    id: 'point-own',
    owner: ownId,
    latitude: 61.78932,
    longitude: 34.35780,
    accuracyMeters: 18,
    measuredAt: now,
    receivedAt: now,
  );

  static Map<NodeId, List<ChatMessage>> messages(DateTime now) => {
    artem.id: [
      ChatMessage(
        id: 'seed-1',
        peerId: artem.id,
        outgoing: false,
        createdAt: now.subtract(const Duration(minutes: 7)),
        status: DeliveryStatus.received,
        text: 'Ты уже у моста?',
      ),
      ChatMessage(
        id: 'seed-2',
        peerId: artem.id,
        outgoing: true,
        createdAt: now.subtract(const Duration(minutes: 6)),
        status: DeliveryStatus.delivered,
        text: 'Да, жду у северного входа.',
      ),
      ChatMessage(
        id: 'seed-3',
        peerId: artem.id,
        outgoing: false,
        createdAt: now.subtract(const Duration(minutes: 4)),
        status: DeliveryStatus.received,
        text: 'Хорошо, буду у моста',
      ),
      ChatMessage(
        id: 'seed-4',
        peerId: artem.id,
        outgoing: true,
        createdAt: now,
        status: DeliveryStatus.queued,
        text: 'Подойду через 10 минут',
      ),
    ],
    maria.id: [
      ChatMessage(
        id: 'seed-maria',
        peerId: maria.id,
        outgoing: false,
        createdAt: now.subtract(const Duration(hours: 1)),
        status: DeliveryStatus.received,
        text: 'Жду у северного входа',
      ),
    ],
    remote.id: [
      ChatMessage(
        id: 'seed-remote',
        peerId: remote.id,
        outgoing: false,
        createdAt: now.subtract(const Duration(days: 1)),
        status: DeliveryStatus.received,
        text: 'Подойду через 10 минут',
      ),
    ],
  };
}
