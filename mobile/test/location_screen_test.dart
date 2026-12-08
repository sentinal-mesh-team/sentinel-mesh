import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/app/app_dependencies.dart';
import 'package:mobile/app/sentinel_app.dart';
import 'package:mobile/domain/models/location_fix.dart';
import 'package:mobile/domain/repositories/location_provider.dart';

void main() {
  testWidgets('отказ в разрешении не показывает демо-точку как свою', (
    tester,
  ) async {
    _wideView(tester);
    final location = _FakeLocationProvider(access: LocationAccess.denied);
    final dependencies = AppDependencies.production(location: location);
    addTearDown(dependencies.dispose);
    await tester.pumpWidget(MyApp(dependencies: dependencies));
    await tester.pumpAndSettle();
    await tester.pump();

    expect(location.permissionRequests, 1);
    expect(location.positionRequests, 0);
    expect(
      find.text('Доступ к местоположению не предоставлен.'),
      findsOneWidget,
    );
    expect(find.text('61.78930, 34.35910'), findsNothing);
  });

  testWidgets('при отсутствии сигнала нет вымышленной собственной позиции', (
    tester,
  ) async {
    _wideView(tester);
    final location = _FakeLocationProvider(
      error: const LocationException(LocationFailure.noFix),
    );
    final dependencies = AppDependencies.production(location: location);
    addTearDown(dependencies.dispose);
    await tester.pumpWidget(MyApp(dependencies: dependencies));
    await tester.pumpAndSettle();
    await tester.pump();

    expect(find.textContaining('Координаты пока не получены'), findsOneWidget);
    expect(find.text('61.78930, 34.35910'), findsNothing);
  });

  testWidgets('повторный запрос показывает загрузку и новую позицию', (
    tester,
  ) async {
    _wideView(tester);
    final nextPosition = Completer<LocationFix>();
    final location = _FakeLocationProvider(
      onPositionRequest: (request) => request == 1
          ? Future.error(const LocationException(LocationFailure.noFix))
          : nextPosition.future,
    );
    final dependencies = AppDependencies.production(location: location);
    addTearDown(dependencies.dispose);
    await tester.pumpWidget(MyApp(dependencies: dependencies));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Повторить'));
    await tester.pump();
    expect(find.text('Определяем местоположение устройства…'), findsOneWidget);
    expect(location.positionRequests, 2);

    nextPosition.complete(
      LocationFix(
        latitude: 55.75583,
        longitude: 37.61730,
        accuracyMeters: 8,
        measuredAt: DateTime.now(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('55.75583, 37.61730'), findsOneWidget);
  });

  testWidgets('выключенная системная служба не запрашивает разрешение', (
    tester,
  ) async {
    _wideView(tester);
    final location = _FakeLocationProvider(available: false);
    final dependencies = AppDependencies.production(location: location);
    addTearDown(dependencies.dispose);
    await tester.pumpWidget(MyApp(dependencies: dependencies));
    await tester.pumpAndSettle();

    expect(
      find.text('Геолокация выключена в настройках устройства.'),
      findsOneWidget,
    );
    expect(location.permissionRequests, 0);
    expect(location.positionRequests, 0);
  });

  testWidgets('полученная позиция показана и задаёт центр карты', (
    tester,
  ) async {
    _wideView(tester);
    final location = _FakeLocationProvider(
      fix: LocationFix(
        latitude: 55.75583,
        longitude: 37.61730,
        accuracyMeters: 8,
        measuredAt: DateTime.now(),
      ),
    );
    final dependencies = AppDependencies.production(location: location);
    addTearDown(dependencies.dispose);
    await tester.pumpWidget(MyApp(dependencies: dependencies));
    await tester.pumpAndSettle();

    expect(find.text('55.75583, 37.61730'), findsOneWidget);
    expect(find.textContaining('Точность ±8 м'), findsOneWidget);
    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    expect(map.options.initialCenter.latitude, 55.75583);
    expect(map.options.initialCenter.longitude, 37.61730);
  });

  testWidgets('выключение геолокации в настройках прекращает запросы', (
    tester,
  ) async {
    _wideView(tester);
    final location = _FakeLocationProvider(
      fix: LocationFix(
        latitude: 55.75583,
        longitude: 37.61730,
        accuracyMeters: 8,
        measuredAt: DateTime.now(),
      ),
    );
    final dependencies = AppDependencies.production(location: location);
    addTearDown(dependencies.dispose);
    await tester.pumpWidget(MyApp(dependencies: dependencies));
    await tester.pumpAndSettle();
    final requestsBefore = location.positionRequests;

    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(SwitchListTile, 'Определять местоположение'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Карта'));
    await tester.pumpAndSettle();

    expect(
      find.text('Геолокация выключена в настройках приложения.'),
      findsOneWidget,
    );
    expect(location.positionRequests, requestsBefore);
  });
}

void _wideView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

final class _FakeLocationProvider implements LocationProvider {
  _FakeLocationProvider({
    this.available = true,
    this.access = LocationAccess.granted,
    this.fix,
    this.error,
    this.onPositionRequest,
  });

  final bool available;
  LocationAccess access;
  final LocationFix? fix;
  final LocationException? error;
  final Future<LocationFix> Function(int request)? onPositionRequest;
  int permissionRequests = 0;
  int positionRequests = 0;

  @override
  Future<bool> isAvailable() async => available;
  @override
  Future<LocationAccess> checkPermission() async => access;
  @override
  Future<LocationAccess> requestPermission() async {
    permissionRequests++;
    return access;
  }

  @override
  Future<LocationFix> getCurrentPosition() async {
    positionRequests++;
    if (onPositionRequest case final callback?) {
      return callback(positionRequests);
    }
    if (error case final failure?) throw failure;
    return fix ?? (throw StateError('Тесту нужна позиция'));
  }

  @override
  Stream<LocationFix> watchPositions() => const Stream.empty();
  @override
  Future<void> stop() async {}
}
