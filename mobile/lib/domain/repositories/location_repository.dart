import '../models/identity.dart';
import '../models/location.dart';

abstract interface class LocationRepository {
  LocationState get current;
  Stream<LocationState> watch();
  Future<void> requestAccess();
  Future<GeoPoint> currentFix();

  /// A native implementation owns bounded background scheduling and expiry.
  Future<void> startSession(Set<NodeId> recipients, GeoPoint fix);
  Future<void> stopSession();
  Future<void> hidePoint(String pointId);
}
