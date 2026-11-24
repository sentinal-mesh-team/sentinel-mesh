import 'identity.dart';

final class NetworkSnapshot {
  NetworkSnapshot({
    required this.enabled,
    required this.bluetoothEnabled,
    required List<Participant> discovered,
  }) : discovered = List.unmodifiable(discovered);
  final bool enabled;
  final bool bluetoothEnabled;
  final List<Participant> discovered;
  bool get connected => enabled && bluetoothEnabled;
}
