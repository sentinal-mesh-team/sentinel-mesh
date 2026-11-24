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
    bridge.close();
    bridge.close();
    stdout.writeln('Host Dart FFI and SQLite smoke passed.');
  } finally {
    await directory.delete(recursive: true);
  }
}
