# M1.3.1 — сетевой C ABI и Dart FFI

## Граница и жизненный цикл

`core/bridge` держит один `node.Engine` на процесс и использует тот же
`repository.Database`, что и профильный FFI. `core/transport/ffi.Adapter`
реализует существующий `transport.Transport`. Flutter получает типизированный
API в `GoBridge.network` (`mobile/lib/core/network_bridge.dart`). Это
подготовленная граница: production UI не запускает Engine, пока нет реального
BLE-адаптера. Сетевой protobuf обрабатывается только в Go; Dart передаёт
`Uint8List` полного пакета, не разбирая его поля.

Порядок работы платформенного адаптера:

1. `GoBridge.initialize(databasePath)`, затем `bridge.network.initialize()`.
   Повторная инициализация сети безопасна. Профиль и NodeID читаются из
   существующей SQLite базы при старте Engine.
2. `session = bridge.network.start()`; получить команду `start` через
   `pollCommand()` или `watchCommands()`. Запустить нативный транспорт и
   вызвать `complete(command)` либо `complete(command, error: '...')`.
3. При создании прямого линка вызвать `emit(session, Connected)` с временным
   `ConnectionId`. Go поставит `send` с полным HELLO-пакетом. Передать
   `command.data` платформенному BLE, затем сообщить результат `complete`.
4. Когда платформенный транспорт собрал полный входящий пакет, вызвать
   `emit(session, Received, data: bytes)`. При разрыве — `Disconnected`.
   Асинхронный сбой отправки — `SendFailed`. Снимок `neighbors()` отражает
   только валидные HELLO; `lastError()` сообщает последнюю ошибку Engine и/или
   адаптера.
5. Вызвать `bridge.network.stop()`, продолжать читать команды до `stop`,
   остановить нативный транспорт, вызвать `complete(stopCommand)`, затем
   `stopPolling()` и `bridge.close()`. `GoBridge.close()` не допускает закрытия
   во время запущенного Engine. Для аварийного закрытия `Shutdown` в Go сам
   останавливает Engine; тогда платформенная команда STOP может остаться
   непрочитанной, поэтому штатный Dart путь требует явной остановки.

`watchCommands()` создаёт один таймерный polling-поток с интервалом 50 мс
и максимум 16 команд на тик. Он начинает опрос при подписке и отменяет таймер
при `stopPolling()` или отмене подписки. Долгого ожидания в FFI и вызовов Dart
из Go-горутины нет. Нативный BLE не должен ожидать результата отправки
синхронно в UI-потоке.

## Функции C ABI

Все числовые параметры используют `int32_t` и `uint64_t` из `<stdint.h>`;
это важно для 32-битного Aurora ARMv7hl. Профильные `Initialize`, `Shutdown`,
`GetLocalProfile`, `UpdateLocalName`, `FreeCString` не менялись.

| Функция | Назначение |
| --- | --- |
| `int32_t NetworkInitialize(void)` | Создаёт Engine и очередь при открытой БД. |
| `int32_t NetworkStart(uint64_t *session)` | Запускает Engine, выдаёт новый номер сеанса, ставит START. |
| `int32_t NetworkStop(void)` | Идемпотентно останавливает Engine, ставит STOP. |
| `int32_t NetworkEmitEvent(uint64_t session, int32_t type, char *connection, int32_t connectionLen, unsigned char *data, int32_t dataLen, char *failure, int32_t failureLen)` | Входящее событие платформы. |
| `int32_t NetworkPollCommand(uint64_t *session, uint64_t *id, int32_t *type, char **connection, int32_t *connectionLen, unsigned char **data, int32_t *dataLen)` | Неблокирующее чтение следующей команды. |
| `int32_t NetworkCommandResult(uint64_t session, uint64_t id, char *failure, int32_t failureLen)` | Результат выполнения команды; пустая ошибка означает успех. |
| `int32_t NetworkNeighbors(char **json)` | JSON-массив прямых соседей. |
| `int32_t NetworkLastError(char **message)` | Последняя ошибка или `NULL`, если её нет. |
| `void NetworkFree(void *pointer)` | Освобождает все выходные указатели новых функций. |

