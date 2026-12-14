import 'dart:async';
import 'dart:convert';

import 'network_ffi_models.dart';

/// Narrow seam between the Repository and the Go FFI bridge. The production
/// implementation is [NetworkBridge]; tests substitute their own queue so the
/// repository lifecycle is verified without a native library.
abstract interface class NetworkClient {
  NetworkEngineState get state;

  void initialize();

  int start();

  void stop();

  void emit(int session, TransportEvent event);

  void complete(TransportCommand command, {String? error});

  List<DirectNeighbor> neighbors();

  NetworkError? lastError();

  Stream<TransportCommand> watchCommands({
    Duration interval = const Duration(milliseconds: 50),
  });

  void stopPolling();
}

/// Injectable time so lifecycle budgets are testable without real waits.
abstract interface class NetworkClock {
  DateTime now();

  Timer timer(Duration duration, void Function() callback);

  Timer periodic(Duration duration, void Function() callback);
}

final class SystemNetworkClock implements NetworkClock {
  const SystemNetworkClock();

  @override
  DateTime now() => DateTime.now();

  @override
  Timer timer(Duration duration, void Function() callback) =>
      Timer(duration, callback);

  @override
  Timer periodic(Duration duration, void Function() callback) =>
      Timer.periodic(duration, (_) => callback());
}

/// The C ABI accepts failure texts of at most 512 bytes of valid UTF-8
/// without NUL ([NetworkFfiException] otherwise rejects them).
const abiMaxErrorBytes = 512;

/// Normalizes a failure for the C ABI: drops NUL bytes, trims to
/// [abiMaxErrorBytes] without splitting a multi-byte character, and keeps a
/// non-empty failure non-empty so a crash is never reported as success.
String? normalizeAbiError(Object? failure) {
  if (failure == null) return null;
  final text = failure.toString();
  if (text.isEmpty) return null;
  final bytes = utf8.encode(text).where((byte) => byte != 0x00).toList();
  if (bytes.isEmpty) return 'failure without text';
  if (bytes.length <= abiMaxErrorBytes) return utf8.decode(bytes);
  var end = abiMaxErrorBytes;
  // Walk back to the leading byte of a multi-byte sequence; if the character
  // does not fit inside the budget, cut it off entirely.
  for (var lead = 1; lead <= 4; lead++) {
    final byte = bytes[end - lead];
    if (byte & 0x80 == 0x00) break;
    final encodedLength = switch (byte) {
      >= 0xF0 => 4,
      >= 0xE0 => 3,
      >= 0xC0 => 2,
      _ => 0,
    };
    if (encodedLength == 0) continue;
    if (end - lead + encodedLength > abiMaxErrorBytes) end -= lead;
    break;
  }
  return utf8.decode(bytes.sublist(0, end));
}
