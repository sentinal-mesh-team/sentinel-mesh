import 'dart:async';

import '../domain/models/app_settings.dart';
import '../domain/models/chat_message.dart';
import '../domain/models/location_fix.dart';
import '../domain/models/network_snapshot.dart';
import '../domain/models/offline_area.dart';
import '../domain/models/tracking.dart';
import '../domain/repositories/chat_repository.dart';
import '../domain/repositories/location_provider.dart';
import '../domain/repositories/network_repository.dart';
import '../domain/repositories/offline_maps_repository.dart';
import '../domain/repositories/settings_repository.dart';
import '../domain/repositories/tracking_repository.dart';

/// No participant source is connected yet.
final class EmptyTrackingRepository implements TrackingRepository {
  @override
  Stream<TrackingSnapshot> watch() =>
      Stream.value(TrackingSnapshot(ownPoint: null, participants: const []));
}

/// Used on platforms for which a location adapter has not been connected.
final class UnavailableLocationProvider implements LocationProvider {
  @override
  Future<bool> isAvailable() async =>
      throw const LocationException(LocationFailure.unavailable);
  @override
  Future<LocationAccess> checkPermission() async =>
      throw const LocationException(LocationFailure.unavailable);
  @override
  Future<LocationAccess> requestPermission() async =>
      throw const LocationException(LocationFailure.unavailable);
  @override
  Future<LocationFix> getCurrentPosition() async =>
      throw const LocationException(LocationFailure.unavailable);
  @override
  Stream<LocationFix> watchPositions() =>
      Stream.error(const LocationException(LocationFailure.unavailable));
  @override
  Future<void> stop() async {}
}

final class UnavailableNetworkRepository implements NetworkRepository {
  @override
  Stream<NetworkSnapshot> watch() => Stream.value(
    NetworkSnapshot(
      enabled: false,
      lifecycle: MeshLifecycle.unavailable,
      bluetoothEnabled: false,
      discovered: const [],
    ),
  );
  @override
  Future<void> setEnabled(bool value) async =>
      throw UnsupportedError('Mesh transport is unavailable');
  @override
  Future<void> setBluetoothEnabled(bool value) async =>
      throw UnsupportedError('Bluetooth control is unavailable');
}

/// Used on platforms without Go Core: chat is explicitly unavailable
/// instead of pretending to store messages.
final class UnavailableChatRepository implements ChatRepository {
  @override
  Future<ChatMessage> send(String peerNodeId, String text) async =>
      throw UnsupportedError('Chat is unavailable without Go Core');
  @override
  Future<ChatMessage> retry(String peerNodeId, String messageId) async =>
      throw UnsupportedError('Chat is unavailable without Go Core');
  @override
  Future<ChatHistoryPage> history(
    String peerNodeId, {
    int beforeSeq = 0,
    int limit = 50,
  }) async => ChatHistoryPage(messages: const []);
  @override
  Future<ChatConversationPage> conversations({
    int beforeSeq = 0,
    int limit = 50,
  }) async => ChatConversationPage(conversations: const []);
}

final class UnavailableOfflineMapsRepository implements OfflineMapsRepository {
  @override
  Stream<OfflineMapsSnapshot> watch() =>
      Stream.value(OfflineMapsSnapshot(areas: const []));
  @override
  Future<void> download(GeoBounds bounds) async =>
      throw UnsupportedError('Offline map source is unavailable');
  @override
  Future<void> delete(String id) async =>
      throw UnsupportedError('Offline map storage is unavailable');
}

/// Session-only UI preferences; only the local profile is persisted in Go Core.
final class SessionSettingsRepository implements SettingsRepository {
  final _changes = StreamController<AppSettings>.broadcast();
  AppSettings _settings = const AppSettings.defaults();
  @override
  Stream<AppSettings> watch() async* {
    yield _settings;
    yield* _changes.stream;
  }

  @override
  Future<void> save(AppSettings settings) async {
    _settings = settings;
    _changes.add(settings);
  }

  Future<void> dispose() => _changes.close();
}
