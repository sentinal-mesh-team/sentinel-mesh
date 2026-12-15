import 'dart:async';
import 'package:matcher/expect.dart' hide expect, expectLater;
import 'shim.dart';

Future<void> main() async {
  test('repro throwsStateError', () async {
    Future<void> failing() async {
      throw StateError('x');
    }

    await expectLater(failing(), throwsStateError);
  });
  test('repro throwsA isA', () async {
    Future<void> failing() async {
      throw TimeoutException('t');
    }

    await expectLater(failing(), throwsA(isA<TimeoutException>()));
  });
  test('repro contains hasLength', () {
    expect(['a'], contains('a'));
    expect(<String>[], hasLength(0));
    expect('abc', contains('b'));
    expect(0, lessThan(1));
    expect(true, isTrue);
  });
  register();
  await runAll();
}
