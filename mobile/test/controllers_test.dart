import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/app/app_dependencies.dart';
import 'package:mobile/application/chats_controller.dart';
import 'package:mobile/data/demo/demo_data.dart';
import 'package:mobile/domain/models/chat.dart';
import 'package:mobile/domain/models/identity.dart';
import 'package:mobile/domain/models/location.dart';

void main() {
  final now = DateTime(2026, 11, 19, 9, 41);

  test('NodeID validates, normalizes and preserves wire identity', () {
    expect(NodeId(DemoData.artem.id.value.toUpperCase()), DemoData.artem.id);
    expect(() => NodeId('b4e9'), throwsFormatException);
    expect(() => NodeId('z' * 64), throwsFormatException);
  });

  test('failed writes preserve drafts; retries enqueue exactly once', () async {
    final app = AppDependencies.demo(clock: () => now);
    addTearDown(app.dispose);
    final peer = DemoData.artem;
    final timeline = TimelineController(peer, app.chats);
    addTearDown(timeline.dispose);
    await Future<void>.delayed(Duration.zero);
    final count = timeline.messages.length;
    app.preview!.chats.failNextWrite = true;
    expect(await timeline.send('Встречаемся у моста'), isFalse);
    expect(app.chats.draft(peer.id), 'Встречаемся у моста');
    expect(await timeline.send('Встречаемся у моста'), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(timeline.messages.length, count + 1);
    expect(timeline.messages.last.status, DeliveryStatus.queued);
    expect(app.chats.draft(peer.id), isEmpty);
    final message = timeline.messages.last;
    await app.chats.repository.enqueue(message);
    await Future<void>.delayed(Duration.zero);
    expect(timeline.messages.length, count + 1);
    app.preview!.chats.acknowledgePending();
    await Future<void>.delayed(Duration.zero);
    expect(timeline.messages.last.status, DeliveryStatus.delivered);
  });

  test('one-off location preserves the historical fix and retry ids', () async {
    final app = AppDependencies.demo(clock: () => now);
    addTearDown(app.dispose);
    final original = app.map.location.ownPoint!;
    app.preview!.chats.failNextWrite = true;
    await expectLater(
      app.map.share({DemoData.artem.id}, ShareMode.once, 'op1'),
      throwsStateError,
    );
    await app.map.share({DemoData.artem.id}, ShareMode.once, 'op1');
    final messages = await app.chats.repository
        .watchMessages(DemoData.artem.id)
        .first;
    expect(messages.last.point, same(original));
    expect(messages.last.point!.measuredAt, now);
    expect(messages.last.status, DeliveryStatus.queued);
  });

  test(
    'partial multi-recipient retry cannot duplicate a location message',
    () async {
      final app = AppDependencies.demo(clock: () => now);
      addTearDown(app.dispose);
      await app.map.share(
        {DemoData.artem.id, DemoData.maria.id},
        ShareMode.once,
        'batch',
      );
      for (final peer in [DemoData.artem, DemoData.maria]) {
        final messages = await app.chats.repository
            .watchMessages(peer.id)
            .first;
        expect(messages.where((message) => message.point != null).length, 1);
      }
    },
  );

  test(
    'geo sharing needs explicit recipients and never starts without GPS',
    () async {
      final app = AppDependencies.demo(clock: () => now);
      addTearDown(app.dispose);
      await expectLater(
        app.map.share({}, ShareMode.once, 'empty'),
        throwsArgumentError,
      );
      app.preview!.location.setAccess(LocationAccess.denied);
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        app.map.share({DemoData.artem.id}, ShareMode.once, 'denied'),
        throwsStateError,
      );
      expect(app.map.location.points, hasLength(2));
      expect(app.map.location.points.last.isStale(now), isTrue);
      expect(
        app.map.location.points.last.measuredAt,
        now.subtract(const Duration(minutes: 8)),
      );
    },
  );

  test('geo stop and expiry preserve text; mesh stop also stops geo', () async {
    var clock = now;
    final app = AppDependencies.demo(clock: () => clock);
    addTearDown(app.dispose);
    await app.map.share({DemoData.artem.id}, ShareMode.fifteenMinutes, 'live');
    await Future<void>.delayed(Duration.zero);
    expect(
      app.map.activeSession!.remaining(clock),
      const Duration(minutes: 15),
    );
    clock = clock.add(const Duration(minutes: 16));
    expect(app.map.activeSession, isNull);
    expect(app.mesh.state.enabled, isTrue);
    await app.map.share({DemoData.artem.id}, ShareMode.fifteenMinutes, 'again');
    await app.map.stopSharing();
    await Future<void>.delayed(Duration.zero);
    expect(app.map.activeSession, isNull);
    expect(app.mesh.state.enabled, isTrue);
    await app.map.share({DemoData.artem.id}, ShareMode.fifteenMinutes, 'last');
    await app.mesh.setEnabled(false);
    await Future<void>.delayed(Duration.zero);
    expect(app.map.activeSession, isNull);
    expect(app.mesh.state.enabled, isFalse);
    final messages = await app.chats.repository
        .watchMessages(DemoData.artem.id)
        .first;
    expect(messages, hasLength(4)); // Live updates never add chat bubbles.
  });
}
