import '../models/location_fix.dart';

enum LocationAccess { granted, denied, deniedForever }

enum LocationFailure {
  disabledInApp,
  disabled,
  denied,
  deniedForever,
  noFix,
  unavailable,
}

final class LocationException implements Exception {
  const LocationException(this.failure);
  final LocationFailure failure;
}

/// Источник позиции устройства. Подписки останавливаются через stop().
abstract interface class LocationProvider {
  Future<bool> isAvailable();
  Future<LocationAccess> checkPermission();
  Future<LocationAccess> requestPermission();
  Future<LocationFix> getCurrentPosition();
  Stream<LocationFix> watchPositions();
  Future<void> stop();
}
