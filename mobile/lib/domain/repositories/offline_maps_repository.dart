import '../models/offline_area.dart';

abstract interface class OfflineMapsRepository {
  Stream<OfflineMapsSnapshot> watch();
  Future<void> download(GeoBounds bounds);
  Future<void> delete(String id);
}
