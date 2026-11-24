import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class DatabasePathProvider {
  Future<String> getDatabasePath() async {
    final directory = await getApplicationSupportDirectory();

    return p.join(directory.path, 'sentinel_mesh.db');
  }
}
