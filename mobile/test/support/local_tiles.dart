import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Константы и помощники хостовых тестов локальной подложки.
/// Фикстуры: `test/fixtures/local_tiles/14/<x>/<y>.png`, состав описан
/// в [README](../fixtures/local_tiles/README.md).

const int tileZoom = 14;
const int centerTileX = 9755;
const int centerTileY = 4590;
const double petrozavodskLatitude = 61.7893;
const double petrozavodskLongitude = 34.3591;

/// Детерминированный цвет тайла; формула обязана совпадать с README.
(int, int, int) tileColor(int zoom, int x, int y) =>
    ((x * 29 + zoom * 7) % 256, (y * 37) % 256, 160);

/// Копирует PNG-фикстуры во временный каталог; `corruptedRelativePath`
/// перезаписывается байтами, не являющимися PNG. Каталог удаляет вызывающий.
Directory copyLocalTileFixtures({String? corruptedRelativePath}) {
  final temp = Directory.systemTemp.createTempSync('local-tiles-p14-');
  final source = Directory('test/fixtures/local_tiles');
  for (final entity in source.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.png')) continue;
    final relative = entity.path.substring(source.path.length + 1);
    final target = File('${temp.path}/$relative');
    target.parent.createSync(recursive: true);
    entity.copySync(target.path);
  }
  if (corruptedRelativePath != null) {
    File(
      '${temp.path}/$corruptedRelativePath',
    ).writeAsBytesSync('это не PNG'.codeUnits);
  }
  return temp;
}

/// Тайлы, реально показанные на экране, плюс заглушки недоступных участков.
int displayedTiles(WidgetTester tester) =>
    find
        .byWidgetPredicate(
          (widget) =>
              widget is RawImage &&
              widget.image != null &&
              widget.image!.width == 256,
        )
        .evaluate()
        .length +
    find.text('Подложка недоступна').evaluate().length;

/// Показывает виджет и в реальном времени ждёт завершения файловых
/// загрузок тайлов: счётчик показанных тайлов и заглушек стабилен.
///
/// Виджет создаётся внутри runAsync: декодирование изображений требует
/// реального событийного цикла. Обратные вызовы нажатий flutter_map при
/// этом живут на таймерах реальной зоны — тесты нажатий используют
/// обычный pump без runAsync.
Future<void> pumpTilesStable(WidgetTester tester, Widget child) async {
  var stableChecks = 0;
  var lastCount = -1;
  await tester.runAsync(() async {
    await tester.pumpWidget(child);
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 100));
      final count = displayedTiles(tester);
      if (count > 0 && count == lastCount) {
        stableChecks++;
        if (stableChecks >= 3) break;
      } else {
        stableChecks = 0;
        lastCount = count;
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  });
  await tester.pumpAndSettle();
}

/// Поиск тайлов, показанных на экране как декодированные изображения 256×256.
Finder visibleRawTileImages() => find.byWidgetPredicate(
  (widget) =>
      widget is RawImage && widget.image != null && widget.image!.width == 256,
);
