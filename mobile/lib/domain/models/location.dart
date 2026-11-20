import 'identity.dart';

enum LocationAccess { allowed, approximate, denied, disabled }

enum ShareMode { once, fifteenMinutes }

final class GeoPoint {
  const GeoPoint({
    required this.id,
    required this.owner,
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.measuredAt,
    required this.receivedAt,
  }) : assert(latitude >= -90 && latitude <= 90),
       assert(longitude >= -180 && longitude <= 180),
       assert(accuracyMeters >= 0);

  final String id;
  final NodeId owner;
  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime measuredAt;
  final DateTime receivedAt;
  bool isStale(DateTime now) =>
      now.difference(measuredAt) >= const Duration(minutes: 5);
  String get coordinates =>
      '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';
}

final class GeoSession {
  GeoSession({
    required Set<NodeId> recipients,
    required this.startedAt,
    required this.expiresAt,
    required this.lastPointAt,
  }) : recipients = Set.unmodifiable(recipients);
  final Set<NodeId> recipients;
  final DateTime startedAt;
  final DateTime expiresAt;
  final DateTime lastPointAt;
  Duration remaining(DateTime now) =>
      expiresAt.isAfter(now) ? expiresAt.difference(now) : Duration.zero;
}

final class LocationState {
  LocationState({
    required this.access,
    this.ownPoint,
    List<GeoPoint> points = const [],
    Set<String> hiddenPointIds = const {},
    this.session,
  }) : points = List.unmodifiable(points),
       hiddenPointIds = Set.unmodifiable(hiddenPointIds);
  final LocationAccess access;
  final GeoPoint? ownPoint;
  final List<GeoPoint> points;
  final Set<String> hiddenPointIds;
  final GeoSession? session;
  bool get canShare =>
      ownPoint != null &&
      (access == LocationAccess.allowed ||
          access == LocationAccess.approximate);
}

/// The schematic demo renderer is distinct from a real, validated offline pack.
enum MapSourceKind { demo, offlinePackage, none }

final class MapSource {
  const MapSource({required this.kind, required this.label, this.localPath});
  final MapSourceKind kind;
  final String label;
  final String? localPath;
}
