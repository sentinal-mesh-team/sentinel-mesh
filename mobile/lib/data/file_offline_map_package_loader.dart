import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../domain/models/offline_map_package.dart';
import '../domain/repositories/offline_map_package_loader.dart';

/// Читает распакованный офлайн-пакет из файловой системы: проверяет корень,
/// читает и проверяет `manifest.json`, проверяет наличие каталога `tiles/`.
///
/// Полный пересчёт тайлов и проверка `SHA256SUMS` в прототип не входят:
/// отдельные отсутствующие и повреждённые PNG обрабатывает рендерер.
final class FileOfflineMapPackageLoader implements OfflineMapPackageLoader {
  const FileOfflineMapPackageLoader();

  /// Допустимая широта тайлов Web Mercator (проекция заканчивается около
  /// ±85,0511°).
  static const _maxMercatorLatitude = 85.05112878;

  @override
  Future<OfflineMapPackage> load(String packageDirectory) async {
    final rootType = FileSystemEntity.typeSync(packageDirectory);
    if (rootType != FileSystemEntityType.directory) {
      throw const OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.packageNotFound,
        'Каталог пакета карты не найден.',
      );
    }
    final manifestFile = File('$packageDirectory/manifest.json');
    if (!manifestFile.existsSync()) {
      throw const OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.manifestCorrupted,
        'Не удалось прочитать manifest.json пакета карты.',
      );
    }
    final Map<String, Object?> manifest;
    try {
      final text = await manifestFile.readAsString();
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        throw const OfflineMapPackageFailure(
          OfflineMapPackageFailureKind.manifestCorrupted,
          'Манифест пакета карты должен быть JSON-объектом.',
        );
      }
      manifest = decoded.cast<String, Object?>();
    } on FormatException {
      throw const OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.manifestCorrupted,
        'Манифест пакета карты содержит некорректный JSON.',
      );
    } on FileSystemException {
      throw const OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.manifestCorrupted,
        'Не удалось прочитать manifest.json пакета карты.',
      );
    }

    final format = _textField(manifest, 'format');
    final crs = _textField(manifest, 'crs');
    final scheme = _textField(manifest, 'scheme');
    final tileSize = _intField(manifest, 'tile_size');
    if (format != 'xyz-png' ||
        crs != 'EPSG:3857' ||
        scheme != 'xyz' ||
        tileSize != 256) {
      throw const OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.unsupportedFormat,
        'Пакет карты должен быть XYZ-PNG в EPSG:3857 с тайлами 256×256.',
      );
    }

    final name = _textField(manifest, 'name');
    final attribution = _textField(manifest, 'attribution');
    final license = _textField(manifest, 'license');

    final minZoom = _intField(manifest, 'minzoom');
    final maxZoom = _intField(manifest, 'maxzoom');
    if (minZoom < 0 || minZoom > maxZoom || maxZoom > 25) {
      throw OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.manifestCorrupted,
        'Диапазон масштабов пакета недопустим: $minZoom–$maxZoom.',
      );
    }
    final tileCount = _intField(manifest, 'tile_count');
    if (tileCount <= 0) {
      throw OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.manifestCorrupted,
        'Число тайлов пакета должно быть положительным.',
      );
    }

    final bounds = _boundsField(manifest);

    final tilesRoot = Directory('$packageDirectory/tiles');
    if (!tilesRoot.existsSync()) {
      throw const OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.tilesDirectoryMissing,
        'Каталог тайлов tiles/ в пакете карты отсутствует.',
      );
    }

    return OfflineMapPackage(
      name: name,
      attribution: attribution,
      license: license,
      bounds: bounds,
      minZoom: minZoom,
      maxZoom: maxZoom,
      tileCount: tileCount,
    );
  }

  String _textField(Map<String, Object?> manifest, String field) {
    final value = manifest[field];
    if (value is! String || value.trim().isEmpty) {
      throw OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.manifestCorrupted,
        'Поле "$field" манифеста должно быть непустой строкой.',
      );
    }
    return value.trim();
  }

  int _intField(Map<String, Object?> manifest, String field) {
    final value = manifest[field];
    if (value is! int) {
      throw OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.manifestCorrupted,
        'Поле "$field" манифеста должно быть целым числом.',
      );
    }
    return value;
  }

  OfflineMapBounds _boundsField(Map<String, Object?> manifest) {
    final value = manifest['bbox_wsen'];
    if (value is! List || value.length != 4) {
      throw const OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.manifestCorrupted,
        'Поле "bbox_wsen" манифеста должно содержать четыре числа.',
      );
    }
    for (final item in value) {
      if (item is! num || item is bool) {
        throw const OfflineMapPackageFailure(
          OfflineMapPackageFailureKind.manifestCorrupted,
          'Поле "bbox_wsen" манифеста должно содержать четыре числа.',
        );
      }
    }
    final west = (value[0] as num).toDouble();
    final south = (value[1] as num).toDouble();
    final east = (value[2] as num).toDouble();
    final north = (value[3] as num).toDouble();
    const maxLongitude = 180.0;
    if (west < -maxLongitude ||
        west > maxLongitude ||
        east < -maxLongitude ||
        east > maxLongitude ||
        south < -_maxMercatorLatitude ||
        south > _maxMercatorLatitude ||
        north < -_maxMercatorLatitude ||
        north > _maxMercatorLatitude) {
      throw const OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.manifestCorrupted,
        'Границы пакета выходят за допустимые значения WGS84.',
      );
    }
    if (west >= east || south >= north) {
      throw const OfflineMapPackageFailure(
        OfflineMapPackageFailureKind.manifestCorrupted,
        'Границы пакета пересекают антимеридиан или вырождены: '
        'требуется west < east и south < north.',
      );
    }
    return OfflineMapBounds(west: west, south: south, east: east, north: north);
  }
}
