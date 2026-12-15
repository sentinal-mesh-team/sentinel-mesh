import 'dart:async';
import 'dart:io';

import 'package:mobile/core/network_ffi_models.dart';
import 'package:mobile/data/native/aurora_bluez_transport.dart';
import 'package:mobile/data/native/ble_transport.dart';
import 'shim.dart';
import '../support/ble_lifecycle/fake_bluez_client.dart';
import '../support/ble_lifecycle/fake_clock.dart';

Future<void> main() async {
  test('debug three cycles', () async {
    final clock = FakeClock();
    final client = FakeBluezClient();
    final events = <TransportEvent>[];
    final transport = AuroraBluezTransport(
      onEvent: (_, event) => events.add(event),
      client: client,
      clock: clock,
    );
    final launch = TransportLaunch(session: 7);
    int polls() =>
        client.methodCalls.where((call) => call == 'GetManagedObjects').length;
    for (var cycle = 1; cycle <= 3; cycle++) {
      client.addPeerDevice();
      client.addPeerCharacteristic();
      if (cycle == 2) {
        stdout.writeln('cycle 2 objects before start:');
        client.objects.forEach((key, value) {
          stdout.writeln('  $key -> ${value.keys.toList()}');
        });
      }
      await transport.start(launch);
      if (cycle == 2) {
        stdout.writeln('cycle 2 objects after start:');
        client.objects.forEach((key, value) {
          stdout.writeln('  $key -> ${value.keys.toList()}');
        });
      }
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        clock.elapse(const Duration(milliseconds: 250));
      }
      stdout.writeln(
        'cycle $cycle: started, polls=${polls()}, calls=${client.methodCalls.length}',
      );
      stdout.writeln('cycle $cycle diagnostics: ${transport.diagnostics}');
      stdout.writeln('cycle $cycle events: ${events.map((e) => e.type.name)}');
      stdout.writeln(
        'cycle $cycle lastCalls: ${client.methodCalls.skip(client.methodCalls.length - 8).toList()}',
      );
      for (
        var i = 0;
        i < 40 && !events.any((e) => e.type == TransportEventType.connected);
        i++
      ) {
        await Future<void>.delayed(Duration.zero);
        clock.elapse(const Duration(milliseconds: 250));
      }
      stdout.writeln(
        'cycle $cycle: connected=${events.any((e) => e.type == TransportEventType.connected)}, polls=${polls()}, heldLinks=${transport.heldLinks}',
      );
      await transport.stop();
      stdout.writeln(
        'cycle $cycle: stopped, closeCalls=${client.closeCalls}, starts=${client.methodCalls.where((c) => c == 'StartDiscovery').length}, stops=${client.methodCalls.where((c) => c == 'StopDiscovery').length}',
      );
    }
  });
  register();
  await runAll();
}
