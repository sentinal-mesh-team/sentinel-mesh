import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/data/native/ble_frames.dart';

void main() {
  test('HELLO-like packet crosses minimum ATT MTU and reassembles', () {
    final packet = Uint8List.fromList(List.generate(120, (i) => i));
    final frames = BleFrames.split(packet).toList();
    expect(frames.length, greaterThan(1));
    expect(frames.every((frame) => frame.length <= 20), isTrue);
    final assembler = BleFrameAssembler();
    Uint8List? result;
    for (final frame in frames) {
      result = assembler.accept(frame);
    }
    expect(result, packet);
  });

  test('maximum packet, malformed order, oversized payload and timeout', () {
    final packet = Uint8List(BleFrames.maxPacketBytes);
    final frames = BleFrames.split(packet, mtu: 517).toList();
    final assembler = BleFrameAssembler(timeout: const Duration(seconds: 1));
    final start = DateTime.utc(2026);
    expect(assembler.accept(frames.first, now: start), isNull);
    expect(
      () => assembler.accept(frames[2], now: start),
      throwsFormatException,
    );
    expect(
      () => assembler.accept(frames[1], now: start),
      throwsFormatException,
    );
    expect(assembler.accept(frames.first, now: start), isNull);
    expect(
      () => assembler.accept(
        frames[1],
        now: start.add(const Duration(seconds: 1)),
      ),
      throwsFormatException,
    );
    expect(
      () => BleFrames.split(Uint8List(BleFrames.maxPacketBytes + 1)).toList(),
      throwsRangeError,
    );
    Uint8List? result;
    for (final frame in frames) {
      result = assembler.accept(frame, now: start);
    }
    expect(result, packet);
  });
}
