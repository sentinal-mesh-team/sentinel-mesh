import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../domain/models/offline_area.dart';
import '../../../presentation/adaptive_layout.dart';
import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';
import '../../map/presentation/map_renderer.dart';

class OfflineMapsScreen extends ConsumerStatefulWidget {
  const OfflineMapsScreen({super.key});
  @override
  ConsumerState<OfflineMapsScreen> createState() => _OfflineMapsScreenState();
}

class _OfflineMapsScreenState extends ConsumerState<OfflineMapsScreen> {
  (double, double)? firstCorner;
  GeoBounds? bounds;

  void select(double latitude, double longitude) {
    setState(() {
      if (firstCorner == null || bounds != null) {
        firstCorner = (latitude, longitude);
        bounds = null;
      } else {
        final (firstLatitude, firstLongitude) = firstCorner!;
        bounds = GeoBounds.between(
          firstLatitude,
          firstLongitude,
          latitude,
          longitude,
        );
        firstCorner = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tracking = ref.watch(trackingProvider).asData?.value;
    final offline = ref.watch(offlineMapsProvider).asData?.value;
    return AdaptiveMapPage(
      title: 'Офлайн-карты',
      subtitle:
          'ДЕМО · выберите два противоположных угла. Тайлы не скачиваются.',
      map: tracking == null
          ? const Center(child: CircularProgressIndicator())
          : ref
                .watch(mapRendererProvider)
                .build(
                  context,
                  MapScene(
                    ownPoint: tracking.ownPoint,
                    participants: const [],
                    selection: bounds,
                    firstCorner: firstCorner,
                    onTap: select,
                  ),
                ),
      details: [
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                bounds != null
                    ? 'Выбрана прямоугольная область'
                    : firstCorner != null
                    ? 'Коснитесь противоположного угла'
                    : 'Коснитесь первого угла на карте',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (bounds != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Условный размер: ~${(bounds!.estimatedBytes / 1048576).toStringAsFixed(1)} МиБ · масштабы 10–14',
                ),
                Text(
                  'Оценка демонстрационная, источник карт не подключён.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: bounds == null || offline?.progress != null
                    ? null
                    : () async {
                        final selected = bounds!;
                        await runUiAction(
                          context,
                          () => ref
                              .read(offlineMapsRepositoryProvider)
                              .downloadDemo(selected),
                        );
                        if (mounted) setState(() => bounds = null);
                      },
                icon: const Icon(Icons.download_rounded),
                label: const Text('Имитировать загрузку'),
              ),
              if (offline?.progress != null) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(value: offline!.progress),
                const SizedBox(height: 6),
                Text('Демо-загрузка ${(offline.progress! * 100).round()}%'),
              ],
            ],
          ),
        ),
        SectionTitle('Сохранённые области · ${offline?.areas.length ?? 0}'),
        if (offline == null)
          const Center(child: CircularProgressIndicator())
        else if (offline.areas.isEmpty)
          const SurfaceCard(
            child: Text('Демо-областей пока нет. Выберите участок на карте.'),
          )
        else
          for (final area in offline.areas)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: SurfaceCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.map_rounded),
                  title: Text(area.name),
                  subtitle: Text(
                    'ДЕМО · ~${(area.bytes / 1048576).toStringAsFixed(1)} МиБ · без файлов карты',
                  ),
                  trailing: IconButton(
                    tooltip: 'Удалить демо-область',
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => runUiAction(
                      context,
                      () => ref
                          .read(offlineMapsRepositoryProvider)
                          .delete(area.id),
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }
}
