import 'identity.dart';

/// Coarse lifecycle of the local mesh transport, owned by the repository.
/// `running` means the local transport (GATT/advertising/scan) is ready;
/// it does not say anything about reachable neighbours.
enum MeshLifecycle { unavailable, idle, starting, running, stopping, failed }

final class NetworkSnapshot {
  NetworkSnapshot({
    this.available = false,
    required this.enabled,
    required this.bluetoothEnabled,
    required List<Participant> discovered,
    this.lifecycle = MeshLifecycle.idle,
    this.lastError,
  }) : discovered = List.unmodifiable(discovered);
  final bool enabled;
  final bool available;
  final bool bluetoothEnabled;
  final MeshLifecycle lifecycle;

  /// Human-readable reason of the last failed lifecycle transition; null
  /// after a successful transition.
  final String? lastError;
  final List<Participant> discovered;
  bool get transportActive => available && enabled && bluetoothEnabled;
}
