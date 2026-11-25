import '../models/local_profile.dart';

abstract interface class LocalProfileRepository {
  Future<LocalProfile> get();
  Future<void> updateName(String name);
}
