---
name: platform-build
description: Менять или диагностировать платформенные адаптеры и сборку Sentinel Mesh для Aurora OS и Android; применять для Taskfile, CMake, RPM, CI и кросс-компиляции.
---

# Платформы и сборка

Сначала сверяй `docs/build.md`, корневой `Taskfile.yml`, `scripts/`, `mobile/aurora/`, `mobile/android/` и CI. Подтверждённый автоматизированный выпуск — Aurora ARMv7hl: Go `c-shared` собирается внутри одного Aurora build engine, библиотека включается CMake в RPM и проверяется ARM smoke. Android-оболочка существует, но её выпуск не включён в корневой Taskfile.

Меняй только нужный участок цепочки и сохраняй разделение общего Flutter/Go-кода и платформенного адаптера. При новом target проверь toolchain, ABI, путь и загрузку библиотеки, RPM/пакет и разрешения платформы; не объявляй поддержку платформы по одной успешной компиляции.

`task build:aurora` собирает локальный RPM; `task run:aurora` и `task run:aurora:built` устанавливают и запускают его на устройстве. Используй команды `run` лишь когда пользователь разрешил установку или запуск; для одной проверки сборки выбирай `build`. `AURORA_PUB_MODE=skip` применим лишь при уже подготовленной конфигурации пакетов. Для CI отличай обычные Go/Flutter проверки от ручного Aurora workflow на self-hosted runner.
