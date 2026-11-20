import 'dart:async';
import '../domain/models/identity.dart';
import '../domain/models/network.dart';
import '../domain/repositories/mesh_repository.dart';
import '../domain/repositories/location_repository.dart';
import 'support.dart';

final class MeshController extends ViewModel {
  MeshController(this.repository, this.location) : state = repository.current {
    _subscription = repository.watch().listen(
      (value) {
        state = value;
        changed();
      },
      onError: (Object _) {
        error = 'Состояние сети недоступно';
        changed();
      },
    );
  }
  final MeshRepository repository;
  final LocationRepository location;
  late final StreamSubscription<MeshState> _subscription;
  MeshState state;
  bool busy = false;
  String? error;
  NodeId get ownId => repository.ownId;
  Participant participant(NodeId id) => state.participants.firstWhere(
    (p) => p.id == id,
    orElse: () => Participant(id: id, reachability: Reachability.unknown),
  );
  Future<void> setEnabled(bool value) async {
    if (busy) {
      return;
    }
    busy = true;
    error = null;
    changed();
    try {
      if (!value) {
        await location.stopSession();
      }
      await repository.setEnabled(value);
    } catch (_) {
      error = 'Не удалось изменить состояние сети';
    } finally {
      busy = false;
      changed();
    }
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }
}
