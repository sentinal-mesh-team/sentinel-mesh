import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/presentation/material.dart';
import 'package:mobile/app/app_dependencies.dart';
import 'package:mobile/app/sentinel_app.dart';
import 'package:mobile/application/chats_controller.dart';
import 'package:mobile/data/demo/demo_data.dart';
import 'package:mobile/domain/models/location.dart';
import 'package:mobile/domain/models/network.dart';

Future<AppDependencies> mount(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  ThemeMode mode = ThemeMode.light,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  final app = AppDependencies.demo(clock: () => DateTime(2026, 11, 19, 9, 41));
  app.themeMode.value = mode;
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('capture'),
      child: MyApp(dependencies: app),
    ),
  );
  await tester.pumpAndSettle();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await app.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  return app;
}

Future<void> tab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}

Future<void> capture(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('CAPTURE_SCREENS')) {
    return;
  }
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('build/previews/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('all root screens and modal flows in ${mode.name}', (
      tester,
    ) async {
      final app = await mount(tester, mode: mode);
      expect(find.text('Артём'), findsOneWidget);
      await capture(tester, '01-chats-${mode.name}');
      await tester.tap(find.byTooltip('Новый чат'));
      await tester.pumpAndSettle();
      expect(find.text('Выберите участника'), findsOneWidget);
      await capture(tester, '05-new-chat-${mode.name}');
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Артём'));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('Подойду через 10 минут'), findsOneWidget);
      await capture(tester, '02-conversation-${mode.name}');
      await tester.enterText(
        find.byKey(const ValueKey('message-input')),
        'Уже на месте',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Отправить сообщение'));
      await tester.pumpAndSettle();
      expect(find.text('Уже на месте'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tab(tester, 'Карта');
      await capture(tester, '04-map-${mode.name}');
      await tester.tap(find.bySemanticsLabel('Позиция Артём'));
      await tester.pumpAndSettle();
      expect(find.text('Последняя полученная позиция'), findsOneWidget);
      await capture(tester, '06-participant-${mode.name}');
      await tester.tap(find.byTooltip('Закрыть карточку'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Поделиться'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Начать передачу'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Артём'));
      await tester.tap(find.text('15 минут'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Начать передачу'));
      await capture(tester, '07-share-${mode.name}');
      await tester.tap(find.text('Начать передачу'));
      await tester.pumpAndSettle();
      expect(find.text('Передача позиции включена'), findsOneWidget);
      await capture(tester, '08-sharing-${mode.name}');
      await tab(tester, 'Сеть');
      await capture(tester, '03-network-${mode.name}');
      await tester.tap(find.byTooltip('Предпросмотр уведомлений'));
      await tester.pumpAndSettle();
      await capture(tester, '12-notifications-${mode.name}');
      await tester.tap(find.text('Остановить геопередачу'));
      await tester.pumpAndSettle();
      expect(app.map.activeSession, isNull);
      expect(app.mesh.state.enabled, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('missing map, denied GPS and stale point remain usable', (
    tester,
  ) async {
    final app = await mount(tester);
    await tab(tester, 'Карта');
    app.preview!.map.setDemoAvailable(false);
    await tester.pumpAndSettle();
    expect(find.text('Координаты можно отправить без карты'), findsOneWidget);
    await capture(tester, '09-no-map');
    app.preview!.map.setDemoAvailable(true);
    app.preview!.location.setAccess(LocationAccess.denied);
    await tester.pumpAndSettle();
    expect(find.text('Нет доступа к геолокации'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Позиция Мария'));
    await tester.pumpAndSettle();
    expect(
      find.text('Эта точка не подтверждает, где участник находится сейчас.'),
      findsOneWidget,
    );
    await capture(tester, '10-no-gps-stale');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'historical location opens original fix, without bottom navigation',
    (tester) async {
      final app = await mount(tester);
      final fix = app.map.location.ownPoint!;
      await app.map.share({DemoData.artem.id}, ShareMode.once, 'point-test');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Артём'));
      await tester.pumpAndSettle();
      await capture(tester, '11-location-message');
      await tester.tap(find.text('Открыть карту'));
      await tester.pumpAndSettle();
      expect(find.text(fix.coordinates), findsOneWidget);
      expect(find.text('Историческое место из сообщения'), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('chat failure retains draft; loading, empty and error states', (
    tester,
  ) async {
    final app = await mount(tester);
    app.chats.setPreview(ChatsPreview.empty);
    await tester.pumpAndSettle();
    expect(find.text('Начните общение'), findsOneWidget);
    app.chats.setPreview(ChatsPreview.error);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Повторить'));
    await tester.pumpAndSettle();
    app.chats.setPreview(ChatsPreview.loading);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    app.chats.setPreview(ChatsPreview.normal);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Артём'));
    await tester.pumpAndSettle();
    app.preview!.chats.failNextWrite = true;
    await tester.enterText(find.byType(TextField), 'Сохранённый черновик');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить сообщение'));
    await tester.pumpAndSettle();
    expect(
      find.text('Не удалось сохранить сообщение. Черновик сохранён.'),
      findsOneWidget,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Сохранённый черновик',
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Артём'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Сохранённый черновик',
    );
  });

  testWidgets(
    'small screen, large text, unavailable radio and theme controls',
    (tester) async {
      final app = await mount(tester, size: const Size(320, 568));
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tab(tester, 'Карта');
      await tester.ensureVisible(find.text('Поделиться'));
      await tester.tap(find.text('Поделиться'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Отмена'));
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      await tab(tester, 'Сеть');
      app.preview!.mesh.setRadio(RadioStatus.permissionDenied);
      await tester.pumpAndSettle();
      expect(find.text('Нет разрешения на поиск устройств'), findsOneWidget);
      await tester.tap(find.byTooltip('Оформление и состояния'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Тёмная'));
      await tester.pumpAndSettle();
      expect(app.themeMode.value, ThemeMode.dark);
      expect(tester.takeException(), isNull);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    },
  );
}
