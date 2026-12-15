import 'dart:async';
import 'dart:io';

import 'package:matcher/matcher.dart';
import 'package:matcher/src/expect/async_matcher.dart';

typedef Body = FutureOr<void> Function();
final List<Body> _setups = <Body>[];
final List<(String, Body)> _tests = <(String, Body)>[];
final List<Body> _teardowns = <Body>[];

void setUp(Body body) => _setups.add(body);
void addTearDown(Body body) => _teardowns.add(body);
void test(String name, Body body) => _tests.add((name, body));

/// Compatibility hook for saved runners; tests register directly in test().
void register() {}

class _PlainExpectationFailed implements Exception {
  _PlainExpectationFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Matches without the test-zone machinery: an [AsyncMatcher] is asked
/// through [AsyncMatcher.matchAsync], where `null` means success and a
/// returned string is the mismatch description.
FutureOr<bool> _applyMatcher(dynamic actual, dynamic matcher) {
  if (matcher is AsyncMatcher) {
    final result = matcher.matchAsync(actual);
    if (result is Future) {
      return result.then((value) => value == null);
    }
    return result == null;
  }
  final Matcher asMatcher = matcher is Matcher ? matcher : equals(matcher);
  return asMatcher.matches(actual, {});
}

void expect(dynamic actual, dynamic matcher, {String? reason}) {
  final outcome = _applyMatcher(actual, matcher);
  if (outcome is bool) {
    if (!outcome) {
      throw _PlainExpectationFailed(
        'expect failed${reason == null ? '' : ': $reason'}; '
        'matcher: $matcher; actual: $actual',
      );
    }
    return;
  }
  throw _PlainExpectationFailed(
    'synchronous expect cannot resolve an async matcher result',
  );
}

Future<void> expectLater(
  dynamic actual,
  dynamic matcher, {
  String? reason,
}) async {
  final outcome = await _applyMatcher(actual, matcher);
  if (!outcome) {
    throw _PlainExpectationFailed(
      'expectLater failed${reason == null ? '' : ': $reason'}; '
      'matcher: $matcher',
    );
  }
}

Future<void> runAll() async {
  var pass = 0;
  final failures = <String>[];
  for (final (name, body) in _tests) {
    for (final setup in _setups) {
      await setup();
    }
    try {
      await body();
      pass++;
      stdout.writeln('PASS: $name');
    } catch (error) {
      failures.add(name);
      stdout.writeln('FAIL: $name\n    $error');
    } finally {
      for (final teardown in _teardowns.reversed) {
        try {
          await teardown();
        } on Object {
          // Ignore teardown errors; they would mask the test result.
        }
      }
      _teardowns.clear();
    }
  }
  stdout.writeln('RESULT: $pass passed, ${failures.length} failed');
  if (failures.isNotEmpty) exitCode = 1;
  for (final name in failures) {
    stdout.writeln('FAILED-TEST: $name');
  }
}
