import '../models/chat_conversation.dart';
import '../models/chat_message.dart';

/// One ascending page of the local↔peer dialogue.
final class ChatHistoryPage {
  ChatHistoryPage({required this.messages, this.nextBeforeSeq});

  final List<ChatMessage> messages;

  /// Cursor of the older page; null when the history is exhausted.
  final int? nextBeforeSeq;
}

final class ChatConversationPage {
  ChatConversationPage({required this.conversations, this.nextBeforeSeq});

  final List<ChatConversation> conversations;
  final int? nextBeforeSeq;
}

/// User operations and reads of the chat history. Implementations never
/// expose SQLite or launch the radio; a stored local result is not a
/// delivery receipt.
abstract interface class ChatRepository {
  /// Stores and attempts to deliver one message. The result reflects the
  /// stored state (pending or unconfirmed), never a delivery guarantee.
  Future<ChatMessage> send(String peerNodeId, String text);

  /// Manual repeat of one unconfirmed outgoing message with the same
  /// identity; delivered messages are returned unchanged.
  Future<ChatMessage> retry(String peerNodeId, String messageId);

  /// Newest-first paging history of the dialogue; works while the database
  /// is open even when the network engine is stopped.
  Future<ChatHistoryPage> history(
    String peerNodeId, {
    int beforeSeq = 0,
    int limit = 50,
  });

  Future<ChatConversationPage> conversations({
    int beforeSeq = 0,
    int limit = 50,
  });
}
