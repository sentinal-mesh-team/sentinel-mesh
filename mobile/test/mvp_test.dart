import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:mobile/app/app_dependencies.dart';
import 'package:mobile/app/sentinel_app.dart';
import 'package:mobile/domain/models/offline_area.dart';
import 'package:mobile/features/map/presentation/flutter_map_renderer.dart';
import 'package:mobile/presentation/material.dart';

import 'demo_mvp_repositories.dart';
import 'support/local_tiles.dart';
import 'support/offline_package.dart';

void main() {
  test('географический прямоугольник и оценка размера', () {
    final bounds = GeoBounds.between(61.80, 34.38, 61.77, 34.33);
    expect(bounds.south, 61.77);
    expect(bounds.north, 61.80);
    expect(bounds.west, 34.33);
    expect(bounds.east, 34.38);
  });

  test('демо-загрузка показывает прогресс и область можно удалить', () async {
    final repository = DemoOfflineMapsRepository();
    final bounds = GeoBounds.between(61.78, 34.34, 61.80, 34.38);
    final states = <double>[];
    final subscription = repository.watch().listen((state) {
      if (state.progress != null) states.add(state.progress!);
    });
    await repository.download(bounds);
    await Future<void>.delayed(Duration.zero);
    expect(states, contains(0));
    expect(states, contains(1));
    expect((await repository.watch().first).areas, hasLength(1));
    await repository.delete('Область 1');
    expect((await repository.watch().first).areas, isEmpty);
    await subscription.cancel();
    await repository.dispose();
  });

  testWidgets('production: навигация, пустая сеть и настройки', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    expect(find.text('Карта без подложки'), findsOneWidget);
    expect(find.byType(TileLayer), findsNothing);
    expect(find.textContaining('Участники · 0'), findsOneWidget);
    expect(find.text('61.78930, 34.35910'), findsNothing);

    await tester.tap(find.text('Сеть'));
    await tester.pumpAndSettle();
    expect(find.text('Mesh недоступен'), findsOneWidget);
    expect(find.textContaining('Обнаруженные участники · 0'), findsOneWidget);
    expect(
      find.text('Сеть недоступна: транспорт не подключён'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<SwitchListTile>(find.byType(SwitchListTile).first)
          .onChanged,
      isNull,
    );

    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Go Core не подключён'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('Оформление'), findsOneWidget);
    await tester.tap(find.text('Тёмная'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
  });

  testWidgets('production подключает каталог локальных тайлов к карте', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final directory = copyLocalTileFixtures();
    addTearDown(() => directory.deleteSync(recursive: true));
    final dependencies = AppDependencies.production(
      localTileDirectory: directory.path,
    );
    addTearDown(dependencies.dispose);
    expect(
      (dependencies.mapRenderer as FlutterMapRenderer).localTileDirectory,
      directory.path,
    );

    await tester.pumpWidget(MyApp(dependencies: dependencies));
    await tester.pumpAndSettle();
    // go_router сохраняет активную вкладку между тестами: на вкладке карты
    // совпадут подпись навигации и заголовок, на других — только подпись.
    final mapTab = find.text('Карта');
    if (mapTab.evaluate().length == 1) {
      await tester.tap(mapTab);
      await tester.pumpAndSettle();
    }
    await pumpTilesStable(tester, MyApp(dependencies: dependencies));
    expect(tester.takeException(), isNull);
    expect(find.byType(TileLayer), findsOneWidget);
    final tileLayer = tester.widget<TileLayer>(find.byType(TileLayer));
    expect(tileLayer.urlTemplate, '${directory.path}/{z}/{x}/{y}.png');
    expect(tileLayer.tileProvider.supportsCancelLoading, isTrue);
    expect(find.text('Локальная подложка'), findsOneWidget);
    // Фикстуры покрывают z14 вокруг Петрозаводска; на z2 их нет, поэтому
    // подложка честно помечена недоступной. Реальное чтение и декодирование
    // тайлов проверяет flutter_map_renderer_test.dart через провайдер.
    expect(find.text('Подложка недоступна'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'production подключает офлайн-пакет с манифестом к обоим экранам карты',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final package = buildOfflinePackage();
      addTearDown(() => package.deleteSync(recursive: true));
      final createdClients = <HttpClient>[];
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = _RecordingHttpOverrides(
        previousOverrides,
        createdClients,
      );
      addTearDown(() => HttpOverrides.global = previousOverrides);

      final dependencies = AppDependencies.production(
        localMapPackageDirectory: package.path,
      );
      addTearDown(dependencies.dispose);
      final renderer = dependencies.mapRenderer as FlutterMapRenderer;
      expect(renderer.localMapPackageDirectory, package.path);
      expect(renderer.localTileDirectory, isNull);

      await tester.pumpWidget(MyApp(dependencies: dependencies));
      // Чтение манифеста — реальный файловый ввод-вывод: fake-таймеры
      // pumpAndSettle его не продвигают, готовность экрана ждём в реальной
      // зоне.
      await waitForPackageScreen(tester);
      // go_router сохраняет активную вкладку между тестами: на вкладке карты
      // совпадут подпись навигации и заголовок, на других — только подпись.
      final mapTab = find.text('Карта');
      if (mapTab.evaluate().length == 1) {
        await tester.tap(mapTab);
        await tester.pumpAndSettle();
      }
      await pumpTilesStable(tester, MyApp(dependencies: dependencies));
      expect(tester.takeException(), isNull);
      final tileLayer = tester.widget<TileLayer>(find.byType(TileLayer));
      expect(tileLayer.urlTemplate, '${package.path}/tiles/{z}/{x}/{y}.png');
      expect(tileLayer.minNativeZoom, 12);
      expect(tileLayer.maxNativeZoom, 16);
      expect(find.text('Локальная подложка'), findsOneWidget);
      expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
      expect(find.text('ODbL 1.0'), findsOneWidget);
      // Центр пакета декодирован; соседние тайлы за пределами покрытия
      // честно помечены недоступными.
      expect(visibleRawTileImages(), findsWidgets);
      expect(find.text('Подложка недоступна'), findsWidgets);

      // Экран офлайн-областей открывает пакет отдельным загрузчиком.
      await tester.tap(find.text('Офлайн'));
      await waitForPackageScreen(tester);
      expect(find.byType(TileLayer), findsOneWidget);
      expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
      expect(createdClients, isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(createdClients, isEmpty);
    },
  );

  testWidgets('выбор области не создаёт фиктивную загрузку', (tester) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Офлайн'));
    await tester.pumpAndSettle();
    expect(find.text('Коснитесь первого угла на карте'), findsOneWidget);
    final map = tester.getRect(find.byType(FlutterMap));
    await tester.tapAt(
      Offset(map.left + map.width * .3, map.top + map.height * .3),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('Коснитесь противоположного угла'), findsOneWidget);
    await tester.tapAt(
      Offset(map.left + map.width * .7, map.top + map.height * .7),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.text('Выбрана прямоугольная область'), findsOneWidget);
    expect(find.text('Загрузка недоступна'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Загрузка недоступна'),
          )
          .onPressed,
      isNull,
    );
    expect(find.text('Область 1'), findsNothing);
  });
}

/// Ждёт в реальной зоне готовности экрана пакета: появился TileLayer после
/// реального файлового чтения манифеста.
Future<void> waitForPackageScreen(WidgetTester tester) async {
  await tester.runAsync(() async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 100));
      if (find.byType(TileLayer).evaluate().isNotEmpty) return;
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  });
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
