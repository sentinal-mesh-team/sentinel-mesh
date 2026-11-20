import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';
import '../../../presentation/formatters.dart';
import '../../../application/chats_controller.dart';
import '../../../app/app_dependencies.dart';
import '../../../app/app_routes.dart';
import '../../preferences/presentation/preferences_sheet.dart';
import 'new_chat_dialog.dart';

class ChatsScreen extends StatelessWidget {
  const ChatsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Чаты',
                    style: Theme.of(context).textTheme.headlineLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Оформление и состояния',
                  onPressed: () => showPreferences(context),
                  icon: const Icon(Icons.tune_rounded, size: 22),
                ),
                IconButton.filledTonal(
                  tooltip: 'Новый чат',
                  onPressed: () => showNewChat(context),
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: ListenableBuilder(
              listenable: app.mesh,
              builder: (_, _) => StatusBanner(
                text: app.mesh.state.running
                    ? 'Mesh работает в фоне · учебная сеть'
                    : 'Сеть недоступна · история сохранена',
                icon: app.mesh.state.running
                    ? Icons.hub_outlined
                    : Icons.cloud_off_outlined,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListenableBuilder(
              listenable: app.chats,
              builder: (context, _) {
                final model = app.chats;
                if (model.loading || model.preview == ChatsPreview.loading) {
                  return const Center(
                    child: CircularProgressIndicator(
                      semanticsLabel: 'Загрузка чатов',
                    ),
                  );
                }
                if (model.error != null ||
                    model.preview == ChatsPreview.error) {
                  return EmptyState(
                    icon: Icons.wifi_off_rounded,
                    title: 'Не удалось загрузить чаты',
                    description:
                        'Проверьте состояние приложения и повторите попытку.',
                    action: FilledButton(
                      onPressed: model.reload,
                      child: const Text('Повторить'),
                    ),
                  );
                }
                if (model.threads.isEmpty) {
                  return EmptyState(
                    icon: Icons.chat_bubble_outline_rounded,
                    title: 'Начните общение',
                    description:
                        'Выберите участника рядом или введите его NodeID.',
                    action: FilledButton.icon(
                      onPressed: () => showNewChat(context),
                      icon: const Icon(Icons.add),
                      label: const Text('Новый чат'),
                    ),
                  );
                }
                return RefreshIndicator(
                  onRefresh: () async => model.reload(),
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: model.threads.length,
                    separatorBuilder: (_, _) => const Padding(
                      padding: EdgeInsets.only(left: 68, right: 8),
                      child: Divider(),
                    ),
                    itemBuilder: (context, index) {
                      final thread = model.threads[index];
                      final last = thread.lastMessage;
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 10,
                        ),
                        leading: PeerAvatar(peer: thread.participant),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                thread.participant.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (last != null)
                              Text(
                                threadTime(last.createdAt, model.now()),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                          ],
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  last?.preview ?? 'Пока нет сообщений',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                              if (thread.unread > 0) ...[
                                const SizedBox(width: 8),
                                Badge(
                                  label: Text('${thread.unread}'),
                                  backgroundColor: Theme.of(
                                    context,
                                  ).colorScheme.primary,
                                ),
                              ],
                            ],
                          ),
                        ),
                        onTap: () => openChat(context, thread.participant),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
