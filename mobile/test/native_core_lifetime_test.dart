import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/app/native_core_lifetime.dart';

void main() {
  testWidgets('a dispose error does not skip the bridge close', (tester) async {
    final calls = <String>[];
    final errors = <Object>[];

    await tester.pumpWidget(
      NativeCoreLifetime(
        dependencies: () async {
          calls.add('dependencies');
          throw StateError('сеть не остановилась');
        },
        closeBridge: () => calls.add('close'),
        onDisposeError: errors.add,
        child: const SizedBox(),
      ),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    expect(calls, [
      'dependencies',
      'close',
    ], reason: 'the Go core still closes after a failed dispose');
    expect(errors, hasLength(1));
    expect(errors.single.toString(), contains('сеть не остановилась'));
  });

  testWidgets('a close failure is reported as well', (tester) async {
    final errors = <Object>[];

    await tester.pumpWidget(
      NativeCoreLifetime(
        dependencies: () async {},
        closeBridge: () => throw StateError('Go Core не закрылся'),
        onDisposeError: errors.add,
        child: const SizedBox(),
      ),
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    expect(errors, hasLength(1));
    expect(errors.single.toString(), contains('Go Core не закрылся'));
  });

  testWidgets('the bridge closes after the dependencies finish', (
    tester,
  ) async {
    final calls = <String>[];
    final gate = Completer<void>();

    await tester.pumpWidget(
      NativeCoreLifetime(
        dependencies: () async {
          calls.add('dependencies');
          await gate.future;
          calls.add('dependencies-done');
        },
        closeBridge: () => calls.add('close'),
        child: const SizedBox(),
      ),
    );
    // Replacing the widget disposes the lifetime state and starts the
    // dependency release; the close must wait until it finishes.
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(calls, ['dependencies'], reason: 'the close must wait');

    gate.complete();
    await tester.pump();

    expect(calls, ['dependencies', 'dependencies-done', 'close']);
  });
}
