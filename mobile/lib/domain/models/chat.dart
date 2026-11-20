import 'identity.dart';
import 'location.dart';

enum DeliveryStatus { queued, delivered, received }

final class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.peerId,
    required this.outgoing,
    required this.createdAt,
    required this.status,
    this.text,
    this.point,
  }) : assert((text == null) != (point == null));

  final String id;
  final NodeId peerId;
  final bool outgoing;
  final DateTime createdAt;
  final DeliveryStatus status;
  final String? text;

  /// Immutable historical fix, never resolved via the participant's latest fix.
  final GeoPoint? point;
  String get preview => text ?? 'Местоположение';

  ChatMessage withStatus(DeliveryStatus value) => ChatMessage(
    id: id,
    peerId: peerId,
    outgoing: outgoing,
    createdAt: createdAt,
    status: value,
    text: text,
    point: point,
  );
}

final class ChatThread {
  const ChatThread({
    required this.participant,
    this.lastMessage,
    this.unread = 0,
  });
  final Participant participant;
  final ChatMessage? lastMessage;
  final int unread;
}
