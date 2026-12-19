# Заметки исполнителя · 7d68ef-developer-r1

Роль: разработчик Sentinel Mesh (`.agents/roles/developer.md`).
Этап P1.7: доработка предложения по источнику и формату офлайн-подложки
(`docs/maps/offline-map-source.md`). Владелец: developer-r1, тред
thr_ie2ancsjai (цепочка 130505). Общий handoff ведёт координатор.

## Ревизии и окружение

- Worktree `/home/mortykurka/Programming/projects/sentinel-mesh-maps`
  (отсоединённый HEAD на `5cd71ea`; ветка
  `feature/offline-map-source` занята общим checkout), база `main`
  `dd994a1`. Дерево чистое; изменяется только
  `docs/maps/offline-map-source.md`.
- Продолжение существующего документа и существующего PR №7; дубль не
  создавался.

## Сверенные API и источники (2026-12-19)

- PyQGIS `QgsVectorLayer.setLabeling(labeling: QgsAbstractVectorLayerLabeling | None)`
  — принимает объект с передачей владения → обёртка
  `QgsRuleBasedLabeling(labeling_root)`.
- PyQGIS `QgsMapLayer.saveNamedStyle(uri, categories=…) -> (str, bool)` —
  кортеж (сообщения, флаг успеха): правильная распаковка
  `message, saved = …`.
- C++ `QgsRuleBasedRenderer::Rule::appendChild(rule)` — «add child rule,
  take ownership, sets this as parent»; метода `addChildRule` в API нет.
- Страница Geofabrik региона: колонка «date» в raw directory index —
  метаданные конкретного датированного снимка; строка «contains all OSM
  data up to …» относится к `-latest`.

## Внесённые правки (40+/19− в одном файле)

1. Все 8 `addChildRule` → `appendChild` (правила оформления и подписей).
2. `places.setLabeling(labeling_root)` →
   `places.setLabeling(QgsRuleBasedLabeling(labeling_root))`.
3. `saved, message = saveNamedStyle(…)` → `message, saved = …` с
   проверкой флага.
4. В сценарий добавлены `import os` и явное создание выходных каталогов
   (`STYLE_DIR`, каталог проекта).
5. Исходное состояние проекта определено: `project.clear()` перед
   настройкой CRS.
6. Дата данных: из колонки «date» записи выбранного `.osm.pbf` в raw
   directory index; имя файла — только метка, строка `-latest` не
   используется (правки 5.1 и manifest-примера).
7. Новый пункт 5.2: после сценария проверить порядок слоёв и видимость
   правил на каждом масштабе 12–16 (старый пункт про версии стал 5-м).
8. В 5.3 добавлено явное `mkdir -p petrozavodsk-center/tiles`.
9. Смешанные слова: «базemap» → «базовая карта (basemap)», «compatible» →
   «совместим»; в разделе 1 прямо названы невыполненные проверки
   (сценарий не запускался в QGIS, видимость правил не проверялась).
10. Аннотация `[EPSG:4326]` у `EXTENT` сохранена.

## Приёмка

- Арифметика пересчитана скриптом: 2+6+20+63+208 = 299 ✓.
- JSON-пример разобран `json.loads` — валиден ✓.
- `git diff --check` — чисто ✓.
- Официальные ссылки: ключевые страницы API проверены в этом проходе;
  условия Geofabrik/ODbL/OSMF/Protomaps сверены архитектором и
  подтверждаются сегодня.

## Ограничения

- Сценарий не выполнялся в QGIS, реальный пакет не собирался (вне этапа);
  это прямо указано в разделе 1 документа.
- Aurora/устройство не проверялись; версия приложения не меняется.

## Контрольные точки

- [x] 2026-12-19: снапшот `5cd71ea`, сверка API и правки рецепта.
- [x] 2026-12-19: приёмка (JSON, арифметика, diff --check), commit/push
  в существующий PR №7.
