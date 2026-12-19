import 'dart:convert';

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../presentation/material.dart';
import '../../../domain/models/identity.dart';
import 'map_renderer.dart';

/// flutter_map выполняет жесты, масштаб и маркеры. Сетевые тайлы не запрашиваются.
final class FlutterMapRenderer implements MapRenderer {
  const FlutterMapRenderer({this.localTileDirectory});

  /// Каталог растровых тайлов прототипа `<каталог>/<z>/<x>/<y>.png`
  /// (XYZ без инверсии Y, PNG 256×256). Источник карт для MVP согласуется
  /// отдельно. `null` сохраняет режим «Карта без подложки».
  final String? localTileDirectory;

  /// flutter_map показывает состояние ошибки только при заданном
  /// errorImage: без него ошибочный тайл не помечается готовым к
  /// отображению. Содержимое подменяет заглушка из tileBuilder.
  static final ImageProvider _errorTileImage = MemoryImage(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    ),
  );

  @override
  Widget build(BuildContext context, MapScene scene) {
    final colors = Theme.of(context).colorScheme;
    final selection = scene.selection;
    final ownPoint = scene.ownPoint;
    final directory = localTileDirectory;
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: FlutterMap(
        key: ValueKey(
          ownPoint == null
              ? 'no-position'
              : '${ownPoint.latitude}:${ownPoint.longitude}:${ownPoint.measuredAt.microsecondsSinceEpoch}',
        ),
        options: MapOptions(
          initialCenter: LatLng(
            ownPoint?.latitude ?? 0,
            ownPoint?.longitude ?? 0,
          ),
          initialZoom: ownPoint == null ? 2 : 13.5,
          minZoom: 1,
          maxZoom: 17,
          onTap: (_, point) =>
              scene.onTap?.call(point.latitude, point.longitude),
        ),
        children: [
          ColoredBox(color: colors.surfaceContainerHighest),
          if (directory != null)
            TileLayer(
              key: ValueKey('local-tiles:$directory'),
              urlTemplate: '$directory/{z}/{x}/{y}.png',
              tileProvider: FileTileProvider(),
              errorImage: _errorTileImage,
              tileBuilder: (context, tile, tileImage) =>
                  tileImage.loadError ? _unavailableTile(context) : tile,
            ),
          PolygonLayer(
            polygons: [
              if (selection != null)
                Polygon(
                  points: [
                    LatLng(selection.south, selection.west),
                    LatLng(selection.south, selection.east),
                    LatLng(selection.north, selection.east),
                    LatLng(selection.north, selection.west),
                  ],
                  color: colors.primary.withValues(alpha: .16),
                  borderColor: colors.primary,
                  borderStrokeWidth: 3,
                ),
            ],
          ),
          MarkerLayer(
            markers: [
              if (ownPoint != null)
                Marker(
                  point: LatLng(ownPoint.latitude, ownPoint.longitude),
                  width: 92,
                  height: 58,
                  child: _marker(
                    context,
                    'Вы',
                    colors.primary,
                    Icons.my_location,
                  ),
                ),
              for (final tracked in scene.participants)
                Marker(
                  point: LatLng(
                    tracked.point.latitude,
                    tracked.point.longitude,
                  ),
                  width: 112,
                  height: 62,
                  child: GestureDetector(
                    onTap: () => scene.onParticipantTap?.call(tracked),
                    child: _marker(
                      context,
                      tracked.participant.title,
                      tracked.participant.reachability == Reachability.stale
                          ? colors.outline
                          : colors.tertiary,
                      Icons.person_pin_circle,
                    ),
                  ),
                ),
              if (scene.firstCorner case (final latitude, final longitude))
                Marker(
                  point: LatLng(latitude, longitude),
                  width: 34,
                  height: 34,
                  child: Icon(Icons.adjust, color: colors.primary, size: 30),
                ),
            ],
          ),
          Positioned(
            left: 12,
            bottom: 12,
            child: _MapBadge(covered: directory != null),
          ),
        ],
      ),
    );
  }

  Widget _unavailableTile(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(color: colors.errorContainer),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Text(
              'Подложка недоступна',
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: colors.onErrorContainer),
            ),
          ),
        ),
      ),
    );
  }

  Widget _marker(
    BuildContext context,
    String label,
    Color color,
    IconData icon,
  ) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, color: color, size: 34),
      DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      ),
    ],
  );
}

class _MapBadge extends StatelessWidget {
  const _MapBadge({required this.covered});

  final bool covered;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: .92),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      child: Text(covered ? 'Локальная подложка' : 'Карта без подложки'),
    ),
  );
}
