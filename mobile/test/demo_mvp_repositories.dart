import 'dart:async';

import 'package:mobile/domain/models/app_settings.dart';
import 'package:mobile/domain/models/identity.dart';
import 'package:mobile/domain/models/location.dart';
import 'package:mobile/domain/models/location_fix.dart';
import 'package:mobile/domain/models/network_snapshot.dart';
import 'package:mobile/domain/models/offline_area.dart';
import 'package:mobile/domain/models/tracking.dart';
import 'package:mobile/domain/repositories/location_provider.dart';
import 'package:mobile/domain/repositories/network_repository.dart';
import 'package:mobile/domain/repositories/offline_maps_repository.dart';
import 'package:mobile/domain/repositories/settings_repository.dart';
import 'package:mobile/domain/repositories/tracking_repository.dart';

/// Изолированная фикстура для тестов; production DI её не использует.
final class DemoLocationProvider implements LocationProvider {
  DemoLocationProvider(GeoPoint point)
    : _fix = LocationFix(
        latitude: point.latitude,
        longitude: point.longitude,
        accuracyMeters: point.accuracyMeters,
        measuredAt: point.measuredAt,
      );

  final LocationFix _fix;

  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<LocationAccess> checkPermission() async => LocationAccess.granted;
  @override
  Future<LocationAccess> requestPermission() async => LocationAccess.granted;
  @override
  Future<LocationFix> getCurrentPosition() async => _fix;
  @override
  Stream<LocationFix> watchPositions() => Stream.value(_fix);
  @override
  Future<void> stop() async {}
}

final class DemoTrackingRepository implements TrackingRepository {
  DemoTrackingRepository(DateTime now) {
    final ownId = NodeId('a' * 64);
    final artem = Participant(
      id: NodeId('b' * 64),
      name: 'Артём',
      reachability: Reachability.direct,
    );
    final maria = Participant(
      id: NodeId('c' * 64),
      name: 'Мария',
      reachability: Reachability.mesh,
    );
    final ivan = Participant(
      id: NodeId('d' * 64),
      name: 'Иван',
      reachability: Reachability.stale,
    );
    snapshot = TrackingSnapshot(
      ownPoint: GeoPoint(
        id: 'own',
        owner: ownId,
        latitude: 61.7893,
        longitude: 34.3591,
        accuracyMeters: 12,
        measuredAt: now.subtract(const Duration(seconds: 20)),
        receivedAt: now,
      ),
      participants: [
        TrackedParticipant(
          artem,
          GeoPoint(
            id: 'artem',
            owner: artem.id,
            latitude: 61.7960,
            longitude: 34.3710,
            accuracyMeters: 18,
            measuredAt: now.subtract(const Duration(minutes: 1)),
            receivedAt: now,
          ),
        ),
        TrackedParticipant(
          maria,
          GeoPoint(
            id: 'maria',
            owner: maria.id,
            latitude: 61.7830,
            longitude: 34.3430,
            accuracyMeters: 36,
            measuredAt: now.subtract(const Duration(minutes: 3)),
            receivedAt: now,
          ),
        ),
        TrackedParticipant(
          ivan,
          GeoPoint(
            id: 'ivan',
            owner: ivan.id,
            latitude: 61.7750,
            longitude: 34.3790,
            accuracyMeters: 58,
            measuredAt: now.subtract(const Duration(minutes: 24)),
            receivedAt: now,
          ),
        ),
      ],
    );
  }

  late final TrackingSnapshot snapshot;
  @override
  Stream<TrackingSnapshot> watch() async* {
    yield snapshot;
  }
}

final class DemoNetworkRepository implements NetworkRepository {
  DemoNetworkRepository(List<Participant> participants)
    : _state = NetworkSnapshot(
        enabled: false,
        bluetoothEnabled: true,
        discovered: participants,
      );
  final _changes = StreamController<NetworkSnapshot>.broadcast();
  NetworkSnapshot _state;
  @override
  Stream<NetworkSnapshot> watch() async* {
    yield _state;
    yield* _changes.stream;
  }

  void _update({bool? enabled, bool? bluetoothEnabled}) {
    _state = NetworkSnapshot(
      enabled: enabled ?? _state.enabled,
      bluetoothEnabled: bluetoothEnabled ?? _state.bluetoothEnabled,
      discovered: _state.discovered,
    );
    _changes.add(_state);
  }

  @override
  Future<void> setEnabled(bool value) async => _update(enabled: value);
  @override
  Future<void> setBluetoothEnabled(bool value) async =>
      _update(bluetoothEnabled: value);
  Future<void> dispose() => _changes.close();
}

final class DemoOfflineMapsRepository implements OfflineMapsRepository {
  final _changes = StreamController<OfflineMapsSnapshot>.broadcast();
  OfflineMapsSnapshot _state = OfflineMapsSnapshot(areas: const []);
  var _nextId = 1;
  @override
  Stream<OfflineMapsSnapshot> watch() async* {
    yield _state;
    yield* _changes.stream;
  }

  void _publish(OfflineMapsSnapshot next) {
    _state = next;
    _changes.add(next);
  }

  @override
  Future<void> download(GeoBounds bounds) async {
    if (_state.progress != null) {
      throw StateError('Демонстрационная загрузка уже идёт');
    }
    final name = 'Область ${_nextId++}';
    for (var step = 0; step <= 20; step++) {
      _publish(
        OfflineMapsSnapshot(
          areas: _state.areas,
          progress: step / 20,
          activeName: name,
        ),
      );
      if (step < 20) {
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
    }
    _publish(
      OfflineMapsSnapshot(
        areas: [
          ..._state.areas,
          OfflineArea(
            id: name,
            name: name,
            bounds: bounds,
            bytes: 0,
            savedAt: DateTime.now(),
          ),
        ],
      ),
    );
  }

  @override
  Future<void> delete(String id) async {
    _publish(
      OfflineMapsSnapshot(
        areas: _state.areas.where((area) => area.id != id).toList(),
        progress: _state.progress,
        activeName: _state.activeName,
      ),
    );
  }

  Future<void> dispose() => _changes.close();
}

final class DemoSettingsRepository implements SettingsRepository {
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
