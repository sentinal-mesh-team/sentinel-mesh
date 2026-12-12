# Sentinel Mesh

Сборка Go Core и Flutter-приложения для Aurora ARMv7hl выполняется из корня
репозитория через `task build:aurora`. Требования, команды и ограничения
описаны в [руководстве по сборке](docs/build.md). Flutter UI описан в
[mobile/README.md](mobile/README.md).

## Контекст проекта

- [Текущее состояние и доказательства](docs/status.md).
- [Дорожная карта и открытые решения MVP](docs/roadmap.md).
- [Архитектура и границы модулей](docs/architecture.md).
- [Правила разработки](AGENTS.md), [роли и скиллы](.agents/README.md),
  [работа команды агентов](docs/agent-workflow.md).
- [Задачи и отчёты](docs/handoff/INDEX.md).

Сетевые контракты: [пакетный протокол](docs/network-protocol.md),
[Go↔Dart FFI](docs/network-ffi.md), [Aurora BLE](docs/ble-transport.md).
Код BLE-адаптера сохранён, но этап M1.3.2 и аппаратный HELLO ещё не завершены.
Файлы ролей описывают работу агентов; они не запускают команду автоматически.
