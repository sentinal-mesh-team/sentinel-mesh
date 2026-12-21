/// Проверенные метаданные офлайн-пакета XYZ-тайлов из `manifest.json`
/// (формат принят в P1.7, `docs/maps/offline-map-source.md`).
///
/// Экземпляр создаётся только загрузчиком после проверки манифеста, поэтому
/// остальной код может полагаться на границы и диапазоны без повторных
/// проверок.
final class OfflineMapPackage {
  const OfflineMapPackage({
    required this.name,
    required this.attribution,
    required this.license,
    required this.bounds,
    required this.minZoom,
    required this.maxZoom,
    required this.tileCount,
  });

  /// Непустое имя пакета.
  final String name;

  /// Обязательная атрибуция источника, например `© OpenStreetMap contributors`.
  final String attribution;

  /// Человекочитаемое название лицензии данных, показывается офлайн.
  final String license;

  /// Область покрытия в градусах WGS84.
  final OfflineMapBounds bounds;

  /// Нижняя граница диапазона масштабов тайлов: `0..25`, `minZoom <= maxZoom`.
  final int minZoom;

  /// Верхняя граница диапазона масштабов тайлов.
  final int maxZoom;

  /// Заявленное число тайлов; полный пересчёт каталога в прототип не входит.
  final int tileCount;
}

/// Прямоугольник покрытия пакета в порядке запад, юг, восток, север
/// (`bbox_wsen` манифеста) в градусах WGS84.
final class OfflineMapBounds {
  const OfflineMapBounds({
    required this.west,
    required this.south,
    required this.east,
    required this.north,
  });

  final double west;
  final double south;
  final double east;
  final double north;
}
