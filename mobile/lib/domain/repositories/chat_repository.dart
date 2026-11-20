import '../models/chat.dart';
import '../models/identity.dart';

abstract interface class ChatRepository {
  Stream<List<ChatThread>> watchThreads();
  Stream<List<ChatMessage>> watchMessages(NodeId peer);
  Future<void> openThread(Participant peer);
  Future<void> markRead(NodeId peer);

  /// Persist to an outbox before resolving. Repeating an id must be idempotent.
  /// Delivery only changes after a matching ACK, never on a UI timeout.
  Future<void> enqueue(ChatMessage message);
}
