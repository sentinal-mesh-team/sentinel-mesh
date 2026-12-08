import 'app/sentinel_app.dart';
import 'app/app_dependencies.dart';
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
      _NativeCoreLifetime(
        bridge: bridge,
        dependencies: dependencies,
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

class _NativeCoreLifetime extends StatefulWidget {
  const _NativeCoreLifetime({
    required this.bridge,
    required this.dependencies,
    required this.child,
  });
  final GoBridge bridge;
  final AppDependencies dependencies;
  final Widget child;
  @override
  State<_NativeCoreLifetime> createState() => _NativeCoreLifetimeState();
}

class _NativeCoreLifetimeState extends State<_NativeCoreLifetime> {
  @override
  void dispose() {
    widget.dependencies.dispose().then((_) => widget.bridge.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
