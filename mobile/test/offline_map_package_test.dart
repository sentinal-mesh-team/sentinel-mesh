import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/data/file_offline_map_package_loader.dart';
import 'package:mobile/domain/repositories/offline_map_package_loader.dart';

import 'support/offline_package.dart';

void main() {
  const loader = FileOfflineMapPackageLoader();

  Future<OfflineMapPackageFailure> loadFailure(String path) async {
    try {
      await loader.load(path);
    } on OfflineMapPackageFailure catch (failure) {
      return failure;
    }
    fail('загрузка пакета должна завершиться отказом');
  }

  test('валидный пакет читается и сохраняет метаданные', () async {
    final directory = buildOfflinePackage();
    addTearDown(() => directory.deleteSync(recursive: true));

    final package = await loader.load(directory.path);

    expect(package.name, 'petrozavodsk-center');
    expect(package.attribution, '© OpenStreetMap contributors');
    expect(package.license, 'ODbL 1.0');
    expect(package.bounds.west, 34.32);
    expect(package.bounds.south, 61.775);
    expect(package.bounds.east, 34.40);
    expect(package.bounds.north, 61.805);
    expect(package.minZoom, 12);
    expect(package.maxZoom, 16);
    expect(package.tileCount, 299);
  });

  test('синтетическое покрытие совпадает с расчётом P1.7: 299 тайлов', () {
    final directory = buildOfflinePackage();
    addTearDown(() => directory.deleteSync(recursive: true));

    final tiles = Directory(
      '${directory.path}/tiles',
    ).listSync(recursive: true).whereType<File>().toList();
    expect(tiles, hasLength(299));
    // Крайние тайлы из таблицы покрытия.
    expect(
      File('${directory.path}/tiles/12/2438/1147.png').existsSync(),
      isTrue,
    );
    expect(
      File('${directory.path}/tiles/12/2439/1147.png').existsSync(),
      isTrue,
    );
    expect(
      File('${directory.path}/tiles/16/39015/18355.png').existsSync(),
      isTrue,
    );
    expect(
      File('${directory.path}/tiles/16/39030/18367.png').existsSync(),
      isTrue,
    );
    // За границами покрытия тайлов нет.
    expect(
      File('${directory.path}/tiles/16/39031/18367.png').existsSync(),
      isFalse,
    );
    expect(
      File('${directory.path}/tiles/16/39015/18354.png').existsSync(),
      isFalse,
    );
    expect(
      File('${directory.path}/tiles/12/2437/1147.png').existsSync(),
      isFalse,
    );
  });

  test('неизвестные дополнительные поля не мешают отрисовке', () async {
    final directory = buildOfflinePackage(
      overrides: {
        'source': {'provider': 'Geofabrik'},
        'tools': {'qgis': '3.44'},
        'style': 'v1',
        'unknown_field': 42,
      },
    );
    addTearDown(() => directory.deleteSync(recursive: true));

    final package = await loader.load(directory.path);
    expect(package.name, 'petrozavodsk-center');
  });

  test('обязательные строковые поля проверяются', () async {
    for (final field in ['name', 'attribution', 'license']) {
      final directory = buildOfflinePackage(removeFields: {field});
      addTearDown(() => directory.deleteSync(recursive: true));
      final failure = await loadFailure(directory.path);
      expect(failure.kind, OfflineMapPackageFailureKind.manifestCorrupted);
      expect(failure.message, contains(field));
    }
  });

  test('пустые и нестроковые значения полей отклоняются', () async {
    for (final value in ['   ', '', 5]) {
      final directory = buildOfflinePackage(overrides: {'name': value});
      addTearDown(() => directory.deleteSync(recursive: true));
      final failure = await loadFailure(directory.path);
      expect(failure.kind, OfflineMapPackageFailureKind.manifestCorrupted);
    }
  });

  test('неподдерживаемый формат, проекция, схема или размер тайла', () async {
    final cases = <String, Object?>{
      'format': 'pmtiles',
      'crs': 'EPSG:4326',
      'scheme': 'tms',
      'tile_size': 512,
    };
    for (final entry in cases.entries) {
      final directory = buildOfflinePackage(
        overrides: {entry.key: entry.value},
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final failure = await loadFailure(directory.path);
      expect(failure.kind, OfflineMapPackageFailureKind.unsupportedFormat);
      expect(failure.message, contains('XYZ-PNG'));
    }
  });

  test('недопустимые диапазоны масштабов отклоняются', () async {
    final cases = [
      <String, Object?>{'minzoom': -1},
      <String, Object?>{'maxzoom': 26},
      <String, Object?>{'minzoom': 17, 'maxzoom': 16},
      <String, Object?>{'minzoom': 12.5},
      <String, Object?>{'maxzoom': '16'},
    ];
    for (final overrides in cases) {
      final directory = buildOfflinePackage(overrides: overrides);
      addTearDown(() => directory.deleteSync(recursive: true));
      final failure = await loadFailure(directory.path);
      expect(failure.kind, OfflineMapPackageFailureKind.manifestCorrupted);
    }
  });

  test('tile_count должен быть положительным целым', () async {
    for (final value in [0, -5, 12.5, '299']) {
      final directory = buildOfflinePackage(overrides: {'tile_count': value});
      addTearDown(() => directory.deleteSync(recursive: true));
      final failure = await loadFailure(directory.path);
      expect(failure.kind, OfflineMapPackageFailureKind.manifestCorrupted);
    }
  });

  test('границы пакета проверяются по порядку и диапазону', () async {
    final cases = <Map<String, Object?>, String>{
      {
        'bbox_wsen': [34.32, 61.775, 34.40],
      }: 'четыре числа',
      {
        'bbox_wsen': [34.32, 'юг', 34.40, 61.805],
      }: 'четыре числа',
      {
        'bbox_wsen': [34.32, 61.775, 34.40, 61.805, 1],
      }: 'четыре числа',
      {
        'bbox_wsen': [181, 61.775, 34.40, 61.805],
      }: 'WGS84',
      {
        'bbox_wsen': [-180.5, 61.775, 34.40, 61.805],
      }: 'WGS84',
      {
        'bbox_wsen': [34.32, 85.06, 34.40, 86.0],
      }: 'WGS84',
      {
        'bbox_wsen': [34.32, -85.2, 34.40, 61.805],
      }: 'WGS84',
      {
        'bbox_wsen': [34.32, 61.775, 34.40, 85.06],
      }: 'WGS84',
      {
        'bbox_wsen': [34.40, 61.775, 34.32, 61.805],
      }: 'антимеридиан',
      {
        'bbox_wsen': [170, 61.775, -170, 61.805],
      }: 'антимеридиан',
      {
        'bbox_wsen': [34.32, 61.805, 34.40, 61.775],
      }: 'вырождены',
    };
    for (final entry in cases.entries) {
      final directory = buildOfflinePackage(overrides: entry.key);
      addTearDown(() => directory.deleteSync(recursive: true));
      final failure = await loadFailure(directory.path);
      expect(failure.kind, OfflineMapPackageFailureKind.manifestCorrupted);
      expect(
        failure.message,
        contains(entry.value),
        reason: 'манифест ${entry.key}',
      );
    }
  });

  test(
    'отсутствующий манифест и некорректный JSON — manifestCorrupted',
    () async {
      final withoutManifest = buildOfflinePackage(manifest: {});
      File('${withoutManifest.path}/manifest.json').deleteSync();
      addTearDown(() => withoutManifest.deleteSync(recursive: true));
      final missingFailure = await loadFailure(withoutManifest.path);
      expect(
        missingFailure.kind,
        OfflineMapPackageFailureKind.manifestCorrupted,
      );
      expect(missingFailure.message, contains('manifest.json'));

      final broken = buildOfflinePackage(manifestText: '{"name": "обрезанный');
      addTearDown(() => broken.deleteSync(recursive: true));
      final brokenFailure = await loadFailure(broken.path);
      expect(
        brokenFailure.kind,
        OfflineMapPackageFailureKind.manifestCorrupted,
      );
      expect(brokenFailure.message, contains('JSON'));

      final notObject = buildOfflinePackage(manifestText: '["пакет"]');
      addTearDown(() => notObject.deleteSync(recursive: true));
      final notObjectFailure = await loadFailure(notObject.path);
      expect(
        notObjectFailure.kind,
        OfflineMapPackageFailureKind.manifestCorrupted,
      );
    },
  );

  test(
    'неудачное чтение манифеста не выходит необработанным исключением',
    () async {
      final directory = buildOfflinePackage();
      final manifest = File('${directory.path}/manifest.json');
      manifest.writeAsStringSync('{\n"unclosed": [1, 2');
      addTearDown(() => directory.deleteSync(recursive: true));
      final failure = await loadFailure(directory.path);
      expect(failure.kind, OfflineMapPackageFailureKind.manifestCorrupted);
    },
  );

  test(
    'отсутствующий и файловый каталог тайлов — tilesDirectoryMissing',
    () async {
      final withoutTiles = buildOfflinePackage(withTiles: false);
      addTearDown(() => withoutTiles.deleteSync(recursive: true));
      final missingFailure = await loadFailure(withoutTiles.path);
      expect(
        missingFailure.kind,
        OfflineMapPackageFailureKind.tilesDirectoryMissing,
      );
      expect(missingFailure.message, contains('tiles/'));

      final fileAsTiles = buildOfflinePackage(withTiles: false);
      addTearDown(() => fileAsTiles.deleteSync(recursive: true));
      File('${fileAsTiles.path}/tiles').writeAsStringSync('не каталог');
      final fileFailure = await loadFailure(fileAsTiles.path);
      expect(
        fileFailure.kind,
        OfflineMapPackageFailureKind.tilesDirectoryMissing,
      );
    },
  );

  test('отсутствующий корень пакета — packageNotFound', () async {
    final absentPath =
        '${Directory.systemTemp.path}/offline-package-p19-absent-${DateTime.now().microsecondsSinceEpoch}';
    final failure = await loadFailure(absentPath);
    expect(failure.kind, OfflineMapPackageFailureKind.packageNotFound);
    expect(failure.message, contains('не найден'));
  });
}
