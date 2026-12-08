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
}

final class OfflineArea {
  const OfflineArea({
    required this.id,
    required this.name,
    required this.bounds,
    required this.bytes,
    required this.savedAt,
  });
  final String id;
  final String name;
  final GeoBounds bounds;
  final int bytes;
  final DateTime savedAt;
}

final class OfflineMapsSnapshot {
  OfflineMapsSnapshot({
    required List<OfflineArea> areas,
    this.available = false,
    this.progress,
    this.activeName,
  }) : areas = List.unmodifiable(areas);
  final List<OfflineArea> areas;
  final bool available;
  final double? progress;
  final String? activeName;
}
