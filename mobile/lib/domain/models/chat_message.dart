/// Status of one chat message as stored by Go; the 20-second ACK window is
/// resolved by Go at read time, so `unconfirmed` here is already honest.
enum ChatMessageStatus {
  pending('Ожидает подтверждения'),
  unconfirmed('Доставка не подтверждена'),
  delivered('Доставлено'),
  received('');

  const ChatMessageStatus(this.label);
  final String label;

  static ChatMessageStatus fromName(String value) => values.firstWhere(
    (status) => status.name == value,
    orElse: () => ChatMessageStatus.unconfirmed,
  );
}

enum ChatDirection { outgoing, incoming }

final class ChatMessage {
  ChatMessage({
    required this.seq,
    required this.messageId,
    required this.originNodeId,
    required this.destinationNodeId,
    required this.text,
    required this.createdAt,
    required this.storedAt,
    this.lastAttemptAt,
    required this.direction,
    required this.status,
    this.lastError,
  });

  final int seq;

  /// 32 hex characters of the random 16-byte message identity.
  final String messageId;
  final String originNodeId;
  final String destinationNodeId;
  final String text;
  final DateTime createdAt;
  final DateTime storedAt;
  final DateTime? lastAttemptAt;
  final ChatDirection direction;
  final ChatMessageStatus status;
  final String? lastError;

  bool get isIncoming => direction == ChatDirection.incoming;

  /// UI honestly reports only the known local attempt failure; a missing
  /// ACK is not a delivery verdict.
  String? get attemptError => isIncoming ? null : lastError;
}
