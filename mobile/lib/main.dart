import 'app/sentinel_app.dart';
import 'app/app_dependencies.dart';
import 'app/native_core_lifetime.dart';
import 'presentation/material.dart';
import 'core/database_path_provider.dart';
import 'core/go_bridge.dart';
import 'data/native/go_local_profile_repository.dart';
import 'data/native/aurora_location_provider.dart';
import 'data/native/aurora_network_repository.dart';
import 'dart:io';

export 'app/sentinel_app.dart' show MyApp;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const nativeCore = bool.fromEnvironment('SENTINEL_NATIVE_CORE');
  if (!nativeCore) {
    runApp(const MyApp());
    return;
  }
  try {
    final databasePath = await DatabasePathProvider().getDatabasePath();
    final bridge = GoBridge();
    bridge.initialize(databasePath);
    final network = Platform.operatingSystem == 'aurora'
        ? AuroraNetworkRepository(bridge)
        : null;
    final dependencies = AppDependencies.production(
      location: Platform.operatingSystem == 'aurora'
          ? AuroraLocationProvider()
          : null,
      network: network,
      disposeNetwork: network?.dispose,
    );
    runApp(
      NativeCoreLifetime(
        dependencies: dependencies.dispose,
        closeBridge: bridge.close,
        onDisposeError: (error) {
          debugPrint('Native core dispose failed: $error');
        },
        child: MyApp(
          dependencies: dependencies,
          localProfileRepository: GoLocalProfileRepository(bridge),
        ),
      ),
    );
  } catch (error) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Не удалось открыть локальный профиль: $error'),
            ),
          ),
        ),
      ),
    );
  }
}
