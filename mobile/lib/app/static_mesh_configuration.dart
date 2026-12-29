import '../core/network_bridge.dart';
import '../core/network_ffi_models.dart';

/// Ошибка применения статической конфигурации сети с понятной пользователю
/// причиной. Исходный код ABI сохраняется в тексте.
final class StaticMeshConfigurationException implements Exception {
  const StaticMeshConfigurationException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Применяет opt-in статические маршруты к уже открытому ядру перед
/// созданием сетевого Repository. Пустая строка сохраняет прежний прямой
/// запуск; непустая передаётся Go без изменений — всю валидацию выполняет
/// ядро, включая совпадение localNodeId с открытым профилем.
void applyStaticMeshConfiguration({
  required NetworkBridge network,
  required String configuration,
}) {
  if (configuration.isEmpty) return;
  if (configuration.trim().isEmpty) {
    throw const StaticMeshConfigurationException(
      'SENTINEL_STATIC_ROUTES задана, но не содержит конфигурации: '
      'одни пробелы не являются допустимым JSON',
    );
  }
  try {
    network.initializeWithRoutes(configuration);
  } on NetworkFfiException catch (error) {
    throw StaticMeshConfigurationException(_failureText(error.code));
  }
}

String _failureText(int code) => switch (code) {
  -1 => 'Статическая конфигурация сети отклонена (код -1): '
      'проверьте JSON, NodeID и hopLimit, а также совпадение localNodeId '
      'с профилем устройства',
  -2 => 'Локальное хранилище не открыто, статическая сеть не создана (код -2)',
  -3 => 'Сетевой движок уже создан, статическая конфигурация применена '
      'быть не может (код -3)',
  _ => 'Не удалось создать статическую сеть (код $code)',
};
