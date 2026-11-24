import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../domain/models/tracking.dart';
import '../../../presentation/adaptive_layout.dart';
import '../../../presentation/formatters.dart';
import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';
import 'map_renderer.dart';

class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});
  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  TrackedParticipant? selected;

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(trackingProvider).asData?.value;
    if (data == null) return const Center(child: CircularProgressIndicator());
    final settings = ref.watch(settingsProvider).asData?.value;
    final now = DateTime.now();
    return AdaptiveMapPage(
      title: 'Карта',
      subtitle: 'Участники mesh-сети · демонстрационные координаты',
      map: ref
          .watch(mapRendererProvider)
          .build(
            context,
            MapScene(
              ownPoint: data.ownPoint,
              participants: data.participants,
              onParticipantTap: (entry) => setState(() => selected = entry),
            ),
          ),
      details: [
        StatusBanner(
          icon: Icons.info_outline_rounded,
          text: settings?.locationEnabled == false
              ? 'Геолокация выключена в демо-настройках. Точки остаются учебными.'
              : 'ДЕМО · карта и координаты локальные; GPS и mesh пока не подключены.',
        ),
        const SectionTitle('Моё положение'),
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Вы', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(data.ownPoint.coordinates),
              Text(
                'Точность ±${data.ownPoint.accuracyMeters.round()} м · ${ageLabel(data.ownPoint.measuredAt, now)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        if (selected != null) ...[
          const SectionTitle('Выбранный участник'),
          _participantCard(context, selected!, now, highlighted: true),
        ],
        SectionTitle('Участники · ${data.participants.length}'),
        for (final entry in data.participants)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _participantCard(context, entry, now),
          ),
      ],
    );
  }

  Widget _participantCard(
    BuildContext context,
    TrackedParticipant entry,
    DateTime now, {
    bool highlighted = false,
  }) => SurfaceCard(
    tinted: highlighted,
    padding: EdgeInsets.zero,
    child: ListTile(
      leading: PeerAvatar(peer: entry.participant),
      title: Text(entry.participant.title),
      subtitle: Text(
        '${reachabilityLabel(entry.participant.reachability)} · ${ageLabel(entry.point.measuredAt, now)}\n${entry.point.coordinates}',
      ),
      isThreeLine: true,
      onTap: () => setState(() => selected = entry),
    ),
  );
}
