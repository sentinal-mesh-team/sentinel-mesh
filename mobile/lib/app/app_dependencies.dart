import '../data/production_repositories.dart';
import '../domain/repositories/location_provider.dart';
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
    required this.location,
    required this.network,
    required this.offlineMaps,
    required this.settings,
    required this.mapRenderer,
    Future<void> Function()? dispose,
  }) : _dispose = dispose;

  factory AppDependencies.production({
    LocationProvider? location,
    NetworkRepository? network,
    Future<void> Function()? disposeNetwork,
  }) {
    final selectedLocation = location ?? UnavailableLocationProvider();
    final settings = SessionSettingsRepository();
    return AppDependencies(
      tracking: EmptyTrackingRepository(),
      location: selectedLocation,
      network: network ?? UnavailableNetworkRepository(),
      offlineMaps: UnavailableOfflineMapsRepository(),
      settings: settings,
      mapRenderer: const FlutterMapRenderer(),
      dispose: () async {
        await selectedLocation.stop();
        await disposeNetwork?.call();
        await settings.dispose();
      },
    );
  }

  final TrackingRepository tracking;
  final LocationProvider location;
  final NetworkRepository network;
  final OfflineMapsRepository offlineMaps;
  final SettingsRepository settings;
  final MapRenderer mapRenderer;
  final Future<void> Function()? _dispose;
  Future<void> dispose() async => _dispose?.call();
}
