import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';
import '../../../presentation/formatters.dart';
import '../../../app/app_dependencies.dart';
import '../../../domain/models/location.dart';
import '../../preferences/presentation/preferences_sheet.dart';
import 'map_renderer.dart';
import 'map_source_sheet.dart';
import 'participant_card.dart';
import 'share_position_sheet.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key, this.historicalPoint});
  final GeoPoint? historicalPoint;
  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  GeoPoint? _selected;
  @override
  void initState() {
    super.initState();
    _selected = widget.historicalPoint;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return SafeArea(
      bottom: false,
      top: widget.historicalPoint == null,
      child: ListenableBuilder(
        listenable: app.map,
        builder: (context, _) {
          final model = app.map;
          final access = model.location.access;
          var own =
              access == LocationAccess.allowed ||
                  access == LocationAccess.approximate
              ? model.location.ownPoint
              : null;
          final points = [...model.visiblePoints];
          final historical = widget.historicalPoint;
          if (historical != null) {
            points.removeWhere((p) => p.owner == historical.owner);
            if (historical.owner == app.mesh.ownId) {
              own = historical;
            } else {
              points.add(historical);
            }
          }
          return Column(
            children: [
              if (historical == null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Карта',
                          style: Theme.of(context).textTheme.headlineLarge,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Карта района',
                        onPressed: () => showMapSource(context),
                        icon: const Icon(Icons.layers_outlined),
                      ),
                      IconButton(
                        tooltip: 'Оформление и состояния',
                        onPressed: () => showPreferences(context),
                        icon: const Icon(Icons.tune_rounded, size: 22),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: model.source.kind == MapSourceKind.none
                    ? _withoutMap(context, own, points)
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final height = constraints.maxHeight < 480
                              ? 480.0
                              : constraints.maxHeight;
                          final map = SizedBox(
                            height: height,
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: app.mapRenderer.build(
                                    context,
                                    MapScene(
                                      source: model.source,
                                      points: points,
                                      ownPoint: own,
                                      center: historical,
                                      now: model.now(),
                                      participant: app.mesh.participant,
                                      onSelect: (point) =>
                                          setState(() => _selected = point),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: 16,
                                  top: 12,
                                  right: 76,
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: ActionChip(
                                      avatar: const Icon(
                                        Icons.offline_pin_outlined,
                                        size: 16,
                                      ),
                                      label: Text(model.source.label),
                                      onPressed: () => showMapSource(context),
                                    ),
                                  ),
                                ),
                                if (!model.location.canShare)
                                  Positioned(
                                    left: 14,
                                    right: 14,
                                    top: 60,
                                    child: SurfaceCard(
                                      padding: const EdgeInsets.all(14),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            access == LocationAccess.disabled
                                                ? 'Геолокация выключена'
                                                : 'Нет доступа к геолокации',
                                            style: Theme.of(
                                              context,
                                            ).textTheme.titleSmall,
                                          ),
                                          Text(
                                            'Полученные точки и чаты доступны',
                                            style: Theme.of(
                                              context,
                                            ).textTheme.bodySmall,
                                          ),
                                          TextButton(
                                            onPressed: () => runUiAction(
                                              context,
                                              model
                                                  .locationRepository
                                                  .requestAccess,
                                            ),
                                            child: const Text('Разрешить'),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                Positioned(
                                  left: 14,
                                  right: 14,
                                  bottom: 12,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (_selected != null)
                                        ConstrainedBox(
                                          constraints: BoxConstraints(
                                            maxHeight: height * .62,
                                          ),
                                          child: SingleChildScrollView(
                                            child: ParticipantCard(
                                              point: _selected!,
                                              historical:
                                                  historical?.id ==
                                                  _selected!.id,
                                              onClose: () => setState(
                                                () => _selected = null,
                                              ),
                                            ),
                                          ),
                                        )
                                      else if (model.activeSession != null)
                                        _activeSession(context)
                                      else ...[
                                        if (own != null)
                                          SurfaceCard(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 16,
                                              vertical: 10,
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  'Моя позиция',
                                                  style: Theme.of(
                                                    context,
                                                  ).textTheme.titleSmall,
                                                ),
                                                Text(
                                                  'Только на этом устройстве · ±${own.accuracyMeters.round()} м',
                                                  style: Theme.of(
                                                    context,
                                                  ).textTheme.bodySmall,
                                                ),
                                              ],
                                            ),
                                          ),
                                        const SizedBox(height: 8),
                                        FilledButton(
                                          onPressed: () =>
                                              showSharePosition(context),
                                          child: const Text('Поделиться'),
                                        ),
                                      ],
                                      const SizedBox(height: 8),
                                      Container(
                                        padding: const EdgeInsets.all(4),
                                        decoration: BoxDecoration(
                                          color: Theme.of(context)
                                              .scaffoldBackgroundColor
                                              .withValues(alpha: .94),
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Text(
                                          'Учебная схема · не для навигации',
                                          textAlign: TextAlign.center,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(fontSize: 10),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                          return constraints.maxHeight < 480
                              ? SingleChildScrollView(child: map)
                              : map;
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _activeSession(BuildContext context) {
    final app = AppScope.of(context);
    final session = app.map.activeSession!;
    final names = session.recipients
        .map((id) => app.mesh.participant(id).title)
        .join(', ');
    final remaining = (session.remaining(app.map.now()).inSeconds / 60).ceil();
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Передача позиции включена',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            '$names · осталось $remaining мин',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          Text(
            'Последняя точка: ${ageLabel(session.lastPointAt, app.map.now())}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: () => runUiAction(context, app.map.stopSharing),
            child: const Text('Остановить геопередачу'),
          ),
        ],
      ),
    );
  }

  Widget _withoutMap(
    BuildContext context,
    GeoPoint? own,
    List<GeoPoint> points,
  ) {
    final app = AppScope.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      children: [
        const StatusBanner(
          text: 'Нет offline-карты\nВыберите пакет этого района',
          icon: Icons.map_outlined,
        ),
        const SizedBox(height: 16),
        if (own != null)
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Моя позиция',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                SelectableText(
                  own.coordinates,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text(
                  'Измерено: ${ageLabel(own.measuredAt, app.map.now())} · ±${own.accuracyMeters.round()} м',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                const Text('Координаты можно отправить без карты'),
                TextButton(
                  onPressed: () => showSharePosition(context),
                  child: const Text('Поделиться позицией'),
                ),
              ],
            ),
          )
        else
          StatusBanner(
            text: 'Нет доступа к геолокации',
            icon: Icons.location_off_outlined,
            action: TextButton(
              onPressed: () => runUiAction(
                context,
                app.map.locationRepository.requestAccess,
              ),
              child: const Text('Разрешить'),
            ),
          ),
        if (app.map.activeSession != null) ...[
          const SizedBox(height: 14),
          _activeSession(context),
        ],
        const SectionTitle('Полученные точки'),
        for (final point in points)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SurfaceCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                title: Text(app.mesh.participant(point.owner).title),
                subtitle: Text(
                  'Последняя точка · ${ageLabel(point.measuredAt, app.map.now())}',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (context) => SingleChildScrollView(
                    child: ParticipantCard(
                      point: point,
                      historical: widget.historicalPoint?.id == point.id,
                      onClose: () => Navigator.pop(context),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (points.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Полученных точек пока нет'),
          ),
        const SizedBox(height: 20),
        Text(
          'Подложка не загружается по mesh. Файл района нужно подготовить заранее.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => showMapSource(context),
          child: const Text('Выбрать файл карты'),
        ),
      ],
    );
  }
}
