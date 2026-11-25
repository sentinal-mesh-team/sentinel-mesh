import 'dart:io';

import 'package:mobile/core/go_bridge.dart';

Future<void> main() async {
  final directory = await Directory.systemTemp.createTemp('sentinel-ffi-');
  try {
    final path = '${directory.path}/sentinel.db';
    final bridge = GoBridge();
    bridge.initialize(path);
    if (!await File(path).exists()) {
      throw StateError('Go Core did not create the SQLite file');
    }
    final original = bridge.getLocalProfile();
    if (original.id.length != 64 || original.name.isEmpty) {
      throw StateError('Invalid profile over FFI: $original');
    }
    bridge.updateLocalName('Host FFI test');
    try {
      bridge.updateLocalName('   ');
      throw StateError('Invalid name was accepted over FFI');
    } on StateError catch (error) {
      if (!error.toString().contains('UpdateLocalName failed: 3')) rethrow;
    }
    final updated = bridge.getLocalProfile();
    if (updated.id != original.id || updated.name != 'Host FFI test') {
      throw StateError('FFI update failed: $updated');
    }
    bridge.close();
    final reopenedBridge = GoBridge();
    reopenedBridge.initialize(path);
    final reopened = reopenedBridge.getLocalProfile();
    if (reopened.id != original.id || reopened.name != updated.name) {
      throw StateError('FFI profile did not persist: $reopened');
    }
    reopenedBridge.close();
    stdout.writeln('Host Dart FFI and SQLite smoke passed.');
  } finally {
    await directory.delete(recursive: true);
  }
}
