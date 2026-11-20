# Нативная оболочка ОС Аврора

Целевой SDK: **Flutter-Aurora 3.41.4 / Dart 3.11**, ОС Аврора 5.2.1.

`bash tool/aurora.sh prepare` создаёт CMake, main.cpp, desktop, иконки и RPM spec
официальной командой `flutter-aurora create --platforms=aurora`, в отдельной
временной папке. Затем копирует только `aurora/` в проект. Dart-код, Android,
pubspec и тесты не перезаписываются. Если `CMakeLists.txt` уже существует,
повторная генерация не выполняется, ваши последующие изменения сохраняются.

Это намеренная генерация из установленного SDK: между версиями менялись
embedder, линковка, сгенерированные плагины и RPM-макросы. Копировать шаблоны
старой версии или выдавать непроверенный CMake за готовую оболочку нельзя.

```bash
export FLUTTER_AURORA=/path/to/flutter_aurora/bin/flutter
bash tool/aurora.sh doctor
bash tool/aurora.sh build --debug --target-platform=aurora-arm64
bash tool/aurora.sh run -d DEVICE_ID
```

Скрипт `build`/`run` автоматически выполняет `prepare` при первом запуске.
Нативная сборка требует установленный **Aurora SDK (BT)** или Platform SDK.
Настройте путь в Flutter-Aurora согласно официальной документации.

На машине разработки этого изменения Aurora SDK отсутствовал; RPM и запуск на
ОС Аврора не проверены. `aurora/CMakeLists.txt` появится после первого `prepare`.

Источники:

- https://developer.auroraos.ru/doc/extended/flutter/flutter_development/install
- https://developer.auroraos.ru/doc/extended/flutter/flutter_development/hello_world
- https://developer.auroraos.ru/doc/extended/flutter/migration_guide/3.35.7_to_3.41.4
