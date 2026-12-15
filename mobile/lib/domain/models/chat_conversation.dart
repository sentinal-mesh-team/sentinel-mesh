import 'chat_message.dart';

/// One saved dialogue with a peer, newest message included.
final class ChatConversation {
  ChatConversation({
    required this.peerNodeId,
    required this.lastSeq,
    required this.lastMessage,
  });

  final String peerNodeId;
  final int lastSeq;
  final ChatMessage lastMessage;
}
