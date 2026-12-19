import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/domain/models/identity.dart';
import 'package:mobile/domain/models/location.dart';
import 'package:mobile/domain/models/location_fix.dart';
import 'package:mobile/domain/models/offline_area.dart';
import 'package:mobile/domain/models/tracking.dart';
import 'package:mobile/features/map/presentation/flutter_map_renderer.dart';
import 'package:mobile/features/map/presentation/map_renderer.dart';
import 'package:mobile/presentation/material.dart';

import 'support/local_tiles.dart';

void main() {
  final owner = NodeId('a' * 64);

  LocationFix ownFix() => LocationFix(
    latitude: petrozavodskLatitude,
    longitude: petrozavodskLongitude,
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

  Future<ui.Image> decodeTileViaProvider(TileLayer layer, int x, int y) async {
    final image = layer.tileProvider.getImageWithCancelLoadingSupport(
      TileCoordinates(x, y, tileZoom),
      layer,
      // Тестовая загрузка без отмены: комплетер не завершается.
      Completer<void>().future,
    );
    final completer = Completer<ui.Image>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) => completer.complete(info.image),
      onError: (Object error, StackTrace? stackTrace) =>
          completer.completeError(error, stackTrace!),
    );
    final stream = image.resolve(ImageConfiguration.empty);
    stream.addListener(listener);
    try {
      return await completer.future.timeout(const Duration(seconds: 10));
    } finally {
      stream.removeListener(listener);
    }
  }

  Future<void> expectCenterPixel(
    ui.Image image,
    (int, int, int) expected,
  ) async {
    expect(image.width, 256);
    expect(image.height, 256);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(bytes, isNotNull);
    final offset = (128 * 256 + 128) * 4;
    expect(bytes!.getUint8(offset), expected.$1);
    expect(bytes.getUint8(offset + 1), expected.$2);
    expect(bytes.getUint8(offset + 2), expected.$3);
    expect(bytes.getUint8(offset + 3), 255);
  }

  void interceptHttpClientCreation(List<HttpClient> createdClients) {
    final previous = HttpOverrides.current;
    HttpOverrides.global = _RecordingHttpOverrides(previous, createdClients);
    addTearDown(() => HttpOverrides.global = previous);
  }

  testWidgets('тайлы читаются из каталога, декодируются и работают без сети', (
    tester,
  ) async {
    final directory = copyLocalTileFixtures();
    addTearDown(() => directory.deleteSync(recursive: true));
    final createdClients = <HttpClient>[];
    interceptHttpClientCreation(createdClients);

    final tapped = <(double, double)>[];
    await pumpTilesStable(
      tester,
      _MapHarness(
        FlutterMapRenderer(localTileDirectory: directory.path),
        MapScene(
          ownPoint: ownFix(),
          participants: [participant()],
          selection: GeoBounds.between(61.784, 34.352, 61.792, 34.365),
          onTap: (latitude, longitude) => tapped.add((latitude, longitude)),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Локальная подложка'), findsOneWidget);
    final tileLayer = tester.widget<TileLayer>(find.byType(TileLayer));
    expect(tileLayer.urlTemplate, '${directory.path}/{z}/{x}/{y}.png');
    expect(tileLayer.tileProvider.supportsCancelLoading, isTrue);

    // Доступные тайлы и отсутствующий край видны одновременно.
    expect(visibleRawTileImages(), findsWidgets);
    expect(find.text('Подложка недоступна'), findsWidgets);

    // Маркеры и выделение области отрисованы поверх подложки.
    expect(find.text('Вы'), findsOneWidget);
    expect(find.text('Патруль 7'), findsOneWidget);
    final polygonLayer = tester.widget<PolygonLayer>(find.byType(PolygonLayer));
    expect(polygonLayer.polygons.single.borderStrokeWidth, 3);

    // Изображение реально декодируется через провайдер рендерера.
    final (red, green, blue) = tileColor(tileZoom, centerTileX, centerTileY);
    await tester.runAsync(() async {
      final decoded = await decodeTileViaProvider(
        tileLayer,
        centerTileX,
        centerTileY,
      );
      await expectCenterPixel(decoded, (red, green, blue));
    });

    // Соседний тайл имеет собственное содержимое, а не копию первого.
    final (nextRed, nextGreen, nextBlue) = tileColor(
      tileZoom,
      centerTileX + 1,
      centerTileY,
    );
    await tester.runAsync(() async {
      final neighbour = await decodeTileViaProvider(
        tileLayer,
        centerTileX + 1,
        centerTileY,
      );
      final bytes = await neighbour.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      final offset = (128 * 256 + 128) * 4;
      expect(bytes!.getUint8(offset), nextRed);
      expect(bytes.getUint8(offset + 1), nextGreen);
      expect(bytes.getUint8(offset + 2), nextBlue);
    });

    // Ни одного обращения к сети за весь показ.
    expect(createdClients, isEmpty);

    // Удаление виджета не оставляет ошибок.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(createdClients, isEmpty);
  });

  testWidgets('отсутствующий и повреждённый тайл показывают заглушку', (
    tester,
  ) async {
    final directory = copyLocalTileFixtures(
      corruptedRelativePath: '14/$centerTileX/$centerTileY.png',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    File(
      '${directory.path}/14/${centerTileX + 1}/$centerTileY.png',
    ).deleteSync();
    final createdClients = <HttpClient>[];
    interceptHttpClientCreation(createdClients);

    await pumpTilesStable(
      tester,
      _MapHarness(
        FlutterMapRenderer(localTileDirectory: directory.path),
        MapScene(ownPoint: ownFix(), participants: const []),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Подложка недоступна'), findsWidgets);
    expect(visibleRawTileImages(), findsWidgets);
    expect(createdClients, isEmpty);

    // Повреждённый файл не декодируется: провайдер сообщает об ошибке.
    await tester.runAsync(() async {
      final completer = Completer<void>();
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) => completer.completeError(
          StateError('повреждённый тайл не должен декодироваться'),
        ),
        onError: (Object error, StackTrace? stackTrace) => completer.complete(),
      );
      final stream = FileImage(
        File('${directory.path}/14/$centerTileX/$centerTileY.png'),
      ).resolve(ImageConfiguration.empty);
      stream.addListener(listener);
      try {
        await completer.future.timeout(const Duration(seconds: 10));
      } finally {
        stream.removeListener(listener);
      }
    });
    expect(createdClients, isEmpty);
  });

  testWidgets('несуществующий каталог обрабатывается без падения', (
    tester,
  ) async {
    final absentPath = '${Directory.systemTemp.path}/local-tiles-p14-absent';
    final absent = Directory(absentPath);
    if (absent.existsSync()) absent.deleteSync(recursive: true);
    final createdClients = <HttpClient>[];
    interceptHttpClientCreation(createdClients);

    await pumpTilesStable(
      tester,
      _MapHarness(
        FlutterMapRenderer(localTileDirectory: absentPath),
        MapScene(ownPoint: ownFix(), participants: const []),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(TileLayer), findsOneWidget);
    expect(find.text('Подложка недоступна'), findsWidgets);
    expect(visibleRawTileImages(), findsNothing);
    expect(createdClients, isEmpty);
  });

  testWidgets('без каталога сохраняется режим «Карта без подложки»', (
    tester,
  ) async {
    await pumpTilesStable(
      tester,
      _MapHarness(
        const FlutterMapRenderer(),
        MapScene(ownPoint: ownFix(), participants: const []),
      ),
    );

    expect(find.byType(TileLayer), findsNothing);
    expect(find.text('Карта без подложки'), findsOneWidget);
    expect(find.text('Подложка недоступна'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('замена каталога не оставляет тайлов прежнего источника', (
    tester,
  ) async {
    final first = copyLocalTileFixtures();
    addTearDown(() => first.deleteSync(recursive: true));
    final second = Directory.systemTemp.createTempSync('local-tiles-empty-');
    addTearDown(() => second.deleteSync(recursive: true));

    final scene = MapScene(ownPoint: ownFix(), participants: const []);
    await pumpTilesStable(
      tester,
      _MapHarness(FlutterMapRenderer(localTileDirectory: first.path), scene),
    );
    expect(visibleRawTileImages(), findsWidgets);

    await pumpTilesStable(
      tester,
      _MapHarness(FlutterMapRenderer(localTileDirectory: second.path), scene),
    );
    expect(tester.takeException(), isNull);
    expect(visibleRawTileImages(), findsNothing);
    expect(find.text('Подложка недоступна'), findsWidgets);
  });

  testWidgets('нажатия маркера и карты доходят до сцены', (tester) async {
    final directory = copyLocalTileFixtures();
    addTearDown(() => directory.deleteSync(recursive: true));

    TrackedParticipant? tappedParticipant;
    final taps = <(double, double)>[];
    final scene = MapScene(
      ownPoint: ownFix(),
      participants: [participant()],
      selection: GeoBounds.between(61.784, 34.352, 61.792, 34.365),
      onTap: (latitude, longitude) => taps.add((latitude, longitude)),
      onParticipantTap: (entry) => tappedParticipant = entry,
    );
    // Нажатия проверяются без runAsync: таймеры flutter_map должны жить
    // в fake-зоне теста, подложке достаточно заглушек.
    await tester.pumpWidget(
      _MapHarness(
        FlutterMapRenderer(localTileDirectory: directory.path),
        scene,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Патруль 7'));
    await tester.pump();
    expect(tappedParticipant, isNotNull);
    expect(taps, isEmpty);

    // Пауза закрывает окно распознавания double-tap после первого нажатия.
    await tester.pump(const Duration(milliseconds: 350));

    // Нажатие по свободному месту карты передаёт координаты.
    final mapCenter = tester.getCenter(find.byType(FlutterMap));
    await tester.tapAt(mapCenter + const Offset(-150, 150));
    await tester.pump(const Duration(milliseconds: 300));
    expect(taps, hasLength(1));
    expect(taps.single.$1, closeTo(petrozavodskLatitude - 0.0086, 0.05));
    expect(taps.single.$2, closeTo(petrozavodskLongitude - 0.0182, 0.05));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'удаление карты во время загрузки не выводит ошибки тайлов глобально',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'local-tiles-p14-dispose-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      await tester.runAsync(() async {
        await tester.pumpWidget(
          _MapHarness(
            FlutterMapRenderer(localTileDirectory: directory.path),
            MapScene(ownPoint: ownFix(), participants: const []),
          ),
        );
        // Слой удаляется немедленно: запросы отсутствующих тайлов ещё в полёте.
        await tester.pumpWidget(const SizedBox.shrink());
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'пересоздание карты при смене позиции не выводит ошибки тайлов глобально',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'local-tiles-p14-rebuild-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final renderer = FlutterMapRenderer(localTileDirectory: directory.path);
      await tester.runAsync(() async {
        await tester.pumpWidget(
          _MapHarness(
            renderer,
            MapScene(ownPoint: null, participants: const []),
          ),
        );
        // Смена ключа FlutterMap пересоздаёт слой, пока запросы z2 в полёте.
        await tester.pumpWidget(
          _MapHarness(
            renderer,
            MapScene(ownPoint: ownFix(), participants: const []),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await tester.pump();
      });
      await tester.pumpAndSettle();
      expect(find.byType(TileLayer), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'отмена побеждает ошибку файла до окончания декодирования заглушки',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'local-tiles-p14-cancel-race-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final layer = await _extractTileLayer(tester, directory.path);
      final codec = _ProbeCodec();
      addTearDown(codec.dispose);
      await tester.runAsync(() async {
        final cancel = Completer<void>();
        final gate = Completer<ui.Codec>();
        final enteredDecode = Completer<void>();
        final provider = layer.tileProvider.getImageWithCancelLoadingSupport(
          const TileCoordinates(0, 0, 1),
          layer,
          cancel.future,
        );
        final key = await provider.obtainKey(ImageConfiguration.empty);
        // Проверка защищённого контракта загрузки провайдера напрямую;
        // прямой вызов loadImage — часть регрессионного сценария.
        // ignore: invalid_use_of_protected_member
        final stream = provider.loadImage(key, (buffer, {getTargetSize}) {
          buffer.dispose();
          enteredDecode.complete();
          return gate.future;
        });
        final listener = ImageStreamListener(
          (info, sync) {},
          onError: (Object error, StackTrace? stack) {},
        );
        stream.addListener(listener);
        cancel.complete();
        stream.removeListener(listener);
        await enteredDecode.future;
        // Окно, в котором поздняя ошибка чтения может прийти раньше
        // завершения декодирования заглушки.
        await Future<void>.delayed(const Duration(milliseconds: 200));
        gate.complete(codec);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('проигравший декодер освобождается после отмены готового тайла', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync(
      'local-tiles-p14-codec-',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/1/0/0.png');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(TileProvider.transparentImage);
    final layer = await _extractTileLayer(tester, directory.path);
    final codecs = <_ProbeCodec>[];
    addTearDown(() {
      for (final codec in codecs) {
        codec.dispose();
      }
    });
    await tester.runAsync(() async {
      final cancel = Completer<void>();
      final provider = layer.tileProvider.getImageWithCancelLoadingSupport(
        const TileCoordinates(0, 0, 1),
        layer,
        cancel.future,
      );
      final key = await provider.obtainKey(ImageConfiguration.empty);
      // Проверка защищённого контракта загрузки провайдера напрямую;
      // прямой вызов loadImage — часть регрессионного сценария.
      // ignore: invalid_use_of_protected_member
      provider.loadImage(key, (buffer, {getTargetSize}) async {
        buffer.dispose();
        final codec = _ProbeCodec();
        codecs.add(codec);
        return codec;
      });
      while (codecs.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
      cancel.complete();
      while (codecs.length < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    expect(
      codecs.last.disposed,
      isTrue,
      reason: 'Второй Codec не передан потребителю и должен быть освобождён',
    );
  });
}

class _ProbeCodec implements ui.Codec {
  bool disposed = false;

  @override
  int get frameCount => 1;

  @override
  int get repetitionCount => 0;

  @override
  Future<ui.FrameInfo> getNextFrame() =>
      throw StateError('Кадры в этой проверке не запрашиваются');

  @override
  void dispose() {
    disposed = true;
  }
}

Future<TileLayer> _extractTileLayer(WidgetTester tester, String path) async {
  late TileLayer layer;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) {
          final map =
              FlutterMapRenderer(localTileDirectory: path).build(
                    context,
                    const MapScene(ownPoint: null, participants: []),
                  )
                  as ClipRRect;
          layer = (map.child as FlutterMap).children
              .whereType<TileLayer>()
              .single;
          return const SizedBox.shrink();
        },
      ),
    ),
  );
  return layer;
}

class _MapHarness extends StatelessWidget {
  const _MapHarness(this.renderer, this.scene);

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
