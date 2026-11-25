import '../../../domain/models/location_fix.dart';
import '../../../domain/models/offline_area.dart';
import '../../../domain/models/tracking.dart';
import '../../../presentation/material.dart';

/// Географическая сцена не зависит от конкретного картографического пакета.
final class MapScene {
  const MapScene({
    required this.ownPoint,
    required this.participants,
    this.selection,
    this.firstCorner,
    this.onTap,
    this.onParticipantTap,
  });
  final LocationFix? ownPoint;
  final List<TrackedParticipant> participants;
  final GeoBounds? selection;
  final (double, double)? firstCorner;
  final void Function(double latitude, double longitude)? onTap;
  final ValueChanged<TrackedParticipant>? onParticipantTap;
}

abstract interface class MapRenderer {
  Widget build(BuildContext context, MapScene scene);
}
