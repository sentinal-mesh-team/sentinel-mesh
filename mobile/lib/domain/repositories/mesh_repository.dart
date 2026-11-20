import '../models/identity.dart';
import '../models/network.dart';

abstract interface class MeshRepository {
  NodeId get ownId;
  MeshState get current;
  Stream<MeshState> watch();
  Future<void> setEnabled(bool enabled);
  Future<void> requestRadioAccess();
}
