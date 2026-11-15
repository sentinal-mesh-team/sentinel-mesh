import 'package:material_ui/material_ui.dart';
import 'package:mobile/features/chats/models/chat_model.dart';
import 'package:mobile/features/chats/presentation/widgets/chat_card.dart';

class ChatsList extends StatelessWidget {
  final List<ChatModel> chats;
  const ChatsList({super.key, required this.chats});

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: chats.length,
      itemBuilder: (context, index) {
        final chat = chats[index];
        return ChatCard(chat: chat);
      },
    );
  }
}
