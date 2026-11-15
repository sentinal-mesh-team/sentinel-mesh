import 'package:mobile/features/network/models/node.dart';

abstract interface class INetworkRepository {
  Future<List<NodeModel>> getNodes();
}
