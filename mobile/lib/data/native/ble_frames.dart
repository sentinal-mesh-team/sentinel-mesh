import 'dart:math' as math;
import 'dart:typed_data';

/// A bounded, ordered ATT-fragment envelope. Protobuf remains opaque to Dart.
abstract final class BleFrames {
  static const maxPacketBytes = 64 * 1024;
  static const minAttMtu = 23;
  static const maxAttMtu = 517;
  static const headerBytes = 10;
  static const magic = 0x53;
  static const version = 1;

  static Iterable<Uint8List> split(
    Uint8List packet, {
    int mtu = minAttMtu,
  }) sync* {
    if (packet.isEmpty || packet.length > maxPacketBytes) {
      throw RangeError.range(packet.length, 1, maxPacketBytes, 'packet.length');
    }
    if (mtu < minAttMtu) {
      throw RangeError.range(mtu, minAttMtu, maxAttMtu, 'mtu');
    }
    final payload = math.min(mtu, maxAttMtu) - 3 - headerBytes;
    for (var offset = 0; offset < packet.length; offset += payload) {
      final count = math.min(payload, packet.length - offset);
      final frame = Uint8List(headerBytes + count);
      final header = ByteData.sublistView(frame);
      frame[0] = magic;
      frame[1] = version;
      header.setUint32(2, packet.length);
      header.setUint32(6, offset);
      frame.setRange(headerBytes, frame.length, packet, offset);
      yield frame;
    }
  }
}

final class BleFrameAssembler {
  BleFrameAssembler({this.timeout = const Duration(seconds: 10)});

  final Duration timeout;
  Uint8List? _buffer;
  int _received = 0;
  DateTime? _deadline;

  void reset() {
    _buffer = null;
    _received = 0;
    _deadline = null;
  }

  Uint8List? accept(Uint8List fragment, {DateTime? now}) {
    final time = now ?? DateTime.now();
    if (_deadline != null && !time.isBefore(_deadline!)) reset();
    if (fragment.length <= BleFrames.headerBytes ||
        fragment[0] != BleFrames.magic ||
        fragment[1] != BleFrames.version) {
      reset();
      throw const FormatException('Invalid BLE fragment header');
    }
    final header = ByteData.sublistView(fragment);
    final total = header.getUint32(2);
    final offset = header.getUint32(6);
    final bytes = fragment.length - BleFrames.headerBytes;
    if (total == 0 ||
        total > BleFrames.maxPacketBytes ||
        offset > total ||
        bytes > total - offset) {
      reset();
      throw const FormatException('Invalid BLE fragment bounds');
    }
    if (offset == 0) {
      reset();
      _buffer = Uint8List(total);
      _deadline = time.add(timeout);
    }
    final buffer = _buffer;
    if (buffer == null || buffer.length != total || offset != _received) {
      reset();
      throw const FormatException('Missing or out-of-order BLE fragment');
    }
    buffer.setRange(offset, offset + bytes, fragment, BleFrames.headerBytes);
    _received += bytes;
    if (_received == total) {
      reset();
      return buffer;
    }
    return null;
  }
}
