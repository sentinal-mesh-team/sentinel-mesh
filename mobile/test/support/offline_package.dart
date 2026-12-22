import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Константы тестового офлайн-пакета: границы и диапазон масштабов центра
/// Петрозаводска соответствуют предложению P1.7
/// (`docs/maps/offline-map-source.md`).
const Map<String, Object?> offlinePackageManifest = {
  'name': 'petrozavodsk-center',
  'format': 'xyz-png',
  'bbox_wsen': [34.32, 61.775, 34.40, 61.805],
  'crs': 'EPSG:3857',
  'scheme': 'xyz',
  'tile_size': 256,
  'minzoom': 12,
  'maxzoom': 16,
  'tile_count': 299,
  'attribution': '© OpenStreetMap contributors',
  'license': 'ODbL 1.0',
};

/// Пишет во временный каталог распакованный пакет: манифест и синтетические
/// тайлы z12–16, покрывающие границы пакета полными тайлами. Прототип PNG
/// берётся из `test/fixtures/local_tiles/`; каталог удаляет вызывающий.
///
/// - `manifest` — заменить эталонный манифест целиком;
/// - `removeFields`/`overrides` — аккумулировать правки поверх эталона;
/// - `manifestText` — записать произвольный текст вместо JSON;
/// - `withTiles: false` — не создавать каталог `tiles/`;
/// - `tilesMaxZoom`/`tileLimit` — ограничить синтетическое покрытие.
Directory buildOfflinePackage({
  Map<String, Object?>? manifest,
  Set<String> removeFields = const {},
  Map<String, Object?> overrides = const {},
  String? manifestText,
  bool withTiles = true,
  int tilesMaxZoom = 16,
  int? tileLimit,
}) {
  final temp = Directory.systemTemp.createTempSync('offline-package-p19-');
  final source = Map<String, Object?>.of(manifest ?? offlinePackageManifest);
  for (final field in removeFields) {
    source.remove(field);
  }
  source.addAll(overrides);
  final text =
      manifestText ?? const JsonEncoder.withIndent('  ').convert(source);
  File('${temp.path}/manifest.json').writeAsStringSync('$text\n');
  if (withTiles) {
    final prototype = Directory('test/fixtures/local_tiles')
        .listSync(recursive: true)
        .whereType<File>()
        .firstWhere((file) => file.path.endsWith('.png'));
    var written = 0;
    for (final zoom in const [12, 13, 14, 15, 16]) {
      if (zoom > tilesMaxZoom) continue;
      final (xMin, yMin, xMax, yMax) = _tileCover(zoom);
      for (var x = xMin; x <= xMax; x++) {
        for (var y = yMin; y <= yMax; y++) {
          if (tileLimit != null && written >= tileLimit) return temp;
          final target = File('${temp.path}/tiles/$zoom/$x/$y.png');
          target.parent.createSync(recursive: true);
          prototype.copySync(target.path);
          written++;
        }
      }
    }
  }
  return temp;
}

/// Покрытие границ пакета полными тайлами XYZ на масштабе `zoom`:
/// возвращается `(xMin, yMin, xMax, yMax)`.
(int, int, int, int) _tileCover(int zoom) {
  final n = pow(2, zoom).toInt();
  double xOf(double longitude) => (longitude + 180) / 360 * n;
  double yOf(double latitude) {
    final radians = latitude * pi / 180;
    return (1 - log(tan(radians) + 1 / cos(radians)) / pi) / 2 * n;
  }

  final xMin = xOf(34.32).floor();
  final xMax = xOf(34.40).floor();
  final yMin = yOf(61.805).floor();
  final yMax = yOf(61.775).floor();
  return (xMin, yMin, xMax, yMax);
}
