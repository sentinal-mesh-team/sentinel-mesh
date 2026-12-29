import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../domain/models/chat_conversation.dart';
import '../../../domain/models/identity.dart';
import '../../../domain/models/network_snapshot.dart';
import '../../../presentation/adaptive_layout.dart';
import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';

class NetworkScreen extends ConsumerWidget {
  const NetworkScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(networkProvider).asData?.value;
    if (state == null) return const Center(child: CircularProgressIndicator());
    final repository = ref.read(networkRepositoryProvider);
    final profile = ref.watch(localProfileProvider);
    final discovered = state.discovered;
    return AdaptiveDetailsPage(
      title: 'Сеть',
      subtitle: 'Состояние локального узла и сетевого транспорта',
      primary: [
        const SectionTitle('Этот узел'),
        profile.when(
          loading: () => const SurfaceCard(
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Не удалось загрузить локальный профиль'),
                TextButton(
                  onPressed: () => ref.invalidate(localProfileProvider),
                  child: const Text('Повторить'),
                ),
              ],
            ),
          ),
          data: (value) => SurfaceCard(
            child: value == null
                ? const Text(
                    'Локальный профиль недоступен: Go Core не подключён.',
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        value.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      const Text('NodeID'),
                      SelectableText(value.id.value),
                    ],
                  ),
          ),
        ),
        SurfaceCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.hub_rounded),
                title: Text(
                  state.enabled
                      ? 'Mesh включён'
                      : state.available
                      ? 'Mesh выключен'
                      : 'Mesh недоступен',
                ),
                subtitle: Text(
                  state.available
                      ? 'Управление сетевым транспортом'
                      : 'Сетевой транспорт пока не подключён',
                ),
                value: state.enabled,
                onChanged: state.available
                    ? (value) => runUiAction(
                        context,
                        () => repository.setEnabled(value),
                      )
                    : null,
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.bluetooth_rounded),
                title: Text(
                  state.bluetoothEnabled
                      ? 'Bluetooth: включён'
                      : state.available
                      ? 'Bluetooth: выключен'
                      : 'Bluetooth: недоступен',
                ),
                subtitle: Text(
                  state.available
                      ? 'Управление Bluetooth'
                      : 'Управление радио пока не подключено',
                ),
                value: state.bluetoothEnabled,
                onChanged: state.available
                    ? (value) => runUiAction(
                        context,
                        () => repository.setBluetoothEnabled(value),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ],
      secondary: [
        const SectionTitle('Состояние Mesh'),
        StatusBanner(
          icon: switch (state.lifecycle) {
            MeshLifecycle.running => Icons.check_circle_outline,
            MeshLifecycle.failed => Icons.error_outline,
            MeshLifecycle.starting ||
            MeshLifecycle.stopping => Icons.hourglass_top_rounded,
            _ => Icons.portable_wifi_off_rounded,
          },
          text: switch (state.lifecycle) {
            MeshLifecycle.unavailable =>
              'Сеть недоступна: транспорт не подключён',
            MeshLifecycle.idle => 'Mesh выключен',
            MeshLifecycle.starting => 'Mesh запускается…',
            MeshLifecycle.running => 'Mesh работает: локальный транспорт готов',
            MeshLifecycle.stopping => 'Mesh останавливается…',
            MeshLifecycle.failed => 'Последний переход Mesh завершился ошибкой',
          },
        ),
        if (state.lastError != null)
          SurfaceCard(child: Text('Причина: ${state.lastError}')),
        if (state.lifecycle == MeshLifecycle.running)
          const SurfaceCard(
            child: Text(
              'Транспорт готов: это не означает наличие обнаруженных участников.',
            ),
          ),
        SectionTitle('Обнаруженные участники · ${discovered.length}'),
        if (discovered.isEmpty)
          const SurfaceCard(child: Text('Обнаруженных участников нет.'))
        else
          for (final peer in discovered)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SurfaceCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: PeerAvatar(peer: peer),
                  title: Text(peer.title),
                  subtitle: Text(peer.id.short),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.go('/network/chat/${peer.id.value}'),
                ),
              ),
            ),
        _SavedConversations(
          neighborIds: {for (final peer in discovered) peer.id.value},
        ),
        const SectionTitle('Диалог по NodeID'),
        const SurfaceCard(child: _NodeDialogOpener()),
      ],
    );
  }
}

/// Ручная адресация известного участника, который ещё не является прямым
/// соседом: ввод нормализуется через NodeId и открывает существующий маршрут
/// чата. Список реальных соседей это действие не меняет.
final class _NodeDialogOpener extends ConsumerStatefulWidget {
  const _NodeDialogOpener();

  @override
  ConsumerState<_NodeDialogOpener> createState() => _NodeDialogOpenerState();
}

final class _NodeDialogOpenerState extends ConsumerState<_NodeDialogOpener> {
  final _input = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _open() {
    final profileState = ref.read(localProfileProvider);
    final profile = profileState.asData?.value;
    final NodeId id;
    try {
      id = NodeId(_input.text);
    } on FormatException catch (formatError) {
      setState(() => _error = formatError.message);
      return;
    }
    if (RegExp(r'^0+$').hasMatch(id.value)) {
      setState(() => _error = 'Нулевой NodeID не адресует участника сети');
      return;
    }
    // Без загруженного профиля нельзя отличить чужой NodeID от собственного:
    // переход блокируется с понятным состоянием формы вместо обхода проверки.
    if (profile == null) {
      setState(
        () => _error = profileState.isLoading
            ? 'Профиль устройства ещё загружаются, повторите попытку'
            : 'Профиль устройства недоступен, повторите попытку',
      );
      return;
    }
    if (profile.id == id) {
      setState(() => _error = 'Это ваш собственный NodeID');
      return;
    }
    setState(() => _error = null);
    context.go('/network/chat/${id.value}');
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _input,
          decoration: InputDecoration(
            labelText: 'NodeID',
            hintText: '64 hex-символа',
            errorText: _error,
          ),
          onSubmitted: (_) => _open(),
        ),
        TextButton.icon(
          onPressed: _open,
          icon: const Icon(Icons.forum_outlined),
          label: const Text('Открыть диалог по NodeID'),
        ),
      ],
    );
  }
}

/// Saved dialogues stay reachable even when the participant is offline;
/// the union with live neighbours happens on the screen only.
final class _SavedConversations extends ConsumerWidget {
  const _SavedConversations({required this.neighborIds});

  final Set<String> neighborIds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final conversations = ref.watch(savedChatConversationsProvider).value;
    final offline = [
      for (final conversation in conversations ?? const <ChatConversation>[])
        if (!neighborIds.contains(conversation.peerNodeId)) conversation,
    ];
    if (offline.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionTitle('Сохранённые диалоги'),
        for (final conversation in offline)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SurfaceCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(Icons.chat_bubble_outline_rounded),
                title: Text('${conversation.peerNodeId.substring(0, 12)}…'),
                subtitle: Text(
                  conversation.lastMessage.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () =>
                    context.go('/network/chat/${conversation.peerNodeId}'),
              ),
            ),
          ),
      ],
    );
  }
}
