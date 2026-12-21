import '../models/offline_map_package.dart';

/// Причины отказа открытия офлайн-пакета, различимые для пользователя.
enum OfflineMapPackageFailureKind {
  /// Корень пакета не существует или не является каталогом.
  packageNotFound,

  /// `manifest.json` отсутствует, не читается, повреждён или содержит
  /// недопустимые значения.
  manifestCorrupted,

  /// Пакет заявляет неподдерживаемый формат, проекцию, схему или размер
  /// тайла.
  unsupportedFormat,

  /// Каталог `tiles/` отсутствует или не является каталогом.
  tilesDirectoryMissing,
}

/// Отказ открытия пакета с понятной пользователю причиной.
final class OfflineMapPackageFailure implements Exception {
  const OfflineMapPackageFailure(this.kind, this.message);

  final OfflineMapPackageFailureKind kind;
  final String message;

  @override
  String toString() => message;
}

/// Асинхронный загрузчик распакованного офлайн-пакета: читает и проверяет
/// `manifest.json` и каталог `tiles/`. Внедряется явно, чтобы тесты могли
/// проверять отказы и задержки чтения.
abstract interface class OfflineMapPackageLoader {
  /// Возвращает проверенный пакет или бросает [OfflineMapPackageFailure].
  Future<OfflineMapPackage> load(String packageDirectory);
}
