# Заметки исполнителя · 130505-developer-r1

Роль: разработчик Sentinel Mesh (`.agents/roles/developer.md`).
Задача: P1.4 — локальная подложка (тайлы z/x/y) в `FlutterMapRenderer`.
Владелец: developer-r1 (тред thr_ie2ancsjai). Общий handoff и индекс ведёт
координатор; здесь — только мои рабочие заметки.

## Ревизии и окружение

- Исходная ревизия: `main` = `dd994a125a54339e232d6b1ae1e732318551dbee`
  (= `origin/main`), чистое дерево.
- Чекаут: изолированный worktree
  `/home/mortykurka/Programming/projects/sentinel-mesh-p1-4`, ветка
  `feature/p1-4-подключить-локальную-подложку-к-кар` от `main`.
- Общий checkout `/home/mortykurka/Programming/projects/sentinel-mesh`
  параллельно занят другим исполнителем (ветка `feature/p1-3-…`,
  незакоммиченный снимок P1.2) — туда не пишу.
- SDK: Flutter 3.47.5 / Dart 3.13.4 (`/opt/flutter`), `flutter pub get
  --offline` в worktree — резолв из committed `pubspec.lock` и кеша, без
  сети и без новых пакетов.

## Состояние базы

- Baseline в worktree: `flutter analyze --no-pub` — 0 замечаний;
  `flutter test --no-pub` — 109/109.
- Правки P1.2 (`settingsDirectory`, `FileSettingsRepository`, версия
  `1.1.0`, `docs/handoff/completed/SETTINGS-20261219-016.md`) в моей базе
  отсутствуют — они живут только в рабочем дереве общего checkout. По
  контракту архитектора их интеграцию выполняет координатор; моя правка
  `app_dependencies.dart` сделана поверх committed-версии, конфликт в
  списке параметров factory при объединении тривиален.
- `docs/product-vision.md`, `docs/academic-plan-2027-2029.md`, отчёт P1.2
  в моей базе отсутствуют — прочитаны из общего checkout (только чтение).

## План правок (контракт архитектора)

1. `flutter_map_renderer.dart`: параметр `String? localTileDirectory`
   (конструктор остаётся const); при каталоге — `TileLayer` c
   `FileTileProvider`, шаблоном `<каталог>/{z}/{x}/{y}.png`, локальным
   `errorImage` (1×1 прозрачный PNG) и `tileBuilder`-заглушкой
   «Подложка недоступна» (IgnorePointer, не блокирует жесты). Ключ слоя
   учитывает каталог. Порядок слоёв: фон → тайлы → полигон → маркеры →
   плашка. Без каталога — прежний режим «Карта без подложки».
2. `app_dependencies.dart`: `AppDependencies.production(localTileDirectory:
   …)` → `FlutterMapRenderer(localTileDirectory: …)`.
3. Тексты: баннер карты — «Источник участников сети пока не подключён»;
   офлайн-экран — формулировки про загрузку областей, а не «источник карт».
4. `mobile/test/flutter_map_renderer_test.dart` — новый; fixtures
   `mobile/test/fixtures/local_tiles/` (16 PNG z14, Петрозаводск) + README.
5. `mobile/test/mvp_test.dart` — подключение через `AppDependencies.production`.
6. `mobile/pubspec.yaml` — `1.0.0+12` → `1.2.0` (MINOR; кандидат, сверку
   на интеграции делает координатор). RPM spec не трогаю — не в объёме,
   сборка/упаковка не разрешены.

## Ключевые факты о flutter_map 8.1.1 (проверено по исходникам в pub-cache)

- `TileLayer.tileProvider: FileTileProvider` читает `FileImage` по
  `getTileUrl`; зум тайлов = `zoom.round()` → при `initialZoom 13.5`
  запрашивается z14; `minNativeZoom/maxNativeZoom` не задаю — отсутствующие
  уровни остаются «недоступными участками».
- При ошибке загрузки без `errorImage` тайл не помечается готовым к
  показу; `errorImage` обязателен, чтобы слой отрисовал состояние ошибки,
  поверх которого `tileBuilder` показывает заглушку.

## Контрольные точки

- [x] 2026-12-19: контекст, ветка/worktree, baseline 109/109 + analyze.
- [x] 2026-12-19: реализация и тесты. Итог набора 116/109+7, analyze 0,
  формат 0. Ключевые находки в процессе:
  - Dart 3.13: у `HttpOverrides` чтение через `current`, сеттер `global`
    без геттера — перехват создания HTTP-клиента в тесте учитывает это.
  - flutter_map использует `PositionedTapDetector2` с задержкой двойного
    тапа на стрим+таймер. Если виджет создан внутри `tester.runAsync`,
    таймер живёт в реальной зоне: тапы проверяются отдельным тестом на
    обычном fake-зонном pump (подложке достаточно заглушек).
  - App-тест: глобальный `go_router` сохраняет вкладку между тестами;
    тест явно открывает вкладку «Карта», если подпись навигации одна.
  - App-тест без координат остаётся на z2: transient-фаза discarded-тайлов
    даёт «Multiple exceptions» от IMAGE RESOURCE SERVICE; реальное
    декодирование доказано на уровне рендерера, app-тест проверяет только
    передачу каталога и честные заглушки.
- [x] 2026-12-19: commit/push/PR.
  - Коммит: `ec5f38695fd93bb7385c7ea3d4358d82cddb7652`
    (полный набор 116/116 дважды, analyze/format чистые).
  - PR: https://github.com/sentinal-mesh-team/sentinel-mesh/pull/4
  - Ограничения: только хост; Aurora/устройство не проверялись; правки
    P1.2 в базе PR отсутствуют (интеграция за координатором).


