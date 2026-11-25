import '../../core/go_bridge.dart';
import '../../domain/models/identity.dart';
import '../../domain/models/local_profile.dart';
import '../../domain/repositories/local_profile_repository.dart';

final class GoLocalProfileRepository implements LocalProfileRepository {
  const GoLocalProfileRepository(this.bridge);
  final GoBridge bridge;

  @override
  Future<LocalProfile> get() async {
    final profile = bridge.getLocalProfile();
    return LocalProfile(id: NodeId(profile.id), name: profile.name);
  }

  @override
  Future<void> updateName(String name) async {
    bridge.updateLocalName(name);
  }
}
