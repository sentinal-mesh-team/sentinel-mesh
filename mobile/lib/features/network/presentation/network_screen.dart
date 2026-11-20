import 'package:flutter/services.dart';
import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';
import '../../../presentation/formatters.dart';
import '../../../app/app_dependencies.dart';
import '../../../app/app_routes.dart';
import '../../../domain/models/identity.dart';
import '../../../domain/models/network.dart';
import '../../preferences/presentation/preferences_sheet.dart';
import 'notifications_screen.dart';

class NetworkScreen extends StatelessWidget {
  const NetworkScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: app.mesh,
        builder: (context, _) {
          final state = app.mesh.state;
          final known = state.participants
              .where((p) => !state.neighbors.any((n) => n.id == p.id))
              .toList();
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Сеть',
                          style: Theme.of(context).textTheme.headlineLarge,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Предпросмотр уведомлений',
                        onPressed: () => Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const NotificationsScreen(),
                          ),
                        ),
                        icon: const Icon(Icons.notifications_none_rounded),
                      ),
                      IconButton(
                        tooltip: 'Оформление и состояния',
                        onPressed: () => showPreferences(context),
                        icon: const Icon(Icons.tune_rounded, size: 22),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                sliver: SliverList.list(
                  children: [
                    SurfaceCard(
                      tinted: true,
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  state.enabled
                                      ? 'Mesh включён'
                                      : 'Mesh выключен',
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  state.running
                                      ? 'Работает в фоне · учебная сеть'
                                      : 'История чатов доступна',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          Semantics(
                            label: 'Включить mesh-сеть',
                            child: Switch(
                              value: state.enabled,
                              onChanged: app.mesh.busy
                                  ? null
                                  : app.mesh.setEnabled,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (app.mesh.error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          app.mesh.error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    if (state.radio != RadioStatus.ready) ...[
                      const SizedBox(height: 12),
                      StatusBanner(
                        icon: Icons.bluetooth_disabled_rounded,
                        text: switch (state.radio) {
                          RadioStatus.permissionDenied =>
                            'Нет разрешения на поиск устройств',
                          RadioStatus.bluetoothOff => 'Bluetooth выключен',
                          RadioStatus.unsupported =>
                            'Mesh-радио не поддерживается на этом устройстве',
                          RadioStatus.ready => '',
                        },
                        action: state.radio == RadioStatus.unsupported
                            ? null
                            : TextButton(
                                onPressed: () => runUiAction(
                                  context,
                                  app.mesh.repository.requestRadioAccess,
                                ),
                                child: Text(
                                  state.radio == RadioStatus.bluetoothOff
                                      ? 'Включить'
                                      : 'Разрешить',
                                ),
                              ),
                      ),
                    ],
                    SectionTitle('Рядом · ${state.neighbors.length}'),
                    if (state.neighbors.isEmpty)
                      SurfaceCard(
                        child: Text(
                          state.enabled
                              ? 'Прямых соседей пока нет. Сообщения можно оставить в очереди.'
                              : 'Включите сеть для поиска устройств рядом.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    for (final peer in state.neighbors)
                      _peer(context, peer, peer.id.short),
                    const SectionTitle('Известные участники'),
                    for (final peer in known)
                      _peer(
                        context,
                        peer,
                        state.running
                            ? reachabilityLabel(peer.reachability)
                            : 'Ранее обнаружен',
                      ),
                    const SizedBox(height: 8),
                    Text(
                      'Обнаружение участника не гарантирует доступный маршрут.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SectionTitle('Мой NodeID'),
                    SurfaceCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(
                            app.mesh.ownId.value,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  fontFamily: 'monospace',
                                  height: 1.8,
                                ),
                          ),
                          const SizedBox(height: 8),
                          TextButton.icon(
                            onPressed: () async {
                              try {
                                await Clipboard.setData(
                                  ClipboardData(text: app.mesh.ownId.value),
                                );
                                if (context.mounted) {
                                  showMessage(context, 'NodeID скопирован');
                                }
                              } catch (_) {
                                if (context.mounted) {
                                  showMessage(
                                    context,
                                    'Буфер обмена недоступен. Выделите NodeID для копирования.',
                                  );
                                }
                              }
                            },
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            label: const Text('Скопировать'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Icon(
                          state.notificationsAllowed
                              ? Icons.notifications_active_outlined
                              : Icons.notifications_off_outlined,
                          size: 18,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            state.notificationsAllowed
                                ? 'Уведомления включены'
                                : 'Уведомления выключены',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        if (!state.notificationsAllowed)
                          TextButton(
                            onPressed: () => runUiAction(
                              context,
                              app.notifications.requestPermission,
                            ),
                            child: const Text('Разрешить'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Интерфейс MVP · демонстрационные участники\nРадио и фоновая служба ещё не подключены.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _peer(BuildContext context, Participant peer, String subtitle) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: SurfaceCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            leading: PeerAvatar(peer: peer, radius: 21),
            title: Text(peer.title),
            subtitle: Text(
              subtitle,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => openChat(context, peer),
          ),
        ),
      );
}
