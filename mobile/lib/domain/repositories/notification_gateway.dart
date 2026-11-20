import '../models/identity.dart';

enum NotificationAction { stopGeo, stopMesh, openChat }

final class NotificationIntent {
  const NotificationIntent(this.action, {this.peerId});
  final NotificationAction action;
  final NodeId? peerId;
}

abstract interface class NotificationGateway {
  Stream<NotificationIntent> get actions;
  Future<void> requestPermission();

  /// Native adapters must redact content on lock screen and suppress alerts for
  /// ACK, relay and live location updates. They never own the message outbox.
  Future<void> dispose();
}
