import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/features/chats/data/ichat_repository.dart';
import 'package:mobile/features/chats/data/mock_chats_repository.dart';
import 'package:mobile/features/chats/models/chat_model.dart';

final chatRepositoryProvider = Provider<IchatRepository>((ref) {
  return MockChatsRepository();
});

final chatsProvider = FutureProvider<List<ChatModel>>((ref) {
  final repository = ref.watch(chatRepositoryProvider);

  return repository.getChats();
});
