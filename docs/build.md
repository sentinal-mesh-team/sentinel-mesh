# Сборка Sentinel Mesh

## Поддерживаемый сценарий

Проверенный хост: Linux x86_64 (EndeavourOS). Цель: Aurora ARMv7hl,
Flutter-Aurora 3.41.4, Aurora SDK 5.2.1.200, Go 1.27.4-X:nodwarf5,
Task 3.54.0. Применимость к другим дистрибутивам Linux x86_64 зависит от
работы Aurora build engine и Docker; Windows и macOS как хосты этой схемой
не проверены. Сборки Android, Linux desktop, iOS и Windows пока не входят в
этот Taskfile.

Потребуются:

- Linux x86_64, Docker с доступом к Aurora build engine;
- [Aurora SDK с armv7hl target](https://developer.auroraos.ru/doc/sdk/app_development),
  команда `sfdk`;
- [Flutter-Aurora 3.41.4](https://developer.auroraos.ru/doc/extended/flutter/flutter_development/install),
  настроенный на **тот же выпуск SDK**, что и ARM target;
- Go не старше версии в `core/go.mod`, Linux x86_64, **статически
  слинкованный** исполняемый файл (официальный Go tarball подходит);
- [Task 3.54.0](https://github.com/go-task/task/releases/tag/v3.54.0),
  `bash`, `file`, `readelf`, `rpm2cpio`, `cpio`, `rg`, `sha256sum`, `awk`,
  `gcc` для хостового FFI-теста.

Установка этих инструментов выполняется по официальным инструкциям до сборки.
Скрипты проекта не устанавливают пакеты и не меняют SDK. На другом Linux
дистрибутиве сначала проверьте доступ к Docker и `task doctor`.

## Начало работы

Из корня клонированного репозитория:

```bash
export AURORA_SDK=/path/to/AuroraOS
export FLUTTER_AURORA=/path/to/flutter_aurora/bin/flutter
# Если установлено более одного ARMv7hl target:
export AURORA_TARGET=AuroraOS-5.2.1.200-armv7hl

task doctor
task core:test
task build:aurora
```

`AURORA_SDK` и `FLUTTER_AURORA` можно не задавать, если `sfdk` и
`flutter-aurora` есть в PATH. Единственный установленный ARMv7hl target
определяется автоматически. `SFDK` позволяет явно указать исполняемый файл.
`AURORA_TARGET` указывается без суффикса `.default` (суффикс также
принимается). Все переменные относятся к текущему процессу, глобальный
`sfdk config` не изменяется.

| Команда | Результат |
| --- | --- |
| `task --list` | Список доступных задач |
| `task doctor` | Проверка инструментов и целевого GCC |
| `task core:check` | `gofmt` и `go vet` |
| `task core:test` | Тесты Go |
| `task core:build:host` | Хостовая `.so` для разработки FFI |
| `task core:ffi:test:host` | Профильный FFI и двухпроцессный HELLO-обмен через хостовую Go `.so` |
| `task core:build:aurora` | ARMv7hl `.so`, проверка ELF/ABI/символов |
| `task core:smoke:aurora` | `dlopen`, SQLite и сетевой START/STOP через C ABI в SDK |
| `task mobile:build:aurora` | RPM из ранее собранной ARM `.so` |
| `task build:aurora` | Полный цикл одной командой |
| `task run:aurora` | Собрать только при изменениях, установить и запустить |
| `task run:aurora:built` | Установить и запустить имеющийся RPM без сборки |
| `task clean` | Удаление только `.build/sentinel` и помеченной staged `.so` |

Для быстрого запуска на зарегистрированном в Flutter-Aurora планшете:

```bash
task run:aurora
# Если нужно указать устройство явно:
AURORA_DEVICE=ID_ИЗ_FLUTTER_AURORA_DEVICES task run:aurora
# Использовать собранный RPM независимо от последующих правок исходников:
AURORA_DEVICE=ID_ИЗ_FLUTTER_AURORA_DEVICES task run:aurora:built
```

Если устройство выбрано по умолчанию в Aurora Device Tool, `AURORA_DEVICE`
можно не задавать. `run:aurora` сравнивает SHA-256 содержимого Go, Dart,
ресурсов и файлов Aurora, а также версии инструментов и контрольную сумму
RPM с записью после успешной полной сборки. При первом запуске после
добавления этой функции запись отсутствует, поэтому сборка выполняется один
раз. Затем неизменённый пакет повторно не собирается. Проверить решение
без установки и запуска можно через `AURORA_LAUNCH_DRY_RUN=1 task run:aurora`.

Обе команды используют `adt` из установленного Flutter-Aurora: если такой
же RPM уже установлен на устройстве, повторная установка пропускается;
при обновлении используется `--keep-user-data`. Затем приложение запускается
в песочнице ОС Аврора. `run:aurora:built` намеренно не сравнивает исходники
с RPM; он предназначен для запуска именно имеющегося пакета. При смене
режима используйте `BUILD_MODE=debug` или `BUILD_MODE=release` одинаково
для сборки и запуска. Устройство должно соответствовать архитектуре RPM
ARMv7hl; совместимость с его версией ОС проверяется на устройстве.

Режим по умолчанию — release. Для debug: `BUILD_MODE=debug task build:aurora`.
Сборка для Flutter явно использует `--target-platform aurora-arm`;
`aurora-arm64` предназначен для иной архитектуры. Флаг
`--dart-define=SENTINEL_NATIVE_CORE=true` делает нативную инициализацию
обязательной в Aurora-пакете. В обычном Flutter-запуске локальный профиль
недоступен без `.so`; фиктивные участники и координаты не подставляются.

## Версия перед установкой

Перед каждой фактической установкой или обновлением приложения назначается
новая версия в `mobile/pubspec.yaml` и собирается новый пакет. Повторный
запуск уже установленного приложения, при котором deploy не выполняется,
не требует изменения версии. Это обязательный шаг исполнителя: текущие
скрипты не повышают версию автоматически.

Используй формат `major.minor.patch+build`. Для согласованной dev-версии
`1.3.2` последовательные установки получают `1.3.2+N`, затем `1.3.2+(N+1)`;
в YAML записывается конкретное целое число, например `1.3.2+6`.
Пример не назначает следующий номер: его выбирают после сверки ранее
выпущенных сборок и установленной версии. Номер этапа M1.3.2 сам по себе
не является значением `version` и не означает готовность релиза.

Исполнитель в согласованном объёме:

1. Проверяет текущую версию исходников, ранее выпущенные сборки и фактическую
   версию пакета на целевом устройстве. Доступ к устройству требует разрешения.
2. Показывает изменение версии и увеличивает номер сборки в
   `mobile/pubspec.yaml`, сохраняя остальные изменения владельца файла.
   Смену `major.minor.patch` согласует отдельно, если она ещё не назначена.
3. Пересобирает пакет и проверяет его итоговые метаданные. Версия Aurora RPM
   должна быть строго выше установленной с учётом правил сравнения RPM;
   одно изменение `+build` в YAML без проверки пакета этого не доказывает.
4. Фиксирует версию, ревизию/изменения исходников и новый SHA-256 RPM.
   Устанавливает именно проверенный артефакт с сохранением данных.

Если аппаратный сценарий разрешает только конкретный RPM/SHA-256 и
запрещает пересборку, новая версия требует обновления задания и согласования
нового артефакта через архитектора. Старое разрешение на точный хеш нельзя
молча перенести на другой пакет. Не обходи отказ обновления удалением
приложения, сбросом данных или принудительным downgrade.

Уже наблюдавшийся отказ установки версии, равной установленной или более
старой, сохранён в [BUILD-20261207-001](handoff/completed/BUILD-20261207-001.md).

## Почему Go собирается внутри build engine

Установленный Go — статический x86_64 бинарник. Если запускать Go на хосте,
а каждый вызов GCC направлять отдельным `sfdk build-shell`, временные
`cgo` файлы оказываются в разных файловых окружениях. Если запустить этот
Go *внутри* Scratchbox2, статический бинарник не передаёт перехват
Scratchbox2 дочернему GCC и выбирает хостовый x86_64 компилятор.

`scripts/build-aurora-core.sh` копирует установленный Go в игнорируемый
`.build/sentinel/aurora/toolchains/`, готовит модульный кэш и выполняет
**один** `sfdk engine exec`. Внутри build engine Go остаётся x86_64, а его
`CC` явно вызывает `sb2 -t <armv7hl-target> -m sdk-build gcc`.
Go, исходники, временные файлы и GCC видят один общий путь. Выходные
`GOOS=linux GOARCH=arm GOARM=7 CGO_ENABLED=1` и целевой GCC проверяются
в процессе сборки. SQLite предоставлен Go-модулем `modernc.org/sqlite`;
отдельная системная `libsqlite3` для этого моста не требуется.

Копия Go и кэши могут занимать сотни мегабайт; последующие сборки повторно
используют их. `task clean` удаляет эти генерируемые данные, но не трогает
существующую `.build/aurora`.

## Путь библиотеки и база данных

```text
core/bridge/bridge.go
  -> .build/sentinel/aurora/armv7hl/<режим>/libsentinel_core.so
  -> mobile/aurora/native/libsentinel_core.so
  -> CMake install в /usr/share/ru.sentinelmesh.mobile/lib/
  -> RPM
  -> NativeLibraryLoader в Flutter
  -> GoBridge.Initialize(путь из path_provider)
  -> Go repository.Open(SQLite)
```

На устройстве Aurora путь `/usr/share/ru.sentinelmesh.mobile/lib/libsentinel_core.so`
является ссылкой в установленный пакет `/opt/app/.../current/data/lib/`.
`NativeLibraryLoader` открывает именно этот стабильный путь: вычислять его
от `Platform.resolvedExecutable` в `/opt/app/.../bin/` нельзя, потому что
соседнего каталога `share/` там нет.

На выходе `task build:aurora` проверяется `.so`, **извлечённая из RPM**:
ELF32, ARM EABI5 hard-float, динамические зависимости и символы
`Initialize`/`Shutdown` и сетевого ABI. В эмуляции SDK отдельный smoke-тест
открывает SQLite и проверяет сетевые команды START/STOP. Flutter получает каталог поддержки
приложения через `path_provider`; Go создаёт каталог базы и закрывает
соединение через `Shutdown`. Карта использует реальную позицию на Aurora OS.
В нативном Aurora-запуске подключён BlueZ-репозиторий сети M1.3.2,
аппаратная работа которого ещё не подтверждена. Инициализация Go и SDK smoke
не означают работающий mesh-радиоканал. Контракт: [ble-transport.md](ble-transport.md).

Артефакты:

- библиотека: `.build/sentinel/aurora/armv7hl/<режим>/libsentinel_core.so`;
- заголовок cgo: `.build/sentinel/aurora/armv7hl/<режим>/libsentinel_core.h`;
- проверенный RPM: `.build/sentinel/aurora/artifacts/*.armv7hl.rpm`;
- Flutter build: `mobile/build/aurora/bt_<версия>/aurora-arm/<режим>/RPMS/`.

Библиотеку можно проверить вручную:

```bash
file .build/sentinel/aurora/armv7hl/release/libsentinel_core.so
readelf -h .build/sentinel/aurora/armv7hl/release/libsentinel_core.so
readelf -d .build/sentinel/aurora/armv7hl/release/libsentinel_core.so
readelf -Ws .build/sentinel/aurora/armv7hl/release/libsentinel_core.so
```

## Сеть, кэш и типовые ошибки

- `flutter-aurora pub get` требует доступа к Aurora pub mirror.
  Если зеркало недоступно, сборка останавливается. При **уже существующем**
  корректном `mobile/.dart_tool/package_config.json` можно явно выполнить
  `AURORA_PUB_MODE=skip task build:aurora`. Режим `offline` пробует
  `pub get --offline`; он требует полного кэша именно Aurora pub.
  `skip` не подготавливает чистую машину и не используется автоматически.
  Скрипт сейчас проверяет наличие конфигурации, но не её соответствие SDK:
  до запуска это нужно сверить отдельно. Автоматическая проверка предложена
  в [roadmap.md](roadmap.md), но ещё не реализована.
- Ошибка `gcc: unrecognized command-line option '-marm'` означает, что
  был вызван хостовый GCC. Используйте корневой Taskfile, который задаёт
  целевой GCC через `sb2` внутри build engine; `scripts/aurora-gcc`
  больше не используется.
- Ошибки `cgo-gcc-input` или `gcc_util.c: No such file` указывают на
  разные файловые пространства Go и GCC. Не запускайте Go на хосте
  с `sfdk build-shell` как отдельным `CC`.
- `task doctor` не нашёл target: задайте `AURORA_TARGET` и убедитесь,
  что ARMv7hl target установлен в выбранном SDK.
- `task mobile:build:aurora` не нашёл RPM для версии target: проверьте
  конфигурацию Flutter-Aurora. Flutter и Go должны использовать один выпуск
  SDK. В проверенном сценарии Flutter пишет в `bt_5.2.1`.
- Flutter-Aurora 3.41.4 и обычный Flutter 3.47.5 закрепляют разные версии
  тестового `matcher` (0.12.19 и 0.12.20). Прямая dev-зависимость должна
  допускать обе SDK-версии; существующий `^0.12.19` использует явный pub.dev.
  Учитывай отдельный `aurora_pubspec.lock` и корни package_config, а не только
  наличие распакованного пакета в другом pub-кэше.
- Если после Aurora-сборки обычный `flutter test` сообщает о несовместимых
  Flutter SDK, выполните `flutter pub get` обычным Flutter; перед следующей
  Aurora-сборкой снова подготовьте зависимости Aurora Flutter.

## CI и добавление платформ

`.github/workflows/ci.yml` на Ubuntu 24.04 запускает синтаксическую проверку
Taskfile/scripts, Go fmt/vet/test, Flutter analyze/test и хостовый Dart FFI
smoke. Версии Go берутся из `core/go.mod`, Task закреплён на 3.54.0,
Flutter — на 3.47.5. Aurora RPM запускается вручную отдельным workflow
`.github/workflows/aurora.yml` на runner с метками
`self-hosted, linux, aurora-sdk, armv7hl`. Runner должен иметь установленные
Go, Task, Flutter-Aurora, Aurora SDK/target и доступ к его build engine;
артефакт загружается в GitHub Actions. Устройство CI не затрагивает.

Для новой платформы добавьте отдельный `core:build:<платформа>` с её
Go/CGO toolchain, правило размещения библиотеки в платформенном пакете,
ветку `NativeLibraryLoader`, проверку ABI и CI job. Go бизнес-логика,
Riverpod-контракты и экраны не должны зависеть от конкретного компилятора.
Для iOS нужен отдельный способ линковки, а для Windows — DLL; текущий
ARMv7hl скрипт их не обещает.

## Устройство ОС Аврора

Для нового аппаратного результата записывай ревизию/исходные изменения,
версию SDK, ОС/архитектуру и SHA-256 конкретного RPM вместе со сценарием
и результатом. Одинаковая версия `1.0.0+5` не доказывает одинаковое содержимое
пакетов разных этапов. Актуальные границы проверок — в [status.md](status.md).

Сборка использует SDK **5.2.1**, а подключённый планшет работает на
**5.1.6**. На этом планшете проверено: `getconf GNU_LIBC_VERSION` возвращает
`glibc 2.38`, а `ldd` разрешает зависимости установленной Go-библиотеки.
В предыдущем этапе пользователь подтвердил отображение координат на планшете.
RPM `1.0.0+5` с изменениями M1.1 собран, установлен по WLAN и запущен через
`task run:aurora`; пользователь подтвердил реальные координаты на карте и
пустой список участников в этой версии. Запись SQLite на планшете отдельно не проверена. Совпадение
версии glibc само по себе не гарантирует работу остальных компонентов.

Источники: [Flutter-Aurora и SDK](https://developer.auroraos.ru/doc/extended/flutter/flutter_development/install),
[целевые платформы Flutter-Aurora](https://developer.auroraos.ru/doc/extended/flutter/support/flutter),
[Aurora build engine](https://developer.auroraos.ru/doc/sdk/app_development),
[cgo cross compiler](https://go.dev/cmd/cgo/),
[поддержка Go c-shared](https://go.dev/src/cmd/dist/test.go),
[совместимость Flutter 3.41.4](https://developer.auroraos.ru/release_notes/flutter_3.41.4).
