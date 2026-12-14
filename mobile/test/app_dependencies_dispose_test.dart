import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/domain/models/location_fix.dart';
import 'package:mobile/domain/repositories/location_provider.dart';
import 'package:mobile/app/app_dependencies.dart';

final class _FailingLocation implements LocationProvider {
  int stopCalls = 0;

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<LocationAccess> checkPermission() async => LocationAccess.granted;

  @override
  Future<LocationAccess> requestPermission() async => LocationAccess.granted;

  @override
  Future<LocationFix> getCurrentPosition() =>
      throw const LocationException(LocationFailure.unavailable);

  @override
  Stream<LocationFix> watchPositions() => const Stream<LocationFix>.empty();

  @override
  Future<void> stop() async {
    stopCalls++;
    throw StateError('геолокация не остановилась');
  }
}

void main() {
  test('a failing location stop does not skip the network release', () async {
    final location = _FailingLocation();
    final calls = <String>[];
    final dependencies = AppDependencies.production(
      location: location,
      disposeNetwork: () async {
        calls.add('network');
        throw StateError('сеть не освободилась');
      },
    );

    // The aggregated failure keeps both release errors observable.
    Object? failure;
    try {
      await dependencies.dispose();
    } catch (error) {
      failure = error;
    }
    expect(failure, isA<DisposeErrors>());
    expect(failure.toString(), contains('геолокация не остановилась'));
    expect(failure.toString(), contains('сеть не освободилась'));

    expect(location.stopCalls, 1);
    expect(calls, ['network'], reason: 'the network release still ran');
  });

  test('a fully successful dispose completes without errors', () async {
    final calls = <String>[];
    final dependencies = AppDependencies.production(
      disposeNetwork: () async {
        calls.add('network');
      },
    );
    await dependencies.dispose();
    expect(calls, ['network']);
  });
}
