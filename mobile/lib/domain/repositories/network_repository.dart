import '../models/network_snapshot.dart';

abstract interface class NetworkRepository {
  Stream<NetworkSnapshot> watch();
  Future<void> setEnabled(bool value);
  Future<void> setBluetoothEnabled(bool value);
}
