import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';
import '../../../presentation/formatters.dart';
import '../../../app/app_dependencies.dart';
import '../../../app/app_routes.dart';
import '../../../domain/models/location.dart';

class ParticipantCard extends StatelessWidget {
  const ParticipantCard({
    super.key,
    required this.point,
    required this.onClose,
    this.historical = false,
  });
  final GeoPoint point;
  final VoidCallback onClose;
  final bool historical;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final peer = app.mesh.participant(point.owner);
    final own = point.owner == app.mesh.ownId;
    final stale = point.isStale(app.map.now());
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  own
                      ? 'Моя позиция'
                      : '${peer.title}${stale ? ' · последняя точка' : ''}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: 'Закрыть карточку',
                onPressed: onClose,
                icon: const Icon(Icons.close, size: 20),
              ),
            ],
          ),
          Text(
            historical
                ? 'Историческое место из сообщения'
                : own
                ? 'Только на этом устройстве'
                : 'Последняя полученная позиция',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          Text('Измерено: ${ageLabel(point.measuredAt, app.map.now())}'),
          Text(
            'Получено: ${ageLabel(point.receivedAt, app.map.now())}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Text(
            'Точность: примерно ±${point.accuracyMeters.round()} м',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          SelectableText(point.coordinates),
          if (stale)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Эта точка не подтверждает, где участник находится сейчас.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (!own) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: () => openChat(context, peer),
                    child: const Text('Написать'),
                  ),
                ),
                if (!historical) ...[
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () async {
                      await runUiAction(context, () => app.map.hide(point));
                      if (context.mounted) {
                        onClose();
                        showMessage(
                          context,
                          'Точка скрыта только на этом устройстве',
                        );
                      }
                    },
                    child: const Text('Скрыть'),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}
