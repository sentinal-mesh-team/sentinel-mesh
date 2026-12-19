# Заметки исполнителя · caeb6c-developer-r1

Роль: разработчик Sentinel Mesh (`.agents/roles/developer.md`).
Этап P1.6: стабилизация `TestTwoNodesExchangeHelloAndDisconnect` — разовый
race-сбой из прогона P1.5 ([DB-20261219-020]). Владелец: developer-r1,
тред thr_ie2ancsjai (цепочка 130505, новый этап). Общий handoff ведёт
координатор.

## Ревизии и окружение

- Worktree `/home/mortykurka/Programming/projects/sentinel-mesh-hello-test`,
  ветка `feature/stabilize-hello-reconnect-test` от `main` `dd994a1`
  (этап независим от P1.5; целевой тест совпадает с main), дерево чистое.
- Go 1.27.4 на хосте. Сборка/проверки: `task core:check` + три команды
  `go test` из `core/` по плану архитектора.

## Причина сбоя (подтверждена архитектором)

Контракт транспорта требует `Connected` до `Received` для линка. Тест
создавал общий барьер `sendGate` один раз: при начальном подключении он
работал (обе публикации Connected до close(gate)), а при переподключении
барьер уже закрыт — HELLO узла A мог попасть в FIFO узла B раньше
события `Connected("b-a")`. Engine корректно отклоняет пакет неизвестного
линка → сосед B не восстанавливается, waitFor падает.

## План правок (только core/node/engine_test.go)

1. Помощник `connectPair(ctx, t, a, b, aConn, bConn)`: новый барьер на
   каждое подключение, установка в оба транспорта под их mutex, обе
   публикации Connected с проверкой ошибок, `defer close(gate)` —
   освобождение и при ошибке. Низкоуровневый `emit` не меняется.
2. Помощник применяется при начальном подключении и переподключении.
3. Повторный Connected сохраняется; проверка «лишнего HELLO» переносится
   после `waitFor` опустошения соседей (дубликат стоит в FIFO раньше
   Disconnected), счётчики обоих узлов == 1.
4. Ожидания соседей — локальные помощники с фазой и диагностикой
   (соседи, счётчики, LastError), тайм-аут 2 с не увеличивается.
5. Финальная проверка `LastError` обоих Engine пустой; Stop и повторный
   Stop сохранены.

## Проверки плана

- `task core:check`
- `go test -race ./node -run '^TestTwoNodesExchangeHelloAndDisconnect$' -count=100`
- `go test ./... -count=1` и `go test -race ./... -count=1`

## Контрольные точки

- [x] 2026-12-19: контекст, worktree/ветка от main, чтение go-core,
  отчёта P1.5 и контракта транспорта.
- [x] 2026-12-19: реализация. Изменён только core/node/engine_test.go
  (+72/−23): помощник connectPair (новый барьер на подключение, установка
  под mutex обеих сторон, defer close), локальный waitNeighbours с фазой
  и диагностикой (2 с), перенос проверки счётчиков после опустошения
  соседей, Sleep(10ms) убран, финальная проверка LastError, Stop и
  повторный Stop сохранены.
- [x] 2026-12-19: проверки — task core:check; 100 race-повторов целевого
  теста (6,7 с); go test ./... -count=1; go test -race ./... -count=1.
  Все успешны; отдельный дефект Engine не потребовался.
- [x] 2026-12-19: commit (русское сообщение), push, PR на русском.
