import 'identity.dart';
import 'location.dart';

/// Снимок координат. Время измерения точки сохраняется отдельно от получения.
final class TrackingSnapshot {
  TrackingSnapshot({
    required this.ownPoint,
    required List<TrackedParticipant> participants,
  }) : participants = List.unmodifiable(participants);

  final GeoPoint? ownPoint;
  final List<TrackedParticipant> participants;
}

final class TrackedParticipant {
  const TrackedParticipant(this.participant, this.point);
  final Participant participant;
  final GeoPoint point;
}
