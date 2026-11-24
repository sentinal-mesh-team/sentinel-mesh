import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models/app_settings.dart';
import '../domain/models/network_snapshot.dart';
import '../domain/models/offline_area.dart';
import '../domain/models/tracking.dart';
import '../domain/repositories/network_repository.dart';
import '../domain/repositories/offline_maps_repository.dart';
import '../domain/repositories/settings_repository.dart';
import '../domain/repositories/tracking_repository.dart';
import '../features/map/presentation/map_renderer.dart';
import 'app_dependencies.dart';

final appDependenciesProvider = Provider<AppDependencies>((ref) {
  final dependencies = AppDependencies.demo();
  ref.onDispose(() => dependencies.dispose());
  return dependencies;
});

final trackingRepositoryProvider = Provider<TrackingRepository>(
  (ref) => ref.watch(appDependenciesProvider).tracking,
);
final networkRepositoryProvider = Provider<NetworkRepository>(
  (ref) => ref.watch(appDependenciesProvider).network,
);
final offlineMapsRepositoryProvider = Provider<OfflineMapsRepository>(
  (ref) => ref.watch(appDependenciesProvider).offlineMaps,
);
final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => ref.watch(appDependenciesProvider).settings,
);
final mapRendererProvider = Provider<MapRenderer>(
  (ref) => ref.watch(appDependenciesProvider).mapRenderer,
);

final trackingProvider = StreamProvider<TrackingSnapshot>(
  (ref) => ref.watch(trackingRepositoryProvider).watch(),
);
final networkProvider = StreamProvider<NetworkSnapshot>(
  (ref) => ref.watch(networkRepositoryProvider).watch(),
);
final offlineMapsProvider = StreamProvider<OfflineMapsSnapshot>(
  (ref) => ref.watch(offlineMapsRepositoryProvider).watch(),
);
final settingsProvider = StreamProvider<AppSettings>(
  (ref) => ref.watch(settingsRepositoryProvider).watch(),
);
