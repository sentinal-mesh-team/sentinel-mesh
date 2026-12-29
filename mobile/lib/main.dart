import 'app/sentinel_app.dart';
import 'app/app_dependencies.dart';
import 'app/native_core_lifetime.dart';
import 'app/static_mesh_configuration.dart';
import 'presentation/material.dart';
import 'core/database_path_provider.dart';
import 'core/chat_bridge.dart';
import 'core/go_bridge.dart';
import 'data/native/go_chat_repository.dart';
import 'data/native/go_local_profile_repository.dart';
import 'data/native/aurora_location_provider.dart';
import 'data/native/aurora_network_repository.dart';
import 'data/native/network_diagnostics.dart';
import 'dart:io';

export 'app/sentinel_app.dart' show MyApp;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const nativeCore = bool.fromEnvironment('SENTINEL_NATIVE_CORE');
  const staticRoutes = String.fromEnvironment('SENTINEL_STATIC_ROUTES');
  if (!nativeCore) {
    if (staticRoutes.isNotEmpty) {
      runApp(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Статическая конфигурация сети задана '
                  '(SENTINEL_STATIC_ROUTES), но нативное ядро не подключено: '
                  'запустите приложение с SENTINEL_NATIVE_CORE=true.',
                ),
              ),
            ),
          ),
        ),
      );
      return;
    }
    runApp(const MyApp());
    return;
  }
  GoBridge? bridge;
  try {
    final databasePath = await DatabasePathProvider().getDatabasePath();
    bridge = GoBridge();
    bridge.initialize(databasePath);
    // The bounded diagnostics file lives next to the application database;
    // without this call every record is discarded.
    NetworkDiagnostics.configure(databasePath);
    // Статическая конфигурация применяется до создания сетевого Repository:
    // ошибка не должна оставлять открытый bridge или запущенный polling.
    if (staticRoutes.isNotEmpty && Platform.operatingSystem != 'aurora') {
      throw StateError(
        'платформа не подключает production-транспорт сети, '
        'статическая конфигурация доступна только на Aurora',
      );
    }
    applyStaticMeshConfiguration(
      network: bridge.network,
      configuration: staticRoutes,
    );
    final network = Platform.operatingSystem == 'aurora'
        ? AuroraNetworkRepository(bridge)
        : null;
    // Chat reads and stores through the same open database even while the
    // mesh engine is stopped, so it follows the native core, not the radio.
    final chat = GoChatRepository(ChatBridge(bridge.library));
    final dependencies = AppDependencies.production(
      location: Platform.operatingSystem == 'aurora'
          ? AuroraLocationProvider()
          : null,
      network: network,
      chat: chat,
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
    if (bridge != null) {
      try {
        bridge.close();
      } catch (closeError) {
        debugPrint('Не удалось закрыть Go Core после ошибки: $closeError');
      }
    }
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Не удалось запустить нативное ядро: $error'),
            ),
          ),
        ),
      ),
    );
  }
}
