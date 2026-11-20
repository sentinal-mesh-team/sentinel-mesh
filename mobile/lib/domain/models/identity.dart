/// Wire identity: the Go core uses a 32-byte NodeID (64 hex characters).
final class NodeId {
  NodeId(String value) : value = value.trim().toLowerCase() {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(this.value)) {
      throw const FormatException(
        'NodeID должен содержать 64 символа 0–9, a–f',
      );
    }
  }

  final String value;
  String get short => '${value.substring(0, 4)}…${value.substring(60)}';
  @override
  bool operator ==(Object other) => other is NodeId && value == other.value;
  @override
  int get hashCode => value.hashCode;
  @override
  String toString() => value;
}

enum Reachability { direct, mesh, stale, unknown }

final class Participant {
  const Participant({required this.id, this.name, required this.reachability});
  final NodeId id;
  final String? name;
  final Reachability reachability;
  String get title => name ?? 'Узел ${id.short}';
  String get initial => name?.substring(0, 1) ?? 'У';
}
