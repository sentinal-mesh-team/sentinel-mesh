import '../../../presentation/material.dart';
import '../../../presentation/formatters.dart';
import '../../../domain/models/chat.dart';
import '../../../app/app_routes.dart';

class MessageBubble extends StatelessWidget {
  const MessageBubble({super.key, required this.message, required this.now});
  final ChatMessage message;
  final DateTime now;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final outgoing = message.outgoing;
    final point = message.point;
    return Align(
      alignment: outgoing ? Alignment.centerRight : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: .86,
        child: Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.fromLTRB(16, 13, 16, 10),
          decoration: BoxDecoration(
            color: outgoing ? colors.primaryContainer : colors.surface,
            borderRadius: BorderRadius.circular(23),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (message.text != null)
                SelectableText(
                  message.text!,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              if (point != null) ...[
                Text(
                  'Местоположение',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                Semantics(
                  label: 'Точка на карте',
                  child: Container(
                    height: 74,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: .07),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Center(
                      child: Icon(
                        Icons.location_on_rounded,
                        color: colors.primary,
                        size: 34,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Измерено: ${ageLabel(point.measuredAt, now)} · ±${point.accuracyMeters.round()} м',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                TextButton(
                  onPressed: () => openPoint(context, point),
                  child: const Text('Открыть карту'),
                ),
              ],
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '${timeLabel(message.createdAt)} · ${deliveryLabel(message.status)}',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(fontSize: 10),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
