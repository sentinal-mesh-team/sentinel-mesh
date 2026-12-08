import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../domain/models/location_fix.dart';
import '../../../domain/models/tracking.dart';
import '../../../domain/repositories/location_provider.dart';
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
    final location = ref.watch(currentLocationProvider);
    final ownPoint = location.asData?.value;
    final now = DateTime.now();
    return AdaptiveMapPage(
      title: 'Карта',
      subtitle: 'Положение устройства и участники сети',
      map: ref
          .watch(mapRendererProvider)
          .build(
            context,
            MapScene(
              ownPoint: ownPoint,
              participants: data.participants,
              onParticipantTap: (entry) => setState(() => selected = entry),
            ),
          ),
      details: [
        const StatusBanner(
          icon: Icons.info_outline_rounded,
          text:
              'Картографическая подложка и источник участников пока не подключены.',
        ),
        const SectionTitle('Моё положение'),
        location.when(
          skipLoadingOnRefresh: false,
          loading: () => const SurfaceCard(
            child: Text('Определяем местоположение устройства…'),
          ),
          error: (error, _) => SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_locationMessage(error)),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => ref.invalidate(currentLocationProvider),
                  child: const Text('Повторить'),
                ),
              ],
            ),
          ),
          data: (point) => _ownPositionCard(context, point, now),
        ),
        if (selected != null) ...[
          const SectionTitle('Выбранный участник'),
          _participantCard(context, selected!, now, highlighted: true),
        ],
        SectionTitle('Участники · ${data.participants.length}'),
        if (data.participants.isEmpty)
          const SurfaceCard(
            child: Text('Участников пока нет. Сеть не подключена.'),
          ),
        for (final entry in data.participants)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _participantCard(context, entry, now),
          ),
      ],
    );
  }

  Widget _ownPositionCard(
    BuildContext context,
    LocationFix point,
    DateTime now,
  ) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Вы', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(point.coordinates),
        Text(
          'Точность ±${point.accuracyMeters.round()} м · ${ageLabel(point.measuredAt, now)}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        TextButton(
          onPressed: () => ref.invalidate(currentLocationProvider),
          child: const Text('Обновить положение'),
        ),
      ],
    ),
  );

  String _locationMessage(Object error) => switch (error) {
    LocationException(failure: LocationFailure.disabledInApp) =>
      'Геолокация выключена в настройках приложения.',
    LocationException(failure: LocationFailure.disabled) =>
      'Геолокация выключена в настройках устройства.',
    LocationException(failure: LocationFailure.denied) =>
      'Доступ к местоположению не предоставлен.',
    LocationException(failure: LocationFailure.deniedForever) =>
      'Доступ к местоположению заблокирован. Разрешите его в настройках устройства.',
    LocationException(failure: LocationFailure.noFix) =>
      'Координаты пока не получены. Проверьте приём сигнала и повторите запрос.',
    LocationException(failure: LocationFailure.unavailable) =>
      'Геолокация на этой платформе пока не подключена.',
    _ => 'Не удалось получить координаты устройства.',
  };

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
