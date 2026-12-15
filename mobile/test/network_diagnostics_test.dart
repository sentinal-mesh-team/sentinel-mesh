import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/data/native/network_diagnostics.dart';

void main() {
  late Directory tempDir;
  late File logFile;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('sentinel-diag-test');
    logFile = File('${tempDir.path}/network_diagnostics.log');
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  test('records are appended in log-call order with timestamps', () async {
    NetworkDiagnostics.configure(logFile.path);
    NetworkDiagnostics.log('start.power', session: '1', error: 'опрос радиo');
    NetworkDiagnostics.log('central.startnotify.ok', link: '/dev_1');
    await NetworkDiagnostics.flush();

    final lines = logFile.readAsStringSync().trim().split('\n');
    expect(lines, hasLength(2));
    expect(lines[0], contains('stage=start.power'));
    expect(lines[0], contains('session=1'));
    expect(lines[0], contains('error=опрос радиo'));
    expect(lines[1], contains('stage=central.startnotify.ok'));
    expect(lines[1], contains('link=/dev_1'));
    expect(lines[0], matches(RegExp(r'^\d{4}-\d{2}-\d{2}T')));
  });

  test('rotation counts actual UTF-8 bytes, not string code units', () async {
    // One cyrillic record of 27 characters occupies 54 UTF-8 bytes.
    // With byte-accurate accounting the NEXT record crosses the 256 KiB
    // limit and rotates; code-unit accounting would stay under it.
    logFile.writeAsStringSync('a' * (256 * 1024 - 100));
    NetworkDiagnostics.configure(logFile.path);
    NetworkDiagnostics.log('ж' * 27);
    NetworkDiagnostics.log('b');
    await NetworkDiagnostics.flush();

    final rotated = File('${logFile.path}.1');
    expect(
      rotated.existsSync(),
      isTrue,
      reason: 'the byte-accurate size must trigger rotation',
    );
    expect(rotated.lengthSync(), greaterThan(256 * 1024 - 100));
    expect(
      rotated.lengthSync(),
      lessThanOrEqualTo(256 * 1024),
      reason: 'ротированный файл обязан оставаться в пределах 256 КиБ',
    );
    expect(
      logFile.lengthSync(),
      lessThanOrEqualTo(256 * 1024),
      reason: 'активный файл не превышает лимит до ротации',
    );
    expect(rotated.readAsStringSync(), contains('ж' * 27));
    final fresh = logFile.readAsStringSync();
    expect(fresh, contains('stage=b'));
    expect(fresh, isNot(contains('ж')));
  });

  test('records to a failing file path never propagate the error', () async {
    // A directory at the log path makes every append fail; logging must
    // stay silent and never change the caller's result.
    final blocking = Directory('${tempDir.path}/network_diagnostics.log');
    blocking.createSync();
    NetworkDiagnostics.configure(blocking.path);
    NetworkDiagnostics.log('swallowed');
    NetworkDiagnostics.log('also-swallowed', error: StateError('x'));
    await NetworkDiagnostics.flush();
    expect(blocking.listSync(), isEmpty, reason: 'nothing was written');
  });

  test('without a configured file every record is discarded', () async {
    NetworkDiagnostics.configure('${tempDir.path}/missing-dir/log.log');
    NetworkDiagnostics.log('discarded');
    await NetworkDiagnostics.flush();
    expect(tempDir.listSync(), isEmpty);
  });
}
