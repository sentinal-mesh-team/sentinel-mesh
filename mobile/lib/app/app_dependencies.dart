import '../data/demo/demo_mvp_repositories.dart';
import '../domain/repositories/network_repository.dart';
import '../domain/repositories/offline_maps_repository.dart';
import '../domain/repositories/settings_repository.dart';
import '../domain/repositories/tracking_repository.dart';
import '../features/map/presentation/flutter_map_renderer.dart';
import '../features/map/presentation/map_renderer.dart';

/// Единственная точка выбора реализаций. Для нативных адаптеров меняется только она.
final class AppDependencies {
  AppDependencies({
    required this.tracking,
    required this.network,
    required this.offlineMaps,
    required this.settings,
    required this.mapRenderer,
    Future<void> Function()? dispose,
  }) : _dispose = dispose;

  factory AppDependencies.demo() {
    final tracking = DemoTrackingRepository(DateTime.now());
    final network = DemoNetworkRepository(
      tracking.snapshot.participants.map((entry) => entry.participant).toList(),
    );
    final offlineMaps = DemoOfflineMapsRepository();
    final settings = DemoSettingsRepository();
    return AppDependencies(
      tracking: tracking,
      network: network,
      offlineMaps: offlineMaps,
      settings: settings,
      mapRenderer: const FlutterMapRenderer(),
      dispose: () async {
        await network.dispose();
        await offlineMaps.dispose();
        await settings.dispose();
      },
    );
  }

  final TrackingRepository tracking;
  final NetworkRepository network;
  final OfflineMapsRepository offlineMaps;
  final SettingsRepository settings;
  final MapRenderer mapRenderer;
  final Future<void> Function()? _dispose;
  Future<void> dispose() async => _dispose?.call();
}
