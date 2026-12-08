import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:mobile/app/sentinel_app.dart';
import 'package:mobile/domain/models/offline_area.dart';
import 'package:mobile/presentation/material.dart';

import 'demo_mvp_repositories.dart';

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
    expect(find.textContaining('Участники · 0'), findsOneWidget);
    expect(find.text('61.78930, 34.35910'), findsNothing);

    await tester.tap(find.text('Сеть'));
    await tester.pumpAndSettle();
    expect(find.text('Mesh недоступен'), findsOneWidget);
    expect(find.textContaining('Обнаруженные участники · 0'), findsOneWidget);
    expect(
      find.text('Сеть недоступна: транспорт не реализован'),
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
