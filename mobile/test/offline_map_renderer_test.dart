import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/domain/models/identity.dart';
import 'package:mobile/domain/models/location.dart';
import 'package:mobile/domain/models/location_fix.dart';
import 'package:mobile/domain/models/offline_area.dart';
import 'package:mobile/domain/models/offline_map_package.dart';
import 'package:mobile/domain/models/tracking.dart';
import 'package:mobile/domain/repositories/offline_map_package_loader.dart';
import 'package:mobile/data/file_offline_map_package_loader.dart';
import 'package:mobile/features/map/presentation/flutter_map_renderer.dart';
import 'package:mobile/features/map/presentation/map_renderer.dart';
import 'package:mobile/presentation/material.dart';

import 'support/local_tiles.dart';
import 'support/offline_package.dart';

void main() {
  final owner = NodeId('a' * 64);

  LocationFix ownFix() => LocationFix(
    latitude: petrozavodskLatitude,
    longitude: petrozavodskLongitude,
    accuracyMeters: 8,
    measuredAt: DateTime(2026, 12, 19, 12),
  );

  LocationFix outsideFix() => LocationFix(
    latitude: 0.5,
    longitude: 0.5,
    accuracyMeters: 8,
    measuredAt: DateTime(2026, 12, 19, 12),
  );

  TrackedParticipant participant() => TrackedParticipant(
    Participant(
      id: NodeId('b' * 64),
      name: 'Патруль 7',
      reachability: Reachability.direct,
    ),
    GeoPoint(
      id: 'point-1',
      owner: owner,
      latitude: petrozavodskLatitude + 0.0107,
      longitude: petrozavodskLongitude + 0.002,
      accuracyMeters: 6,
      measuredAt: DateTime(2026, 12, 19, 12),
      receivedAt: DateTime(2026, 12, 19, 12),
    ),
  );

  void interceptHttpClientCreation(List<HttpClient> createdClients) {
    final previous = HttpOverrides.current;
    HttpOverrides.global = _RecordingHttpOverrides(previous, createdClients);
    addTearDown(() => HttpOverrides.global = previous);
  }

  /// Показывает виджет и ждёт либо готовую карту пакета (TileLayer), либо
  /// понятное состояние ошибки; файловые чтения живут в реальной зоне.
  Future<void> pumpPackageState(
    WidgetTester tester,
    Widget child, {
    String? errorPart,
  }) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(child);
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 100));
        final ready = find.byType(TileLayer).evaluate().isNotEmpty;
        final failed =
            errorPart != null &&
            find.textContaining(errorPart).evaluate().isNotEmpty;
        if (ready || failed) break;
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    });
    await tester.pumpAndSettle();
  }

  testWidgets('готовый пакет: тайлы декодируются, камера показывает область', (
    tester,
  ) async {
    final package = buildOfflinePackage();
    addTearDown(() => package.deleteSync(recursive: true));
    final createdClients = <HttpClient>[];
    interceptHttpClientCreation(createdClients);

    await pumpTilesStable(
      tester,
      _PackageHarness(
        FlutterMapRenderer.packaged(
          packageDirectory: package.path,
          loader: const FileOfflineMapPackageLoader(),
        ),
        MapScene(
          ownPoint: ownFix(),
          participants: [participant()],
          selection: GeoBounds.between(61.784, 34.352, 61.792, 34.365),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Открываем пакет карты…'), findsNothing);
    expect(find.text('Локальная подложка'), findsOneWidget);
    final tileLayer = tester.widget<TileLayer>(find.byType(TileLayer));
    expect(tileLayer.urlTemplate, '${package.path}/tiles/{z}/{x}/{y}.png');
    expect(tileLayer.minNativeZoom, 12);
    expect(tileLayer.maxNativeZoom, 16);
    expect(tileLayer.tileProvider.supportsCancelLoading, isTrue);

    final options = tester.widget<FlutterMap>(find.byType(FlutterMap)).options;
    expect(options.minZoom, 12);
    expect(options.maxZoom, 16);

    // Синтетические тайлы декодированы; сеть не использовалась.
    expect(visibleRawTileImages(), findsWidgets);
    expect(createdClients, isEmpty);

    // Начальная камера показывает область пакета в его масштабах.
    final camera = tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .mapController!
        .camera;
    expect(camera.center.latitude, inInclusiveRange(61.775, 61.805));
    expect(camera.center.longitude, inInclusiveRange(34.32, 34.40));
    expect(camera.zoom, inInclusiveRange(12, 16));

    // Атрибуция видна постоянно и офлайн, лицензия — текстом.
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
    expect(find.text('ODbL 1.0'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(createdClients, isEmpty);
  });

  testWidgets('нажатие карты при готовом пакете доходит до сцены', (
    tester,
  ) async {
    final package = buildOfflinePackage();
    addTearDown(() => package.deleteSync(recursive: true));
    // Чтение манифеста подменено отложенным загрузчиком: нажатия проверяются
    // без runAsync, таймеры flutter_map живут в fake-зоне теста.
    final loader = _DeferredLoader();
    final tapped = <(double, double)>[];
    await tester.pumpWidget(
      _PackageHarness(
        FlutterMapRenderer.packaged(
          packageDirectory: package.path,
          loader: loader,
        ),
        MapScene(
          ownPoint: null,
          participants: const [],
          onTap: (latitude, longitude) => tapped.add((latitude, longitude)),
        ),
      ),
    );
    await tester.pump();
    loader.completeWith(package.path, _packageNamed('нажатие'));
    await tester.pumpAndSettle();
    expect(find.byType(TileLayer), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 350));
    await tester.tapAt(tester.getCenter(find.byType(FlutterMap)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tapped, hasLength(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('позиция вне пакета не мешает начальной камере', (tester) async {
    final package = buildOfflinePackage();
    addTearDown(() => package.deleteSync(recursive: true));

    await pumpTilesStable(
      tester,
      _PackageHarness(
        FlutterMapRenderer.packaged(
          packageDirectory: package.path,
          loader: const FileOfflineMapPackageLoader(),
        ),
        MapScene(ownPoint: outsideFix(), participants: [participant()]),
      ),
    );

    expect(tester.takeException(), isNull);
    final camera = tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .mapController!
        .camera;
    expect(camera.center.latitude, inInclusiveRange(61.775, 61.805));
    expect(camera.center.longitude, inInclusiveRange(34.32, 34.40));
    // Позиция вне пакета не мешает камере; её маркер вне видимой области.
    expect(visibleRawTileImages(), findsWidgets);
  });

  testWidgets('обновление сцены не перечитывает пакет и не сбрасывает камеру', (
    tester,
  ) async {
    final package = buildOfflinePackage();
    addTearDown(() => package.deleteSync(recursive: true));
    final loader = _CountingLoader(const FileOfflineMapPackageLoader());
    final renderer = FlutterMapRenderer.packaged(
      packageDirectory: package.path,
      loader: loader,
    );

    await pumpTilesStable(
      tester,
      _PackageHarness(
        renderer,
        MapScene(ownPoint: null, participants: const []),
      ),
    );
    expect(loader.calls, 1);
    final cameraBefore = tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .mapController!
        .camera;

    // Новая сцена с геопозицией: карта не пересоздаётся и не перечитывается.
    await pumpTilesStable(
      tester,
      _PackageHarness(
        renderer,
        MapScene(ownPoint: ownFix(), participants: const []),
      ),
    );
    expect(loader.calls, 1, reason: 'пакет читается один раз на каталог');
    final cameraAfter = tester
        .widget<FlutterMap>(find.byType(FlutterMap))
        .mapController!
        .camera;
    expect(cameraAfter.zoom, cameraBefore.zoom);
    expect(cameraAfter.center.latitude, cameraBefore.center.latitude);
    expect(cameraAfter.center.longitude, cameraBefore.center.longitude);
    expect(find.text('Вы'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'повреждённый манифест даёт понятное состояние и сохраняет маркеры',
    (tester) async {
      final package = buildOfflinePackage(manifestText: '{ «обрезанный»');
      addTearDown(() => package.deleteSync(recursive: true));
      final createdClients = <HttpClient>[];
      interceptHttpClientCreation(createdClients);

      await pumpPackageState(
        tester,
        _PackageHarness(
          FlutterMapRenderer.packaged(
            packageDirectory: package.path,
            loader: const FileOfflineMapPackageLoader(),
          ),
          MapScene(
            ownPoint: ownFix(),
            participants: [participant()],
            selection: GeoBounds.between(61.784, 34.352, 61.792, 34.365),
            firstCorner: (61.785, 34.36),
          ),
        ),
        errorPart: 'JSON',
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(TileLayer), findsNothing);
      expect(find.textContaining('некорректный JSON'), findsOneWidget);
      expect(find.text('Карта без подложки'), findsOneWidget);
      // Старый режим каталога тайлов не подменяет пакетный: тайлов нет.
      expect(find.text('Подложка недоступна'), findsNothing);
      // Маркеры, выделение и первый угол остаются доступными.
      expect(find.text('Вы'), findsOneWidget);
      expect(find.text('Патруль 7'), findsOneWidget);
      final polygonLayer = tester.widget<PolygonLayer>(
        find.byType(PolygonLayer),
      );
      expect(polygonLayer.polygons, hasLength(1));
      expect(find.byIcon(Icons.adjust), findsOneWidget);
      expect(createdClients, isEmpty);
    },
  );

  testWidgets('каждая причина отказа выводит своё сообщение', (tester) async {
    final absent = Directory.systemTemp.createTempSync(
      'offline-p19-absent-root-',
    );
    absent.deleteSync(recursive: true);
    final noManifest = buildOfflinePackage(manifest: {});
    File('${noManifest.path}/manifest.json').deleteSync();
    final cases = <(Directory, String, String)>[
      (absent, 'absent-root', 'Каталог пакета карты не найден.'),
      (
        noManifest,
        'no-manifest',
        'Не удалось прочитать manifest.json пакета карты.',
      ),
      (
        buildOfflinePackage(withTiles: false),
        'no-tiles',
        'Каталог тайлов tiles/ в пакете карты отсутствует.',
      ),
      (
        buildOfflinePackage(overrides: {'format': 'pmtiles'}),
        'unsupported',
        'Пакет карты должен быть XYZ-PNG в EPSG:3857 с тайлами 256×256.',
      ),
    ];
    for (final (directory, _, _) in cases) {
      addTearDown(() {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      });
    }
    for (final (directory, _, message) in cases) {
      await pumpPackageState(
        tester,
        _PackageHarness(
          FlutterMapRenderer.packaged(
            packageDirectory: directory.path,
            loader: const FileOfflineMapPackageLoader(),
          ),
          MapScene(ownPoint: ownFix(), participants: const []),
        ),
        errorPart: message,
      );
      expect(find.textContaining(message), findsOneWidget);
      expect(find.byType(TileLayer), findsNothing);
      expect(tester.takeException(), isNull);
      // Сброс дерева перед следующим сценарием.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('отсутствующие тайлы дают заглушку, существующий декодируется', (
    tester,
  ) async {
    // Полное покрытие z12–13: native zoom камеры попадает в покрытый
    // диапазон, края экрана дают заглушки соседних тайлов.
    final package = buildOfflinePackage(tilesMaxZoom: 13);
    addTearDown(() => package.deleteSync(recursive: true));
    final createdClients = <HttpClient>[];
    interceptHttpClientCreation(createdClients);

    await pumpTilesStable(
      tester,
      _PackageHarness(
        FlutterMapRenderer.packaged(
          packageDirectory: package.path,
          loader: const FileOfflineMapPackageLoader(),
        ),
        MapScene(ownPoint: null, participants: const []),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(visibleRawTileImages(), findsWidgets);
    expect(find.text('Подложка недоступна'), findsWidgets);
    expect(createdClients, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('нажатие карты при отказе пакета доходит до сцены', (
    tester,
  ) async {
    final package = buildOfflinePackage();
    addTearDown(() => package.deleteSync(recursive: true));
    final loader = _DeferredLoader();

    final taps = <(double, double)>[];
    await tester.pumpWidget(
      _PackageHarness(
        FlutterMapRenderer.packaged(
          packageDirectory: package.path,
          loader: loader,
        ),
        MapScene(
          ownPoint: ownFix(),
          participants: const [],
          onTap: (latitude, longitude) => taps.add((latitude, longitude)),
        ),
      ),
    );
    await tester.pump();
    loader.completeError(
      package.path,
      const OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.unsupportedFormat,
        'Пакет карты должен быть XYZ-PNG в EPSG:3857 с тайлами 256×256.',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('XYZ-PNG'), findsOneWidget);
    expect(find.byType(TileLayer), findsNothing);

    // Пауза закрывает окно double-tap перед проверкой нажатия.
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tapAt(tester.getCenter(find.byType(FlutterMap)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(taps, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('смена каталога отбрасывает поздний результат прежней загрузки', (
    tester,
  ) async {
    final first = buildOfflinePackage();
    final second = buildOfflinePackage();
    addTearDown(() {
      first.deleteSync(recursive: true);
      second.deleteSync(recursive: true);
    });
    final loader = _DeferredLoader();
    final renderer = FlutterMapRenderer.packaged(
      packageDirectory: first.path,
      loader: loader,
    );

    await tester.pumpWidget(
      _PackageHarness(
        renderer,
        MapScene(ownPoint: ownFix(), participants: const []),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Открываем пакет карты'), findsOneWidget);

    // Смена каталога в том же дереве: прежняя загрузка ещё не завершена.
    final nextRenderer = FlutterMapRenderer.packaged(
      packageDirectory: second.path,
      loader: loader,
    );
    await tester.pumpWidget(
      _PackageHarness(
        nextRenderer,
        MapScene(ownPoint: ownFix(), participants: const []),
      ),
    );
    expect(loader.calls, 2);
    await tester.pump();

    // Поздняя ошибка первого каталога не показывается, пока грузится новый:
    // guard сопоставляет каталог запроса с открытым.
    loader.completeError(
      first.path,
      const OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.manifestCorrupted,
        'поздняя ошибка первого каталога',
      ),
    );
    await tester.pump();
    expect(find.textContaining('поздняя ошибка'), findsNothing);
    expect(find.textContaining('Открываем пакет карты'), findsOneWidget);

    // Пакет нового каталога открывает карту.
    loader.completeWith(second.path, _packageNamed('второй каталог'));
    await tester.pump();
    expect(find.byType(TileLayer), findsOneWidget);
    final tileLayer = tester.widget<TileLayer>(find.byType(TileLayer));
    expect(tileLayer.urlTemplate, '${second.path}/tiles/{z}/{x}/{y}.png');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('закрытие экрана во время чтения не оставляет поздних ошибок', (
    tester,
  ) async {
    final package = buildOfflinePackage();
    addTearDown(() => package.deleteSync(recursive: true));
    final loader = _DeferredLoader();
    final renderer = FlutterMapRenderer.packaged(
      packageDirectory: package.path,
      loader: loader,
    );

    await tester.pumpWidget(
      _PackageHarness(
        renderer,
        MapScene(ownPoint: ownFix(), participants: const []),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    loader.completeError(
      package.path,
      const OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.manifestCorrupted,
        'ошибка после закрытия экрана',
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

OfflineMapPackage _packageNamed(String name) => OfflineMapPackage(
  name: name,
  attribution: '© OpenStreetMap contributors',
  license: 'ODbL 1.0',
  bounds: const OfflineMapBounds(
    west: 34.32,
    south: 61.775,
    east: 34.40,
    north: 61.805,
  ),
  minZoom: 12,
  maxZoom: 16,
  tileCount: 299,
);

class _PackageHarness extends StatelessWidget {
  const _PackageHarness(this.renderer, this.scene);

  final FlutterMapRenderer renderer;
  final MapScene scene;

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 600,
          height: 600,
          child: renderer.build(context, scene),
        ),
      ),
    ),
  );
}

final class _CountingLoader implements OfflineMapPackageLoader {
  _CountingLoader(this._inner);

  final OfflineMapPackageLoader _inner;
  int calls = 0;

  @override
  Future<OfflineMapPackage> load(String packageDirectory) {
    calls++;
    return _inner.load(packageDirectory);
  }
}

final class _DeferredLoader implements OfflineMapPackageLoader {
  final _completers = <String, Completer<OfflineMapPackage>>{};
  int calls = 0;

  @override
  Future<OfflineMapPackage> load(String packageDirectory) {
    calls++;
    final completer = Completer<OfflineMapPackage>();
    _completers[packageDirectory] = completer;
    return completer.future;
  }

  void completeWith(String packageDirectory, OfflineMapPackage package) {
    _completers[packageDirectory]!.complete(package);
  }

  void completeError(String packageDirectory, Object error) {
    _completers[packageDirectory]!.completeError(error);
  }
}

class _RecordingHttpOverrides extends HttpOverrides {
  _RecordingHttpOverrides(this._previous, this.createdClients);

  final HttpOverrides? _previous;
  final List<HttpClient> createdClients;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client =
        _previous?.createHttpClient(context) ?? super.createHttpClient(context);
    createdClients.add(client);
    return client;
  }
}
