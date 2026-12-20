# Офлайн-подложка: выбор источника и формата пакета

Статус: **предложение для согласования**. Дата документа: 2026-12-19.
Этап P1.7; предыдущий результат — [P1.4: локальная подложка Flutter](../handoff/completed/MAP-20261219-021.md),
подтвердившая чтение локальных XYZ-тайлов каталогом PNG. Требования к офлайн-картам MVP — в
[roadmap](../roadmap.md) и [учебном плане](../academic-plan-2027-2029.md).

Документ предлагает источник, формат и воспроизводимый способ подготовки первого пакета
(центр Петрозаводска) и проверяет совместимость с текущим рендерером. Выбор остаётся за
пользователем; фактическая сборка пакета и подключение к приложению — отдельные этапы.

## 1. Что проверено и что нет

- Проверены официальные условия использования и лицензии обоих кандидатов **2026-12-19**
  по прямым ссылкам из раздела 2.
- Арифметика покрытия тайлов пересчитана по формуле XYZ (раздел 4): 299 тайлов, оценка
  объёма 5,8–23,4 МиБ — совпадает с планом этапа.
- Совместимость сверена с контрактом фиксированного снимка P1.4 (`e41664b`,
  [MAP-20261219-021](../handoff/completed/MAP-20261219-021.md)).
- Границы масштабных правил рассчитаны от масштаба XYZ-рендера QGIS в метрах
  EPSG:3857 (без широтной поправки) по исходникам `qgsscalecalculator.cpp` и
  `qgsalgorithmxyztiles.cpp` 3.44 и проверены симуляцией `isScaleOK` для каждого
  масштаба 12–16.
- **Не проверено:** фактическая загрузка исходников и сборка пакета (установка
  GIS-инструментов и скачивание больших наборов в этот этап не входят), реальный размер и
  качество подложки, работа пакета на Aurora и устройстве. Оценка размера — расчётная.
- **Не проверено:** сценарий `build_map_style.py` не выполнялся в QGIS. Все вызовы сверены
  с официальной документацией API 3.44 (PyQGIS и C++), но запуск сценария и визуальная
  проверка порядка слоёв и видимости правил на масштабах 12–16 не проводились.

## 2. Сравнение источников

Оба кандидата основаны на данных OpenStreetMap, поэтому это сравнение способов получения и
подготовки подложки, а не независимых географических баз. Условия проверены 2026-12-19.

