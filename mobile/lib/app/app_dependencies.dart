import 'dart:async';
import '../presentation/material.dart';
import '../application/chats_controller.dart';
import '../application/map_controller.dart';
import '../application/mesh_controller.dart';
import '../data/demo/demo_repositories.dart';
import '../domain/repositories/notification_gateway.dart';
import '../features/map/presentation/map_renderer.dart';

/// Only this composition root knows which implementations are demo adapters.
final class AppDependencies {
  AppDependencies({
    required this.chats,
    required this.mesh,
    required this.map,
    required this.notifications,
    this.mapRenderer = const DemoMapRenderer(),
    this.preview,
    Future<void> Function()? onDispose,
  }) : _onDispose = onDispose;

  factory AppDependencies.demo({DateTime Function()? clock}) {
    final now = clock ?? DateTime.now;
    final chatRepo = DemoChatRepository(now());
    final meshRepo = DemoMeshRepository();
    final locationRepo = DemoLocationRepository(now);
    final mapRepo = DemoMapRepository();
    final notifications = DemoNotificationGateway(meshRepo);
    return AppDependencies(
      chats: ChatsController(chatRepo, now),
      mesh: MeshController(meshRepo, locationRepo),
      map: MapController(locationRepo, mapRepo, chatRepo, meshRepo, now),
      notifications: notifications,
      preview: PreviewControls(chatRepo, meshRepo, locationRepo, mapRepo),
      onDispose: () async {
        await chatRepo.dispose();
        await meshRepo.dispose();
        await locationRepo.dispose();
        await mapRepo.dispose();
      },
    );
  }
  final ChatsController chats;
  final MeshController mesh;
  final MapController map;
  final NotificationGateway notifications;
  final MapRenderer mapRenderer;
  final PreviewControls? preview;
  final Future<void> Function()? _onDispose;
  final themeMode = ValueNotifier(ThemeMode.system);
  Future<void> dispose() async {
    chats.dispose();
    mesh.dispose();
    map.dispose();
    themeMode.dispose();
    await notifications.dispose();
    await _onDispose?.call();
  }
}

final class PreviewControls {
  const PreviewControls(this.chats, this.mesh, this.location, this.map);
  final DemoChatRepository chats;
  final DemoMeshRepository mesh;
  final DemoLocationRepository location;
  final DemoMapRepository map;
}

class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.services, required super.child});
  final AppDependencies services;
  static AppDependencies of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.services;
  @override
  bool updateShouldNotify(AppScope oldWidget) => services != oldWidget.services;
}
