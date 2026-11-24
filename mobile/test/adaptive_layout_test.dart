import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/app/sentinel_app.dart';
import 'package:mobile/presentation/material.dart';

void main() {
  const cases = <(String, Size, bool)>[
    ('узкий телефон, портрет', Size(320, 568), false),
    ('телефон, альбомная ориентация', Size(568, 320), false),
    ('планшет, портрет', Size(800, 1280), true),
    ('планшет, альбомная ориентация', Size(1280, 800), true),
    ('ноутбук', Size(1440, 900), true),
    ('большой монитор', Size(1920, 1080), true),
  ];

  for (final (name, size, rail) in cases) {
    testWidgets('адаптивность: $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MyApp());
      await tester.pumpAndSettle();
      final navigation = rail
          ? find.byType(NavigationRail)
          : find.byType(NavigationBar);
      expect(navigation, findsOneWidget);

      for (final label in ['Карта', 'Офлайн', 'Сеть', 'Настройки']) {
        await tester.tap(
          find.descendant(of: navigation, matching: find.text(label)),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('смена ориентации сохраняет маршрут и меняет навигацию', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1280);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('Офлайн'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Офлайн-карты'), findsOneWidget);

    tester.view.physicalSize = const Size(568, 320);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      1,
    );
    expect(tester.takeException(), isNull);
  });
}
