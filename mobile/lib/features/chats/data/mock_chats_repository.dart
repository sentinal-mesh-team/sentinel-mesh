import 'package:mobile/features/chats/data/ichat_repository.dart';
import 'package:mobile/features/chats/models/chat_model.dart';

class MockChatsRepository implements IchatRepository {
  @override
  Future<List<ChatModel>> getChats() async {
    await Future.delayed(const Duration(seconds: 1));

    return [
      ChatModel(
        title: 'Чат 1',
        isGroup: true,
        lastMessage: "Сообщение 1",
        lastMessageTime: DateTime.now(),
        unreadCount: 1,
      ),
      ChatModel(
        title: 'Чат 2',
        isGroup: true,
        lastMessage: "Сообщение 2",
        lastMessageTime: DateTime.now(),
        unreadCount: 2,
      ),
      ChatModel(
        title: 'Чат 3',
        isGroup: true,
        lastMessage: "Сообщение 3",
        lastMessageTime: DateTime.now(),
        unreadCount: 3,
      ),
      ChatModel(
        title: 'Чат 4',
        isGroup: true,
        lastMessage: "Сообщение 4",
        lastMessageTime: DateTime.now(),
        unreadCount: 4,
      ),
    ];
  }
}
