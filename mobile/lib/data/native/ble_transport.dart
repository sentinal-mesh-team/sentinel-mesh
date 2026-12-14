import 'dart:async';
import 'dart:typed_data';

import '../../core/network_ffi_models.dart';

/// Immutable context of one Repository start. Transport events are tied to
/// the launch that created them, not to whatever session is current when the
/// event is delivered, so a late event of a stopped launch can never reach a
/// newer session.
final class TransportLaunch {
  TransportLaunch({required this.session});

  final int session;

  /// Cleared by the Repository when this generation loses its right to emit.
  bool active = true;
}

typedef BleEventSink =
    void Function(TransportLaunch launch, TransportEvent event);

/// Platform radio boundary owned by the transport implementation. Tests
/// substitute this interface to hang, delay and complete operations; the
/// production implementation keeps the real BlueZ D-Bus link.
abstract interface class BleTransport {
  Future<bool> isPowered();

  Future<void> setPowered(bool value);

  /// Permanently forbids further power probes: a late poll answer after the
  /// repository was disposed must not open a new D-Bus bus.
  void prohibitProbe();

  Future<void> start(TransportLaunch launch);

  /// Idempotent and safe to call while [start] or send work is still in
  /// flight. Concurrent callers await one cleanup; sequential callers trigger
  /// a fresh attempt. Throws when the cleanup itself failed so an
  /// unconfirmed release is never reported as success.
  Future<void> stop();

  /// Sends one packet within [budget] — the remaining share of the
  /// repository's absolute send deadline; null means the full default.
  Future<void> send(
    ConnectionId connection,
    Uint8List packet, {
    Duration? budget,
  });

  /// Human-readable causes of failed connect attempts, without any command
  /// result or synthetic SendFailed of an unknown link.
  List<String> get diagnostics;
}