| Кандидат | Офлайн-хранение и распространение | Атрибуция и ограничения |
|---|---|---|
| **Данные OSM через Geofabrik → собственный рендер → ZIP с каталогом PNG XYZ** | Экстракты Geofabrik распространяются под [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/): допускается использование для любых целей, но [производные базы сохраняют ту же лицензию](https://www.geofabrik.de/en/data/download.html), а источник нужно указывать. Локальное хранение, обработка и распространение пакета разрешены при выполнении условий ODbL (раздел 6 документа). Растровую подложку рендерим самостоятельно — право на оформление остаётся за нами. | Атрибуция «© OpenStreetMap contributors» обязательна ([правила OSMF](https://osmfoundation.org/wiki/Licence/Attribution_Guidelines)); условия ODbL — сохранение лицензии производной базы ([4.4](https://opendatacommons.org/licenses/odbl/1-0/)), уведомления ([4.2–4.3](https://opendatacommons.org/licenses/odbl/1-0/)) и предоставление получателям машинно-читаемой производной базы или описания изменений ([4.6](https://opendatacommons.org/licenses/odbl/1-0/)). Страница [Северо-Западного федерального округа](https://download.geofabrik.de/russia/northwestern-fed-district.html) публикует датированные копии архивов (например `northwestern-fed-district-260101.osm.pbf`, метка времени публикации в каталоге — 2026-01-01 23:59 UTC) — основа воспроизводимости. |
| **Protomaps Basemap (PMTiles)** | [Готовая векторная базовая карта (basemap)](https://docs.protomaps.com/basemaps/downloads) распространяется как скачиваемый PMTiles под ODbL как Produced Work; регион извлекается командой `pmtiles extract`, ежедневные сборки снабжены хешами BLAKE3. Хранение и распространение пакета допустимы; авторы рекомендуют копировать файл в собственное хранилище, URL сборок могут меняться. | Атрибуция OSM обязательна. [Дополнительные условия зависят от слоёв](https://github.com/protomaps/basemaps/blob/main/LICENSE_DATA.md): landcover (ESA WorldCover) — [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), который требует сохранить указание авторства, дать ссылку на лицензию и отметить внесённые изменения — одного текста лицензии в пакете недостаточно; стандартные POI-иконки — MIT (уведомление сохраняется в пакете), Natural Earth — public domain. Для текущего XYZ-рендерера PMTiles требует дополнительного рендера в PNG. |

**Исключено:** скачивание готового города с `tile.openstreetmap.org`. Официальная
[политика сервиса](https://operations.osmfoundation.org/policies/tiles/) (проверена
2026-12-19) прямо запрещает массовую предварительную загрузку тайлов и сборку офлайн-архивов
(раздел 4 «Prohibited: bulk downloading and offline use»); офлайн-использование этого
сервиса не допускается.

## 3. Рекомендация

Для первого пакета рекомендуем **данные OSM через Geofabrik → собственный растровый рендер
в QGIS → ZIP с каталогом PNG XYZ**.

Основания:

- результат сразу совместим с текущим XYZ-рендерером P1.4 — без конвертации форматов;
- полный контроль оформления: собственные цвета дорог и зданий, подписи на русском,
  фиксированные шрифты — оформление не наследует условия стороннего стиля;
- простая лицензионная цепочка: данные ODbL с понятным порядком выполнения (раздел 6),
  оформление — наша собственность;
- Geofabrik публикует датированные копии архивов — исходник фиксируется URL, датой данных
  и хешем, пакет воспроизводим.

**Запасной кандидат — Protomaps PMTiles** удобнее по получению готовых векторных тайлов
региона, но для текущего растрового рендерера требует дополнительного преобразования в PNG
либо развития рендерера; дополнительная связь слоёв landcover (CC BY 4.0) и иконок (MIT)
усложняет пакет лицензий. К нему стоит вернуться, если самостоятельное оформление в QGIS
не приживётся или потребуется покрытие крупной области.

## 4. Область и оценка размера

Первый пакет — центр Петрозаводска:

- границы WGS84 в порядке `west, south, east, north`: `[34.32, 61.775, 34.40, 61.805]`;
- масштабы `12–16`;
- проекция EPSG:3857 (Web Mercator), схема XYZ без инверсии Y (север сверху), PNG 256×256.

Покрытие полными тайлами, пересчитанное по стандартной формуле XYZ
(`x = ⌊(lon+180)/360·2^z⌋`, `y = ⌊(1 − ln(tan φ + 1/cos φ)/π)/2·2^z⌋`):

| Масштаб | Диапазон x | Диапазон y | Число тайлов |
|---|---|---|---:|
| 12 | 2438–2439 | 1147–1147 | 2 |
| 13 | 4876–4878 | 2294–2295 | 6 |
| 14 | 9753–9757 | 4588–4591 | 20 |
| 15 | 19507–19515 | 9177–9183 | 63 |
| 16 | 39015–39030 | 18355–18367 | 208 |
| **Всего** | | | **299** |

При предположении 20–80 КиБ на PNG объём изображений оценивается в **5,8–23,4 МиБ**
(299 × 20–80 КиБ = 5980–23920 КиБ). Это расчётная оценка, а не измеренный размер: исходные
геоданные, сложность оформления и накладные расходы пакета учитываются отдельно при сборке.
Фактическое покрытие выходит за заданный прямоугольник до границ крайних тайлов (таблица
диапазонов выше служит проверкой полноты каталога).

## 5. Воспроизводимая подготовка пакета (рекомендованный кандидат)

Полностью определённый маршрут Geofabrik → QGIS → каталог XYZ. Сборка в этот этап не входит;
рецепт фиксируется до её выполнения.

### 5.1 Исходные данные

1. На странице [Северо-Западного федерального округа](https://download.geofabrik.de/russia/northwestern-fed-district.html)
   открыть «raw directory index» и взять **датированную** копию, а не `-latest`:
   `northwestern-fed-district-YYMMDD.osm.pbf` (исходная база для лицензии) и
   `northwestern-fed-district-YYMMDD-free.gpkg.zip` той же даты (готовые слои для QGIS).
2. Зафиксировать в manifest: точный URL каждого файла; метку времени публикации
   выбранного файла — колонка «date» (Last modified) записи в raw directory index. Она
   отражает время публикации файла и не подтверждает временную границу данных OSM:
   граница данных берётся из встроенных метаданных выбранного `.osm.pbf`
   (`osmosis_replication_timestamp` в заголовке PBF, например командой
   `osmium fileinfo -e`), а если инструмент недоступен — в manifest записывается
   `unknown`. Имя файла `YYMMDD` границей данных не является; строка «contains all OSM
   data up to …» на странице региона относится к текущему `-latest`.
   Локально вычислить SHA-256 обоих файлов. На сервере Geofabrik публикуются `.md5` —
   использовать их как дополнительную проверку целостности, но в manifest записывать
   именно SHA-256, вычисленный после загрузки.
3. Не заменять датированный файл `-latest` без пересборки пакета и обновления manifest.

### 5.2 Проект QGIS и оформление

1. Инструменты и версии фиксируются до начала работы (например QGIS 3.44 с LTR-веткой,
   GDAL из состава QGIS, шрифты Noto Sans Regular указанной версии) — версии попадают в
   manifest. Сетевые слои (WMS/XYZ-подложки) в проект **не добавлять**: подложка должна
   собираться только из локальных данных.
2. Импортировать из `.gpkg` слои: `gis_osm_roads_free_1`, `gis_osm_water_a_free_1`,
   `gis_osm_buildings_a_free_1`, `gis_osm_places_free_1`, `gis_osm_landuse_a_free_1`.
   Проект — в CRS EPSG:3857.
3. Оформление задаётся **законченным сценарием** `build_map_style.py` — он выполняется в
   Python-консоли QGIS 3.44 (заменить `GPKG`, `PROJECT` и `STYLE_DIR` на локальные пути
   из раздела 5.1) и сам создаёт проект, стили и подписи. Ключевые соглашения сценария:

   - Единицы ширин линий — **миллиметры бумаги** (`width_unit: MM`); значения ниже — в мм.
   - Условия «виден на масштабе z» реализуются диапазонами **знаменателя масштаба**
     правил, а не отдельными проектами. По `isScaleOK` правило активно при
     `maximumScale ≤ знаменатель < minimumScale` (0 — без ограничения). При XYZ-экспорте
     масштаб считается в метрах EPSG:3857 без широтной поправки (поправка
     `cos(latitude)` описывает разрешение на поверхности, а рендер метатайлов идёт в
     метрах проекции — см. `qgsscalecalculator.cpp` и `qgsalgorithmxyztiles.cpp` QGIS
     3.44): `M(z) = 156543,03392 / 2^z · 96 / 0,0254` → `z12 ≈ 144448`, `z13 ≈ 72224`,
     `z14 ≈ 36112`, `z15 ≈ 18056`, `z16 ≈ 9028`. Границы правил — середины между
     соседними знаменателями (`108336`, `54168`, `27084`, `13542`), поэтому каждый
     масштаб попадает ровно в одно правило даже при заметном отклонении знаменателя.
   - Порядок наложения слоёв задан явно (custom layer order; первый элемент списка —
     верхний слой, рисуется последним): `places → roads → buildings → water → landuse`,
     то есть подписи всегда поверх дорог.
   - Подписи `places` — поле `name`, шрифт Noto Sans Regular с белым буфером 0,6 мм,
     размеры: 10 pt на z12–13, 12 pt на z14–15, 14 pt на z16; дороги подписями не
     сопровождаются в первом пакете.

   ```python
   # build_map_style.py — выполняется в Python-консоли QGIS 3.44.
   import os

   from qgis.core import (
       QgsCoordinateReferenceSystem, QgsFillSymbol, QgsLineSymbol,
       QgsPalLayerSettings, QgsProject, QgsRuleBasedLabeling,
       QgsRuleBasedRenderer, QgsTextBufferSettings, QgsTextFormat,
       QgsUnitTypes, QgsVectorLayer,
   )
   from qgis.PyQt.QtGui import QColor, QFont

   GPKG = "/путь/к/northwestern-fed-district-YYMMDD-free.gpkg"
   PROJECT = "/путь/к/petrozavodsk-center.qgz"
   STYLE_DIR = "/путь/к/стилям"

   # Явно создаём выходные каталоги: сохранение стилей и проекта не должно
   # падать из-за отсутствующего пути.
   os.makedirs(STYLE_DIR, exist_ok=True)
   os.makedirs(os.path.dirname(PROJECT), exist_ok=True)

   # Ориентировочные знаменатели масштабов XYZ-рендера (M(z) выше, метры EPSG:3857).
   SCALE_Z12, SCALE_Z13, SCALE_Z14, SCALE_Z15, SCALE_Z16 = 144448, 72224, 36112, 18056, 9028
   # Границы правил — середины между знаменателями соседних масштабов.
   BOUND_12_13, BOUND_13_14, BOUND_14_15, BOUND_15_16 = 108336, 54168, 27084, 13542

   project = QgsProject.instance()
   # Консоль QGIS может быть привязана к проекту с чужими слоями: явно
   # начинаем с пустого проекта.
   project.clear()
   project.setCrs(QgsCoordinateReferenceSystem("EPSG:3857"))

   def add_layer(name):
       layer = QgsVectorLayer(f"{GPKG}|layername={name}", name, "ogr")
       if not layer.isValid():
           raise RuntimeError(f"слой {name} не открылся из {GPKG}")
       project.addMapLayer(layer)
       return layer

   landuse = add_layer("gis_osm_landuse_a_free_1")
   water = add_layer("gis_osm_water_a_free_1")
   buildings = add_layer("gis_osm_buildings_a_free_1")
   roads = add_layer("gis_osm_roads_free_1")
   places = add_layer("gis_osm_places_free_1")

   def line_rule(classes, color, width_mm, maximum_scale, minimum_scale):
       # В конструкторе правила сначала maximumScale (меньший знаменатель,
       # сильнее приближение), затем minimumScale (больший знаменатель,
       # сильнее отдаление).
       symbol = QgsLineSymbol.createSimple({
           "line_color": color, "line_width": str(width_mm),
           "width_unit": "MM", "capstyle": "round", "joinstyle": "round",
       })
       names = ", ".join(f"'{value}'" for value in classes)
       return QgsRuleBasedRenderer.Rule(
           symbol, maximum_scale, minimum_scale, f'"fclass" IN ({names})')

   def road_group(classes, color, width_1213, width_14, width_1516, first_minimum):
       # Фазы группы: z12–13 (для поздних групп — только z13), z14, z15–16.
       root = QgsRuleBasedRenderer.Rule(None)
       for maximum_scale, minimum_scale, width in [
           (BOUND_13_14, first_minimum, width_1213),
           (BOUND_14_15, BOUND_13_14, width_14),
           (0, BOUND_14_15, width_1516),
       ]:
           root.appendChild(line_rule(
               classes, color, width, maximum_scale, minimum_scale))
       return root

   roads_root = QgsRuleBasedRenderer.Rule(None)
   roads_root.appendChild(road_group(
       ["motorway", "trunk", "motorway_link", "trunk_link"],
       "#E892A2", 1.0, 1.6, 2.4, 0))
   roads_root.appendChild(road_group(
       ["primary", "secondary", "primary_link", "secondary_link"],
       "#FCD6A4", 0.8, 1.3, 2.0, 0))
   roads_root.appendChild(road_group(
       ["tertiary", "tertiary_link", "unclassified", "residential",
        "living_street", "service"],
       "#FFFFFF", 0.5, 0.8, 1.2, BOUND_12_13))
   roads.setRenderer(QgsRuleBasedRenderer(roads_root))

   landuse_root = QgsRuleBasedRenderer.Rule(None)
   landuse_root.appendChild(QgsRuleBasedRenderer.Rule(
       QgsFillSymbol.createSimple({"color": "#ADD19E", "outline_style": "no"}),
       0, 0, "\"fclass\" IN ('forest', 'wood')"))
   landuse.setRenderer(QgsRuleBasedRenderer(landuse_root))

   water.setRenderer(QgsRuleBasedRenderer(QgsRuleBasedRenderer.Rule(
       QgsFillSymbol.createSimple({
           "color": "#AAD3DF", "outline_color": "#9CBEC9",
           "outline_width": "0.4", "outline_width_unit": "MM"}),
       0, 0)))

   buildings.setRenderer(QgsRuleBasedRenderer(QgsRuleBasedRenderer.Rule(
       QgsFillSymbol.createSimple({
           "color": "#D9D0C9", "outline_color": "#C0B4A8",
           "outline_width": "0.4", "outline_width_unit": "MM"}),
       0, BOUND_13_14)))

   def label_rule(size_pt, maximum_scale, minimum_scale):
       settings = QgsPalLayerSettings()
       settings.fieldName = "name"
       settings.placement = QgsPalLayerSettings.AroundPoint
       settings.dist = 1.0  # миллиметры
       text_format = QgsTextFormat()
       text_format.setFont(QFont("Noto Sans"))
       text_format.setSize(size_pt)
       text_format.setSizeUnit(QgsUnitTypes.RenderPoints)
       text_format.setColor(QColor("#4A4A46"))
       buffer = QgsTextBufferSettings()
       buffer.setEnabled(True)
       buffer.setSize(0.6)
       buffer.setSizeUnit(QgsUnitTypes.RenderMillimeters)
       buffer.setColor(QColor("#FFFFFF"))
       text_format.setBuffer(buffer)
       settings.setFormat(text_format)
       return QgsRuleBasedLabeling.Rule(settings, maximum_scale, minimum_scale)

   labeling_root = QgsRuleBasedLabeling.Rule(None)
   labeling_root.appendChild(label_rule(10, BOUND_13_14, 0))            # z12–13
   labeling_root.appendChild(label_rule(12, BOUND_15_16, BOUND_13_14))  # z14–15
   labeling_root.appendChild(label_rule(14, 0, BOUND_15_16))            # z16
   places.setLabeling(QgsRuleBasedLabeling(labeling_root))
   places.setLabelsEnabled(True)

   layer_tree = project.layerTreeRoot()
   layer_tree.setHasCustomLayerOrder(True)
   # Порядок отрисовки: первый элемент списка — верхний слой (рисуется
   # последним), последний элемент — нижний. Подписи всегда поверх дорог.
   layer_tree.setCustomLayerOrderByIds([
       places.id(), roads.id(), buildings.id(), water.id(), landuse.id()])

   for layer, name in [(landuse, "landuse"), (water, "water"),
                       (buildings, "buildings"), (roads, "roads"),
                       (places, "places")]:
       # saveNamedStyle в PyQGIS возвращает кортеж (сообщения, флаг успеха).
       message, saved = layer.saveNamedStyle(f"{STYLE_DIR}/{name}.qml")
       if not saved:
           raise RuntimeError(f"стиль {name}: {message}")

   if not project.write(PROJECT):
       raise RuntimeError("проект не сохранён")
   print("проект и стили сохранены")
   ```

4. После выполнения сценария проверить в QGIS порядок слоёв (custom layer order) и
   фактическую видимость правил на каждом масштабе 12–16: правило включается и выключается
   на границах диапазонов из сценария; результат проверки фиксируется вместе с manifest.
5. Версии инструментов, шрифтов и путь к стилям фиксируются для manifest (см. раздел 6)
   до экспорта.

### 5.3 Экспорт тайлов

Алгоритм Processing **`native:tilesxyzdirectory`** («Generate XYZ tiles (Directory)»,
[документация QGIS 3.44](https://docs.qgis.org/3.44/en/docs/user_manual/processing_algs/qgis/rastertools.html#generate-xyz-tiles-directory))
официально создаёт каталог XYZ из текущего проекта. Параметры:

| Параметр | Значение |
|---|---|
| `EXTENT` | `34.32, 34.40, 61.775, 61.805 [EPSG:4326]` |
| `ZOOM_MIN` / `ZOOM_MAX` | `12` / `16` |
| `DPI` | `96` |
| `TILE_FORMAT` | `0` (PNG) |
| `TILE_WIDTH` / `TILE_HEIGHT` | `256` / `256` |
| `TMS_CONVENTION` | `false` (XYZ: y отсчитывается сверху) |
| `ANTIALIAS` | `true` |
| `METATILESIZE` | `4` (меньше разрывов подписей на стыках) |
| `BACKGROUND_COLOR` | непрозрачный `#F2EFE9` |
| `OUTPUT_DIRECTORY` | `petrozavodsk-center/tiles` |

**Порядок координат отличается от bbox раздела 4:** параметр `EXTENT` в QGIS задаётся как
`xmin, xmax, ymin, ymax`, а не `west, south, east, north` — значения выше уже переставлены.
**Аннотация `[EPSG:4326]` обязательна:** параметры обрабатываются в CRS проекта
(EPSG:3857), и без неё градусы были бы поняты как метры Web Mercator — область у нулевого
меридиана вместо Петрозаводска. С аннотацией QGIS перепроектирует значения сам, и только
после этого расширяет область до границ тайлов. Каталоги пакета создаются явно до запуска
алгоритма: `mkdir -p petrozavodsk-center/tiles`.

### 5.4 Проверки после экспорта

- Полнота каталога: `find tiles -name '*.png' | wc -l` → **299**; диапазоны `x`/`y` по
  масштабам совпадают с таблицей раздела 4 (включая крайние тайлы `z12 x=2438..2439`,
  `z16 x=39015..39030, y=18355..18367`).
- Размер каждого PNG — 256×256 (например `identify` из ImageMagick на выборке и на крайних
  тайлах).
- Подписи на стыках тайлов (метатайлы): выборочная проверка границ между тайлами на z15–16.
- Итоговый объём каталога сравнить с оценкой 5,8–23,4 МиБ и зафиксировать фактическое число
  в manifest.
- `SHA256SUMS` по manifest, `ATTRIBUTION.txt`, содержимому `LICENSES/` и всем тайлам
  (`sha256sum`); итоговый ZIP собирается из каталога вместе с этими файлами.

## 6. Формат поставки

```text
petrozavodsk-center/
  manifest.json
  ATTRIBUTION.txt
  LICENSES/
    ODbL-1.0.txt
  SHA256SUMS
  tiles/
    z/x/y.png
```

`manifest.json` (пример содержимого):

```json
{
  "name": "petrozavodsk-center",
  "format": "xyz-png",
  "bbox_wsen": [34.32, 61.775, 34.40, 61.805],
  "crs": "EPSG:3857",
  "scheme": "xyz",
  "tile_size": 256,
  "minzoom": 12,
  "maxzoom": 16,
  "tile_count": 299,
  "attribution": "© OpenStreetMap contributors",
  "license": "ODbL-1.0",
  "source": {
    "provider": "Geofabrik",
    "region": "northwestern-fed-district",
    "url_osm_pbf": "<URL датированного .osm.pbf>",
    "url_gpkg": "<URL датированного .gpkg.zip>",
    "osm_pbf_last_modified": "<метка времени файла из raw directory index>",
    "osm_data_date": "<osmosis_replication_timestamp из заголовка PBF или \"unknown\">",
    "sha256_osm_pbf": "<…>",
    "sha256_gpkg": "<…>"
  },
  "tools": { "qgis": "<версия>", "gdal": "<версия>", "fonts": "<Noto Sans, версия>" },
  "style": "<версия оформления из репозитория>"
}
```

Выполнение ODbL при распространении пакета:

- [4.2](https://opendatacommons.org/licenses/odbl/1-0/): в пакет включаются текст ODbL
  (`LICENSES/ODbL-1.0.txt`) и уведомления об источнике;
- [4.3](https://opendatacommons.org/licenses/odbl/1-0/): Produced Work (PNG-подложка)
  сопровождается notice об источнике — атрибуция возле карты (раздел 7);
- [4.6](https://opendatacommons.org/licenses/odbl/1-0/): получателям предоставляется
  машинно-читаемая производная база — датированный исходник Geofabrik по URL и SHA-256 из
  manifest, бесплатно при распространении через интернет; при физической поставке — по
  разумной стоимости изготовления. Включать сами исходники (сотни МБ) в пакет не требуется;
- [4.7](https://opendatacommons.org/licenses/odbl/1-0/): на данные не накладываются
  дополнительные технические ограничения.

Права на оформление: палитра, стили `.qml`, проект `.qgz` и manifest — собственная работа
проекта Sentinel Mesh; права на данные OSM остаются за OpenStreetMap и участниками.
Собственные материалы оформительского характера предлагается распространять вместе с
пакетом под CC0, чтобы получатель мог свободно сочетать их с данными ODbL — окончательный
выбор за пользователем.

## 7. Атрибуция

- В пакете: `ATTRIBUTION.txt` с текстом «© OpenStreetMap contributors», ссылкой на
  <https://openstreetmap.org/copyright> и указанием ODbL; текст лицензии — в `LICENSES/`.
- В приложении: строка «© OpenStreetMap contributors» видна возле карты (угол карты по
  [правилам OSMF](https://osmfoundation.org/wiki/Licence/Attribution_Guidelines)); сворачивать
  её допустимо, если сведения о лицензии остаются доступными через «(i)» или меню. Сведения
  о лицензии должны быть доступны **без сети** — текст из пакета, а не только ссылка.

## 8. Совместимость с текущим рендерером (P1.4)

Сверено с фиксированным снимком P1.4 (`e41664b`,
[MAP-20261219-021](../handoff/completed/MAP-20261219-021.md)):

- **Подходит:** каталог `tiles/z/x/y.png` читается рендерером при передаче пути через
  `AppDependencies.production(localTileDirectory: ...)`; XYZ без инверсии Y и PNG 256×256 —
  ровно тот формат, который рендерер ожидает. Предложенный пакет совместим с текущим
  XYZ-рендерером.
- **Не подходит «из коробки»:** ZIP-архив, `manifest.json`, PMTiles и MBTiles рендерер
  самостоятельно не открывает; нужен этап подключения.
- Этап подключения должен предусмотреть: распаковку ZIP (или поставку каталогом) и передачу
  пути в `localTileDirectory`; отображение атрибуции возле карты офлайн; начальное положение
  камеры на область пакета (сейчас камера стартует в `(0, 0)`); поддержку диапазона
  масштабов 12–16 — запрос z17 уйдёт в отсутствующие файлы и получит заглушки (рендерер это
  переживает, но UX лучше ограничить); штатный запуск пока не передаёт каталог вообще.
- Чтение manifest.json рендерером не требуется для работы, но пригодится для проверки
  целостности и начальной камеры — парсер в этапе подключения.

## 9. Открытые вопросы и следующие шаги

1. Согласовать пользователем выбор источника (Geofabrik-конвейер против Protomaps PMTiles)
   и области первого пакета.
2. При сборке зафиксировать фактические URL/дату/SHA-256 исходников и фактический объём
   пакета в manifest (в этот этап не входит).
3. Решить цикл обновления подложки (периодичность пересборки из нового датированного
   исходника) — отдельное решение.
4. Этап подключения к приложению: распаковка, передача каталога, атрибуция, начальная
   камера, ограничение масштабов — планировать после приёмки P1.4.
