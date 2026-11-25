import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../presentation/material.dart';
import '../../../domain/models/identity.dart';
import 'map_renderer.dart';

/// flutter_map выполняет жесты, масштаб и маркеры. Сетевые тайлы не запрашиваются.
final class FlutterMapRenderer implements MapRenderer {
  const FlutterMapRenderer();

  @override
  Widget build(BuildContext context, MapScene scene) {
    final colors = Theme.of(context).colorScheme;
    final selection = scene.selection;
    final ownPoint = scene.ownPoint;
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
            ownPoint?.latitude ?? 61.7893,
            ownPoint?.longitude ?? 34.3591,
          ),
          initialZoom: 13.5,
          minZoom: 10,
          maxZoom: 17,
          onTap: (_, point) =>
              scene.onTap?.call(point.latitude, point.longitude),
        ),
        children: [
          ColoredBox(color: colors.surfaceContainerHighest),
          PolygonLayer(
            polygons: [
              Polygon(
                points: const [
                  LatLng(61.775, 34.325),
                  LatLng(61.812, 34.338),
                  LatLng(61.813, 34.390),
                  LatLng(61.777, 34.401),
                ],
                color: const Color(0xFFB9D9C3),
              ),
              Polygon(
                points: const [
                  LatLng(61.775, 34.325),
                  LatLng(61.790, 34.320),
                  LatLng(61.794, 34.342),
                  LatLng(61.779, 34.348),
                ],
                color: const Color(0xFFABC9E9),
              ),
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
          PolylineLayer(
            polylines: [
              for (final line in const [
                [
                  LatLng(61.775, 34.350),
                  LatLng(61.789, 34.357),
                  LatLng(61.810, 34.380),
                ],
                [
                  LatLng(61.786, 34.325),
                  LatLng(61.790, 34.355),
                  LatLng(61.785, 34.397),
                ],
                [
                  LatLng(61.803, 34.335),
                  LatLng(61.796, 34.370),
                  LatLng(61.800, 34.393),
                ],
              ])
                Polyline(points: line, color: Colors.white, strokeWidth: 5),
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
          const Positioned(left: 12, bottom: 12, child: _DemoBadge()),
        ],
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

class _DemoBadge extends StatelessWidget {
  const _DemoBadge();
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: .92),
      borderRadius: BorderRadius.circular(10),
    ),
    child: const Padding(
      padding: EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      child: Text('ДЕМО · схема без тайлов'),
    ),
  );
}
