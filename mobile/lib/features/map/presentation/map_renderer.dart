import '../../../presentation/material.dart';
import '../../../presentation/widgets.dart';
import '../../../domain/models/identity.dart';
import '../../../domain/models/location.dart';
import 'demo_map_canvas.dart';

/// UI rendering is a separate extension point from offline package storage.
/// A future tile renderer plugs in here without changing the map screen,
/// location repositories, sharing commands or historical-point navigation.
abstract interface class MapRenderer {
  Widget build(BuildContext context, MapScene scene);
}

final class MapScene {
  const MapScene({
    required this.source,
    required this.points,
    required this.now,
    required this.participant,
    required this.onSelect,
    this.ownPoint,
    this.center,
  });
  final MapSource source;
  final List<GeoPoint> points;
  final GeoPoint? ownPoint;
  final GeoPoint? center;
  final DateTime now;
  final Participant Function(NodeId) participant;
  final ValueChanged<GeoPoint> onSelect;
}

final class DemoMapRenderer implements MapRenderer {
  const DemoMapRenderer();
  @override
  Widget build(BuildContext context, MapScene scene) {
    if (scene.source.kind != MapSourceKind.demo) {
      return const EmptyState(
        icon: Icons.map_outlined,
        title: 'Формат карты не поддерживается',
        description:
            'Для этого пакета нужен совместимый картографический модуль.',
      );
    }
    return DemoMapCanvas(
      points: scene.points,
      now: scene.now,
      participant: scene.participant,
      onSelect: scene.onSelect,
      ownPoint: scene.ownPoint,
      center: scene.center,
    );
  }
}
