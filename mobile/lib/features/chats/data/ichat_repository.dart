import 'package:mobile/features/chats/models/chat_model.dart';

abstract interface class IchatRepository {
  Future<List<ChatModel>> getChats();
}
