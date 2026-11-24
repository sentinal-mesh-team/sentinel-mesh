import 'dart:math' as math;

/// Географический прямоугольник без зависимости от пакета карты.
final class GeoBounds {
  const GeoBounds({
    required this.south,
    required this.west,
    required this.north,
    required this.east,
  });

  factory GeoBounds.between(
    double latitudeA,
    double longitudeA,
    double latitudeB,
    double longitudeB,
  ) => GeoBounds(
    south: math.min(latitudeA, latitudeB),
    west: math.min(longitudeA, longitudeB),
    north: math.max(latitudeA, latitudeB),
    east: math.max(longitudeA, longitudeB),
  );

  final double south;
  final double west;
  final double north;
  final double east;

  /// Оценка для учебного пакета при масштабах 10–14 и условных 18 КиБ/тайл.
  int get estimatedBytes {
    var count = 0;
    for (var zoom = 10; zoom <= 14; zoom++) {
      final n = 1 << zoom;
      int x(double longitude) =>
          (((longitude + 180) / 360 * n).floor()).clamp(0, n - 1);
      int y(double latitude) {
        final radians = latitude.clamp(-85.0511, 85.0511) * math.pi / 180;
        return ((1 -
                    math.log(math.tan(radians) + 1 / math.cos(radians)) /
                        math.pi) /
                2 *
                n)
            .floor()
            .clamp(0, n - 1);
      }

      count += (x(east) - x(west) + 1) * (y(south) - y(north) + 1);
    }
    return count * 18 * 1024;
  }
}

final class OfflineArea {
  const OfflineArea({
    required this.id,
    required this.name,
    required this.bounds,
    required this.bytes,
    required this.savedAt,
    required this.demo,
  });
  final String id;
  final String name;
  final GeoBounds bounds;
  final int bytes;
  final DateTime savedAt;
  final bool demo;
}

final class OfflineMapsSnapshot {
  OfflineMapsSnapshot({
    required List<OfflineArea> areas,
    this.progress,
    this.activeName,
  }) : areas = List.unmodifiable(areas);
  final List<OfflineArea> areas;
  final double? progress;
  final String? activeName;
}
