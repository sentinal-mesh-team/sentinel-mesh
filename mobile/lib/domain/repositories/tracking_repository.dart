import '../models/tracking.dart';

abstract interface class TrackingRepository {
  Stream<TrackingSnapshot> watch();
}
