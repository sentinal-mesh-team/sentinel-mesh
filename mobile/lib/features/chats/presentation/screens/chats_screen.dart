import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile/app/theme/app_typography.dart';
import 'package:mobile/features/chats/presentation/widgets/chats_list.dart';
import 'package:mobile/features/chats/providers/chats_provider.dart';

class ChatsScreen extends ConsumerWidget {
  const ChatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chats = ref.watch(chatsProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          "Чаты",
          selectionColor: Colors.transparent,
          style: AppTypography.textTheme.displayLarge,
        ),
      ),
      body: chats.when(
        data: (data) => ChatsList(chats: data),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: ((error, stackTrace) => Center(child: Text('Ошибка: $error'))),
      ),
    );
  }
}
