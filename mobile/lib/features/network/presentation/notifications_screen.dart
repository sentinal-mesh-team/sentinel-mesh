import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';
import '../../../app/app_dependencies.dart';
import '../../../app/app_routes.dart';

/// U12 specifies system notification content, not an extra product tab.
/// Until native adapters are connected, this page previews the same actions.
class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Уведомления')),
      body: ContentWidth(
        child: ListenableBuilder(
          listenable: Listenable.merge([app.mesh, app.map]),
          builder: (context, _) {
            final session = app.map.activeSession;
            final peer = app.mesh.state.participants.first;
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                const StatusBanner(
                  icon: Icons.preview_outlined,
                  text:
                      'Предпросмотр системных уведомлений. Внешний вид зависит от Android и производителя устройства.',
                ),
                const SizedBox(height: 20),
                SurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Sentinel Mesh · сеть',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        app.mesh.state.running
                            ? 'Mesh работает · ${app.mesh.state.neighbors.length} соседа'
                            : 'Сеть остановлена',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (session != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Позиция ${session.recipients.length} участникам · ещё ${(session.remaining(app.map.now()).inSeconds / 60).ceil()} мин',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: session == null
                              ? null
                              : () => runUiAction(context, app.map.stopSharing),
                          child: const Text('Остановить геопередачу'),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: app.mesh.state.enabled
                              ? () => app.mesh.setEnabled(false)
                              : null,
                          child: const Text('Остановить сеть'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Sentinel Mesh · новое сообщение',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        peer.title,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      const Text('Хорошо, буду у моста'),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: () => openChat(context, peer),
                        child: const Text('Открыть чат'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SurfaceCard(
                  tinted: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'На экране блокировки',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Новое сообщение',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      const Text('Содержимое скрыто'),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Обновления позиции, ACK и пересылка пакетов не создают уведомление о новом сообщении. '
                  'Для AuroraOS системное оформление задаёт отдельный платформенный адаптер.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
