import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Single plain-file sink for device-side network diagnostics.
///
/// Records are appended to `network_diagnostics.log` next to the application
/// database (same directory, readable without root). When the file exceeds
/// 256 KiB it is rotated into exactly one `network_diagnostics.log.1`.
/// Records are written through one background chain, so a slow filesystem
/// never blocks BLE work, STOP or repository transitions; a file failure is
/// swallowed and never changes a network result. Records contain no payloads,
/// coordinates, keys or passwords.
final class NetworkDiagnostics {
  NetworkDiagnostics._();

  static File? _file;
  static int _size = 0;

  /// The mutable tail of the one write chain: every record is chained onto
  /// the latest tail, so records reach the file in log-call order.
  static Future<void> _writeChain = Future<void>.value();
  static const int _maxBytes = 256 * 1024;
  static const int _maxErrorChars = 400;

  /// Points the sink at the log file next to [databasePath]. Call once
  /// during startup with the application database path; without
  /// configuration every record is discarded.
  static void configure(String databasePath) {
    try {
      final file = File(
        p.join(p.dirname(databasePath), 'network_diagnostics.log'),
      );
      _file = file;
      _size = file.existsSync() ? file.lengthSync() : 0;
    } on Object {
      _file = null;
    }
  }

  /// Appends one record: `timestamp stage=… session=… link=… error=…`.
  static void log(
    String stage, {
    String? session,
    String? link,
    Object? error,
  }) {
    final file = _file;
    if (file == null) return;
    final buffer = StringBuffer(DateTime.now().toUtc().toIso8601String());
    buffer
      ..write(' stage=')
      ..write(stage);
    if (session != null) buffer.write(' session=$session');
    if (link != null) buffer.write(' link=${_clean(link)}');
    if (error != null) buffer.write(' error=${_clean(error)}');
    final next = _writeChain.then((_) => _append('${buffer.toString()}\n'));
    _writeChain = next;
    unawaited(next);
  }

  /// Test support: waits until every queued record reached the file.
  static Future<void> flush() => _writeChain;

  static Future<void> _append(String line) async {
    final file = _file;
    if (file == null) return;
    // The size limit counts actual UTF-8 bytes, not Dart string code units.
    final bytes = utf8.encode(line);
    try {
      // Rotate before the record would push the file past the limit, so
      // both the active file and the rotated one stay within 256 KiB.
      if (_size + bytes.length > _maxBytes) {
        await file.rename('${file.path}.1');
        _size = 0;
      }
      // Sequential async writes keep records in log-call order without
      // blocking the event loop with synchronous file I/O.
      await file.writeAsBytes(bytes, mode: FileMode.append, flush: false);
      _size += bytes.length;
    } on Object {
      // A diagnostics file failure must never change a network result.
    }
  }

  static String _clean(Object value) {
    final text = value.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.length > _maxErrorChars
        ? '${text.substring(0, _maxErrorChars)}…'
        : text;
  }
}
