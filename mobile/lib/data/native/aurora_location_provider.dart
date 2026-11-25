import 'dart:async';
import 'dart:developer' as developer;

import 'package:dbus/dbus.dart';
import 'package:geolocator/geolocator.dart' as geo;

import '../../domain/models/location_fix.dart';
import '../../domain/repositories/location_provider.dart';

/// Адаптер geolocator; на Aurora требуется платформенный geolocator_aurora.
final class AuroraLocationProvider implements LocationProvider {
  static const _timeout = Duration(seconds: 60);
  static const _settings = geo.LocationSettings(
    accuracy: geo.LocationAccuracy.bestForNavigation,
    timeLimit: _timeout,
  );

  final _subscriptions = <StreamSubscription<geo.Position>>{};
  final _controllers = <StreamController<LocationFix>>{};
  int _generation = 0;

  @override
  Future<bool> isAvailable() async {
    try {
      if (await geo.Geolocator.isLocationServiceEnabled()) return true;

      // На Aurora 5.1 GeoClue запускается по D-Bus по первому обращению.
      // geolocator_aurora проверяет только уже запущенные службы.
      final bus = DBusClient.session();
      try {
        await DBusRemoteObject(
          bus,
          name: 'org.freedesktop.Geoclue.Master',
          path: DBusObjectPath('/org/freedesktop/Geoclue/Master'),
        ).introspect().timeout(const Duration(seconds: 5));
        return true;
      } finally {
        await bus.close();
      }
    } catch (_) {
      return false;
    }
  }

  @override
  Future<LocationAccess> checkPermission() async {
    try {
      return _access(await geo.Geolocator.checkPermission());
    } catch (_) {
      throw const LocationException(LocationFailure.unavailable);
    }
  }

  @override
  Future<LocationAccess> requestPermission() async {
    try {
      return _access(await geo.Geolocator.requestPermission());
    } catch (_) {
      throw const LocationException(LocationFailure.unavailable);
    }
  }

  @override
  Future<LocationFix> getCurrentPosition() async {
    await _ensureAccess();
    try {
      final position = await geo.Geolocator.getCurrentPosition(
        locationSettings: _settings,
      ).timeout(_timeout);
      return _fix(position);
    } catch (error) {
      throw _failure(error);
    }
  }

  @override
  Stream<LocationFix> watchPositions() {
    late final StreamController<LocationFix> controller;
    StreamSubscription<geo.Position>? subscription;
    controller = StreamController<LocationFix>(
      onListen: () async {
        final generation = _generation;
        try {
          await _ensureAccess();
          if (!controller.hasListener || generation != _generation) return;
          subscription =
              geo.Geolocator.getPositionStream(
                locationSettings: _settings,
              ).listen(
                (position) {
                  try {
                    controller.add(_fix(position));
                  } catch (error, stackTrace) {
                    controller.addError(_failure(error), stackTrace);
                  }
                },
                onError: (Object error, StackTrace stackTrace) =>
                    controller.addError(_failure(error), stackTrace),
              );
          _subscriptions.add(subscription!);
        } catch (error, stackTrace) {
          if (controller.hasListener) {
            controller.addError(_failure(error), stackTrace);
          }
        }
      },
      onCancel: () async {
        _controllers.remove(controller);
        final active = subscription;
        if (active != null) {
          await active.cancel();
          _subscriptions.remove(active);
        }
      },
    );
    _controllers.add(controller);
    return controller.stream;
  }

  @override
  Future<void> stop() async {
    _generation++;
    for (final subscription in _subscriptions.toList()) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    for (final controller in _controllers.toList()) {
      await controller.close();
    }
    _controllers.clear();
  }

  Future<void> _ensureAccess() async {
    if (!await isAvailable()) {
      throw const LocationException(LocationFailure.disabled);
    }
    switch (await checkPermission()) {
      case LocationAccess.granted:
        return;
      case LocationAccess.denied:
        throw const LocationException(LocationFailure.denied);
      case LocationAccess.deniedForever:
        throw const LocationException(LocationFailure.deniedForever);
    }
  }

  LocationAccess _access(geo.LocationPermission value) => switch (value) {
    geo.LocationPermission.always ||
    geo.LocationPermission.whileInUse => LocationAccess.granted,
    geo.LocationPermission.deniedForever => LocationAccess.deniedForever,
    _ => LocationAccess.denied,
  };

  LocationFix _fix(geo.Position position) {
    if (!position.latitude.isFinite ||
        !position.longitude.isFinite ||
        !position.accuracy.isFinite ||
        position.latitude.abs() > 90 ||
        position.longitude.abs() > 180 ||
        position.accuracy < 0) {
      throw const LocationException(LocationFailure.noFix);
    }
    return LocationFix(
      latitude: position.latitude,
      longitude: position.longitude,
      accuracyMeters: position.accuracy,
      measuredAt: position.timestamp,
    );
  }

  LocationException _failure(Object error) {
    if (error is LocationException) return error;
    developer.log(
      'Ошибка получения позиции: $error',
      name: 'sentinel.location',
      error: error,
    );
    if (error is geo.PermissionDeniedException) {
      return const LocationException(LocationFailure.denied);
    }
    if (error is geo.LocationServiceDisabledException) {
      return const LocationException(LocationFailure.disabled);
    }
    if (error is TimeoutException ||
        error.toString().contains('Timeout waiting for position update')) {
      return const LocationException(LocationFailure.noFix);
    }
    return const LocationException(LocationFailure.unavailable);
  }
}
