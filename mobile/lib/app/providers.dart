import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/native/aurora_location_provider.dart';
import '../domain/models/app_settings.dart';
import '../domain/models/chat_conversation.dart';
import '../domain/models/chat_message.dart';
import '../domain/models/local_profile.dart';
import '../domain/models/location_fix.dart';
import '../domain/models/network_snapshot.dart';
import '../domain/models/offline_area.dart';
import '../domain/models/tracking.dart';
import '../domain/repositories/chat_repository.dart';
import '../domain/repositories/location_provider.dart';
import '../domain/repositories/local_profile_repository.dart';
import '../domain/repositories/network_repository.dart';
import '../domain/repositories/offline_maps_repository.dart';
import '../domain/repositories/settings_repository.dart';
import '../domain/repositories/tracking_repository.dart';
import '../features/map/presentation/map_renderer.dart';
import 'app_dependencies.dart';

final appDependenciesProvider = Provider<AppDependencies>((ref) {
  final dependencies = AppDependencies.production(
    location: Platform.operatingSystem == 'aurora'
        ? AuroraLocationProvider()
        : null,
  );
  ref.onDispose(() => dependencies.dispose());
  return dependencies;
});

final localProfileRepositoryProvider = Provider<LocalProfileRepository?>(
  (ref) => null,
);

final localProfileProvider = FutureProvider<LocalProfile?>((ref) async {
  final repository = ref.watch(localProfileRepositoryProvider);
  if (repository == null) return null;
  return await repository.get();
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
final chatRepositoryProvider = Provider<ChatRepository>(
  (ref) => ref.watch(appDependenciesProvider).chat,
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
final locationProvider = Provider<LocationProvider>(
  (ref) => ref.watch(appDependenciesProvider).location,
);
final currentLocationProvider = FutureProvider<LocationFix>((ref) async {
  final settings = await ref.watch(settingsProvider.future);
  if (!settings.locationEnabled) {
    throw const LocationException(LocationFailure.disabledInApp);
  }
  final location = ref.watch(locationProvider);
  if (!await location.isAvailable()) {
    throw const LocationException(LocationFailure.disabled);
  }
  var access = await location.checkPermission();
  if (access == LocationAccess.denied) {
    access = await location.requestPermission();
  }
  switch (access) {
    case LocationAccess.granted:
      return location.getCurrentPosition();
    case LocationAccess.denied:
      throw const LocationException(LocationFailure.denied);
    case LocationAccess.deniedForever:
      throw const LocationException(LocationFailure.deniedForever);
  }
}, retry: (_, _) => null);
final networkProvider = StreamProvider<NetworkSnapshot>(
  (ref) => ref.watch(networkRepositoryProvider).watch(),
);

/// Snapshot of one open dialogue, refreshed with a bounded poll while the
/// screen listens. The provider is scoped to the dialogue screen: leaving
/// it closes the subscription and stops the poll before GoBridge shutdown.
final chatDialogProvider = StreamProvider.autoDispose
    .family<List<ChatMessage>, String>((ref, peerNodeId) {
      final repository = ref.watch(chatRepositoryProvider);
      late final StreamController<List<ChatMessage>> controller;
      Timer? timer;

      Future<void> poll() async {
        try {
          final page = await repository.history(peerNodeId, limit: 50);
          // A history result held across the screen close must not surface.
          if (controller.isClosed) return;
          controller.add(page.messages);
        } on Object catch (error, stack) {
          if (controller.isClosed) return;
          controller.addError(error, stack);
        }
      }

      ref.onDispose(() {
        timer?.cancel();
        unawaited(controller.close());
      });
      controller = StreamController<List<ChatMessage>>(
        onListen: () {
          unawaited(poll());
          timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
            unawaited(poll());
          });
        },
      );
      return controller.stream;
    });

/// Saved dialogues, including offline participants; merged with the live
/// neighbours on the screen, not in the storage layer. The list refreshes
/// on a bounded poll while the network screen listens: a dialogue received
/// without opening the chat appears without any application restart.
final savedChatConversationsProvider =
    StreamProvider.autoDispose<List<ChatConversation>>((ref) {
      final repository = ref.watch(chatRepositoryProvider);
      late final StreamController<List<ChatConversation>> controller;
      Timer? timer;

      Future<void> poll() async {
        try {
          final page = await repository.conversations(limit: 50);
          // A held result across the screen close must not surface.
          if (controller.isClosed) return;
          controller.add(page.conversations);
        } on Object catch (error, stack) {
          if (controller.isClosed) return;
          controller.addError(error, stack);
        }
      }

      ref.onDispose(() {
        timer?.cancel();
        unawaited(controller.close());
      });
      controller = StreamController<List<ChatConversation>>(
        onListen: () {
          unawaited(poll());
          timer = Timer.periodic(const Duration(milliseconds: 1000), (_) {
            unawaited(poll());
          });
        },
      );
      return controller.stream;
    });
final offlineMapsProvider = StreamProvider<OfflineMapsSnapshot>(
  (ref) => ref.watch(offlineMapsRepositoryProvider).watch(),
);
final settingsProvider = StreamProvider<AppSettings>(
  (ref) => ref.watch(settingsRepositoryProvider).watch(),
);
