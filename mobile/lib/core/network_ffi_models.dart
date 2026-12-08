import 'dart:convert';
import 'dart:typed_data';

enum NetworkEngineState { uninitialized, initialized, running, stopped }

enum TransportEventType { connected, disconnected, received, sendFailed }

enum TransportCommandType { start, stop, send }

final class ConnectionId {
  ConnectionId(this.value) {
    final bytes = utf8.encode(value);
    if (value.isEmpty || bytes.length > 128 || value.contains('\x00')) {
      throw ArgumentError.value(value, 'value', 'Invalid connection ID');
    }
  }

  final String value;

  @override
  String toString() => value;
}

final class TransportEvent {
  const TransportEvent(this.type, this.connection, {this.data, this.error});

  final TransportEventType type;
  final ConnectionId connection;
  final Uint8List? data;
  final String? error;
}

final class TransportCommand {
  const TransportCommand({
    required this.type,
    required this.session,
    required this.id,
    this.connection,
    this.data,
  });

  final TransportCommandType type;
  final int session;
  final int id;
  final ConnectionId? connection;
  final Uint8List? data;
}

final class DirectNeighbor {
  const DirectNeighbor({
    required this.nodeId,
    required this.name,
    required this.connection,
    required this.lastSeen,
  });

  final String nodeId;
  final String name;
  final ConnectionId connection;
  final DateTime lastSeen;
}

final class NetworkError {
  const NetworkError(this.message);
  final String message;
}

final class NetworkFfiException implements Exception {
  const NetworkFfiException(this.operation, this.code);
  final String operation;
  final int code;

  @override
  String toString() => 'Network FFI $operation failed: $code';
}
