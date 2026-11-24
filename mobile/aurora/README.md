# Нативная оболочка ОС Аврора

Проверенный SDK: **Flutter-Aurora 3.41.4 / Dart 3.11**, Aurora SDK 5.2.1,
ARMv7hl. Полный процесс сборки описан в [docs/build.md](../../docs/build.md).

`bash tool/aurora.sh prepare` создаёт CMake, main.cpp, desktop, иконки и RPM spec
официальной командой `flutter-aurora create --platforms=aurora`, в отдельной
временной папке. Затем копирует только `aurora/` в проект. Dart-код, Android,
pubspec и тесты не перезаписываются. Если `CMakeLists.txt` уже существует,
повторная генерация не выполняется, ваши последующие изменения сохраняются.

Это намеренная генерация из установленного SDK: между версиями менялись
embedder, линковка, сгенерированные плагины и RPM-макросы. Копировать шаблоны
старой версии или выдавать непроверенный CMake за готовую оболочку нельзя.

```bash
# из корня репозитория
task doctor
task build:aurora
```

Скрипт `build`/`run` автоматически выполняет `prepare` при первом запуске.
Нативная сборка требует установленный **Aurora SDK (BT)** или Platform SDK.
Настройте путь в Flutter-Aurora согласно официальной документации.

ARMv7hl RPM собран и проверен в SDK, включая библиотеку Go внутри пакета.
Установка и запуск на физическом устройстве пока не проверены.

Источники:

- https://developer.auroraos.ru/doc/extended/flutter/flutter_development/install
- https://developer.auroraos.ru/doc/extended/flutter/flutter_development/hello_world
- https://developer.auroraos.ru/doc/extended/flutter/migration_guide/3.35.7_to_3.41.4
