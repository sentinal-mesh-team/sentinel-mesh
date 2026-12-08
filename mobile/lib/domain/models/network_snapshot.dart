import 'identity.dart';

final class NetworkSnapshot {
  NetworkSnapshot({
    this.available = false,
    required this.enabled,
    required this.bluetoothEnabled,
    required List<Participant> discovered,
  }) : discovered = List.unmodifiable(discovered);
  final bool enabled;
  final bool available;
  final bool bluetoothEnabled;
  final List<Participant> discovered;
  bool get transportActive => available && enabled && bluetoothEnabled;
}
