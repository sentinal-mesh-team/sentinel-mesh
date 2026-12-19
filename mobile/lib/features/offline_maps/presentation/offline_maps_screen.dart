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
    final offline = ref.watch(offlineMapsProvider).asData?.value;
    return AdaptiveMapPage(
      title: 'Офлайн-карты',
      subtitle: 'Загрузка областей офлайн-карт пока не подключена',
      map: ref
          .watch(mapRendererProvider)
          .build(
            context,
            MapScene(
              ownPoint: null,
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
              if (bounds != null && offline?.available != true)
                const Text('Загрузка выбранной области пока недоступна.'),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed:
                    offline?.available == true &&
                        bounds != null &&
                        offline?.progress == null
                    ? () async {
                        final selected = bounds!;
                        await runUiAction(
                          context,
                          () => ref
                              .read(offlineMapsRepositoryProvider)
                              .download(selected),
                        );
                        if (mounted) setState(() => bounds = null);
                      }
                    : null,
                icon: const Icon(Icons.download_rounded),
                label: Text(
                  offline?.available == true
                      ? 'Скачать область'
                      : 'Загрузка недоступна',
                ),
              ),
              if (offline?.progress != null) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(value: offline!.progress),
              ],
            ],
          ),
        ),
        SectionTitle('Сохранённые области · ${offline?.areas.length ?? 0}'),
        if (offline == null)
          const Center(child: CircularProgressIndicator())
        else if (offline.areas.isEmpty)
          SurfaceCard(
            child: Text(
              offline.available
                  ? 'Сохранённых областей пока нет.'
                  : 'Сохранённых областей нет. Загрузка областей не подключена.',
            ),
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
                    '~${(area.bytes / 1048576).toStringAsFixed(1)} МиБ',
                  ),
                  trailing: IconButton(
                    tooltip: 'Удалить область',
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: offline.available
                        ? () => runUiAction(
                            context,
                            () => ref
                                .read(offlineMapsRepositoryProvider)
                                .delete(area.id),
                          )
                        : null,
                  ),
                ),
              ),
            ),
      ],
    );
  }
}
