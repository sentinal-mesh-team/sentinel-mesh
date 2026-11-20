import 'identity.dart';

enum RadioStatus { ready, permissionDenied, bluetoothOff, unsupported }

final class MeshState {
  MeshState({
    required this.enabled,
    required this.radio,
    required this.notificationsAllowed,
    required List<Participant> participants,
  }) : participants = List.unmodifiable(participants);
  final bool enabled;
  final RadioStatus radio;
  final bool notificationsAllowed;
  final List<Participant> participants;
  bool get running => enabled && radio == RadioStatus.ready;
  List<Participant> get neighbors => running
      ? participants
            .where((p) => p.reachability == Reachability.direct)
            .toList()
      : const [];
}
