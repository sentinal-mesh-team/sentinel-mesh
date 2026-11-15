import 'package:mobile/features/network/data/inetwork_repository.dart';
import 'package:mobile/features/network/models/node.dart';

class MockNetworkRepository implements INetworkRepository {
  Future<List<NodeModel>> getNodes() async {
    await Future.delayed(const Duration(seconds: 1));

    return [
      NodeModel(
        title: "Иваныч",
        isOnline: true,
        lastTimeOnline: DateTime.now(),
      ),
      NodeModel(
        title: 'Петрович',
        isOnline: false,
        lastTimeOnline: DateTime.now(),
      ),
      NodeModel(
        title: 'Михалыч',
        isOnline: false,
        lastTimeOnline: DateTime.now(),
      ),
    ];
  }
}
