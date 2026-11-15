class ChatModel {
  final String title;
  final bool isGroup;
  final String lastMessage;
  final DateTime lastMessageTime;
  final int unreadCount;

  const ChatModel({
    required this.title,
    required this.isGroup,
    required this.lastMessage,
    required this.lastMessageTime,
    required this.unreadCount,
  });
}
