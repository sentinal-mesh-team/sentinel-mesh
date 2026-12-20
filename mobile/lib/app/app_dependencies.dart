import '../data/production_repositories.dart';
import '../domain/repositories/chat_repository.dart';
import '../domain/repositories/location_provider.dart';
import '../domain/repositories/network_repository.dart';
import '../domain/repositories/offline_maps_repository.dart';
import '../domain/repositories/settings_repository.dart';
import '../domain/repositories/tracking_repository.dart';
import '../features/map/presentation/flutter_map_renderer.dart';
import '../features/map/presentation/map_renderer.dart';

/// A dispose step failed; the other release steps still ran and every error
/// stays observable here.
final class DisposeErrors implements Exception {
  DisposeErrors(this.errors);

  final List<Object> errors;

  @override
  String toString() =>
      'Освобождение зависимостей завершилось с ошибками: '
      '${errors.join('; ')}';
}

/// Единственная точка выбора реализаций. Для нативных адаптеров меняется только она.
final class AppDependencies {
  AppDependencies({
    required this.tracking,
    required this.location,
    required this.network,
    required this.offlineMaps,
    required this.settings,
    required this.mapRenderer,
    ChatRepository? chat,
    Future<void> Function()? dispose,
  }) : chat = chat ?? UnavailableChatRepository(),
       _dispose = dispose;

  factory AppDependencies.production({
    LocationProvider? location,
    NetworkRepository? network,
    ChatRepository? chat,
    Future<void> Function()? disposeNetwork,
    String? localTileDirectory,
  }) {
    final selectedLocation = location ?? UnavailableLocationProvider();
    final settings = SessionSettingsRepository();
    return AppDependencies(
      tracking: EmptyTrackingRepository(),
      location: selectedLocation,
      network: network ?? UnavailableNetworkRepository(),
      chat: chat ?? UnavailableChatRepository(),
      offlineMaps: UnavailableOfflineMapsRepository(),
      settings: settings,
      mapRenderer: FlutterMapRenderer(localTileDirectory: localTileDirectory),
      dispose: () async {
        final errors = <Object>[];
        // One failing step must not skip the remaining release work.
        try {
          await selectedLocation.stop();
        } catch (error) {
          errors.add(error);
        }
        try {
          await disposeNetwork?.call();
        } catch (error) {
          errors.add(error);
        }
        try {
          await settings.dispose();
        } catch (error) {
          errors.add(error);
        }
        if (errors.isNotEmpty) throw DisposeErrors(errors);
      },
    );
  }

  final TrackingRepository tracking;
  final LocationProvider location;
  final NetworkRepository network;
  final ChatRepository chat;
  final OfflineMapsRepository offlineMaps;
  final SettingsRepository settings;
  final MapRenderer mapRenderer;
  final Future<void> Function()? _dispose;
  Future<void> dispose() async => _dispose?.call();
}
