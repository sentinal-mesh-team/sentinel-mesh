import '../models/location.dart';

abstract interface class MapRepository {
  MapSource get current;
  Stream<MapSource> watch();

  /// Platform adapter picks a local file and validates its format/area before
  /// returning a source. Cancellation returns null, invalid files throw.
  Future<MapSource?> importPackage();
}