Тип события: `1=Connected`, `2=Disconnected`, `3=Received`,
`4=SendFailed`. Тип команды: `1=Start`, `2=Stop`, `3=Send`.
`ConnectionID` — непустой UTF-8 длиной не более 128 байт без NUL,
уникальный для физического соединения в пределах сеанса. Входящий пакет:
1–65536 байт. Текст ошибки: 1–512 байт UTF-8 без NUL для неуспеха.
`NetworkNeighbors` возвращает UTF-8 JSON-массив объектов
`{nodeId, name, connectionId, lastSeenUnixMs}`; NodeID — 64 символа hex,
время — UTC Unix milliseconds. Для пустого списка возвращается `[]`.

Код `0` — успех; `NetworkPollCommand` возвращает `1`, если очередь пуста.
Отрицательные коды: `-1` неверные аргументы, `-2` БД/Engine не
инициализированы, `-3` неверное состояние, `-4` очередь заполнена,
`-5` устаревший сеанс или команда, `-6` внутренняя ошибка. На пустой
очереди выходные поля `NetworkPollCommand` обнуляются. При неверных
указателях они не разыменовываются. Все входные длины проверяются **до**
копирования из C памяти. Выходные `connection`, `data`, `json`, `message`
принадлежат вызывающему и освобождаются через `NetworkFree`, включая
ошибочные пути; Dart делает это в `finally`. Входные байты копируются в Go
до возврата функции. Go-указатели через ABI не передаются.

## Очередь, порядок и ошибки

Команды и события FIFO; каждая очередь ограничена 128 элементами.
Отдельно ограничено 128 команд без результата, даже если они уже считаны
polling-вызовом. `Send` возвращает успех после **постановки** команды, не
после физической передачи и не после доставки пользовательского сообщения.
Физический успех/сбой подтверждается `NetworkCommandResult`; сбой `Send`
превращается в событие `SendFailed` для Engine. Пользовательский ACK здесь
не формируется. Если очередь полна, функция немедленно возвращает `-4`,
а адаптер хранит диагностическую ошибку. Потеря события или команды не
маскируется как доставка.

Команды имеют монотонный ID, а вызовы и события — номер сеанса. После
`NetworkStop` непрочитанные SEND и START текущего сеанса отбрасываются,
чтобы STOP поместился в очередь; уже считанные SEND больше не принимают
результат. STOP сохраняется перед START следующего сеанса. Результат
принимается только после выдачи команды через polling. Запоздалые события
предыдущего сеанса возвращают `-5`. Отсутствие результата ограничивает
дальнейшую постановку команд; автоматического тайм-аута нет, поскольку
длительность операции и политика отмены зависят от платформенного BLE.
Адаптер платформы должен всегда сообщать результат команды, включая
тайм-аут, установленный его собственным API. `Shutdown` удаляет очереди
вместе с Engine; повторное открытие БД создаёт новый адаптер.

Пример Dart (схематично, после реализации платформенного BLE):

```dart
final bridge = GoBridge()..initialize(databasePath);
bridge.network.initialize();
final session = bridge.network.start();
final subscription = bridge.network.watchCommands().listen((command) async {
  try {
    switch (command.type) {
      case TransportCommandType.start: await radio.start();
      case TransportCommandType.stop: await radio.stop();
      case TransportCommandType.send:
        await radio.send(command.connection!, command.data!);
    }
    bridge.network.complete(command);
  } catch (error) {
    bridge.network.complete(command, error: error.toString());
  }
});
// В callback нативного транспорта:
bridge.network.emit(session,
  TransportEvent(TransportEventType.received, ConnectionId(linkId), data: packet));
// При закрытии: network.stop(); обработать STOP; subscription.cancel();
// network.stopPolling(); bridge.close().
```

Здесь `radio` — будущий нативный BLE-адаптер. Тестовый транспорт живёт
только в `mobile/tool/network_ffi_test.dart`. Два независимых Dart процесса
имеют разные SQLite-профили и через реальный FFI обмениваются HELLO; тест
не доказывает работу BLE или Aurora-устройства.
