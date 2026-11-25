import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:mobile/data/native/aurora_location_provider.dart';
import 'package:mobile/domain/repositories/location_provider.dart';

void main() {
  test('Aurora treats an invalid GeoClue fix as no coordinates', () async {
    final previous = geo.GeolocatorPlatform.instance;
    final platform = _FakeGeolocatorPlatform();
    geo.GeolocatorPlatform.instance = platform;
    addTearDown(() => geo.GeolocatorPlatform.instance = previous);

    final provider = AuroraLocationProvider();
    await expectLater(
      provider.getCurrentPosition(),
      throwsA(
        isA<LocationException>().having(
          (error) => error.failure,
          'failure',
          LocationFailure.noFix,
        ),
      ),
    );
    expect(platform.requestedAccuracy, geo.LocationAccuracy.bestForNavigation);
  });
}

final class _FakeGeolocatorPlatform extends geo.GeolocatorPlatform {
  geo.LocationAccuracy? requestedAccuracy;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<geo.LocationPermission> checkPermission() async =>
      geo.LocationPermission.always;

  @override
  Future<geo.Position> getCurrentPosition({
    geo.LocationSettings? locationSettings,
  }) async {
    requestedAccuracy = locationSettings?.accuracy;
    return geo.Position(
      latitude: double.nan,
      longitude: double.nan,
      accuracy: double.nan,
      timestamp: DateTime.now(),
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }
}
