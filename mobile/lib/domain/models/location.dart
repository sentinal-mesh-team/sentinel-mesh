import 'identity.dart';

/// Измеренная координата участника, пригодная для передачи будущему Go-адаптеру.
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
  String get coordinates =>
      '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';
}
