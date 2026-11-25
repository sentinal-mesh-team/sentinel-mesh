import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:mobile/app/sentinel_app.dart';
import 'package:mobile/data/demo/demo_mvp_repositories.dart';
import 'package:mobile/domain/models/offline_area.dart';
import 'package:mobile/presentation/material.dart';

void main() {
  test('географический прямоугольник и оценка размера', () {
    final bounds = GeoBounds.between(61.80, 34.38, 61.77, 34.33);
    expect(bounds.south, 61.77);
    expect(bounds.north, 61.80);
    expect(bounds.west, 34.33);
    expect(bounds.east, 34.38);
    expect(bounds.estimatedBytes, greaterThan(0));
  });

  test('демо-загрузка показывает прогресс и область можно удалить', () async {
    final repository = DemoOfflineMapsRepository();
    final bounds = GeoBounds.between(61.78, 34.34, 61.80, 34.38);
    final states = <double>[];
    final subscription = repository.watch().listen((state) {
      if (state.progress != null) states.add(state.progress!);
    });
    await repository.downloadDemo(bounds);
    await Future<void>.delayed(Duration.zero);
    expect(states, contains(0));
    expect(states, contains(1));
    expect((await repository.watch().first).areas, hasLength(1));
    await repository.delete('Область 1');
    expect((await repository.watch().first).areas, isEmpty);
    await subscription.cancel();
    await repository.dispose();
  });

  testWidgets('навигация и демо-управление сетью', (tester) async {
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    expect(find.text('ДЕМО · схема без тайлов'), findsOneWidget);

    await tester.tap(find.text('Сеть'));
    await tester.pumpAndSettle();
    expect(find.text('Mesh выключен'), findsOneWidget);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(find.text('Mesh включён'), findsOneWidget);
    expect(find.textContaining('Обнаруженные участники · 3'), findsOneWidget);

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

  testWidgets('выбор области двумя касаниями и демо-загрузка', (tester) async {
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
    await tester.tap(find.text('Имитировать загрузку'));
    for (var i = 0; i < 22; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.pumpAndSettle();
    expect(find.text('Область 1'), findsOneWidget);
    await tester.tap(find.byTooltip('Удалить демо-область'));
    await tester.pumpAndSettle();
    expect(find.text('Область 1'), findsNothing);
  });
}
