package node

import (
	"context"
	"errors"
	"fmt"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/repository"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/transport"
)

// transitClock — управляемые часы очереди B: срок и его граница проверяются
// без Sleep, часы переживают перезапуск узла.
type transitClock struct {
	mu  sync.Mutex
	now time.Time
}

func newTransitClock() *transitClock {
	return &transitClock{now: time.UnixMilli(1_700_000_000_000)}
}

func (c *transitClock) Now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.now
}

func (c *transitClock) advance(d time.Duration) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.now = c.now.Add(d)
}

// transitNode — участник стенда с настоящей временной базой: путь фиксирован,
// база закрывается и открывается повторно при перезапусках узла.
type transitNode struct {
	name    string
	dbPath  string
	db      *repository.Database
	queue   *repository.TransitQueue
	engine  *Engine
	link    *recordingTransport
	profile repository.LocalProfile
}

func (n *transitNode) openDB(t *testing.T) {
	t.Helper()
	db, err := repository.Open(filepath.Join(n.dbPath, n.name+".db"))
	if err != nil {
		t.Fatal(err)
	}
	n.db = db
	profile, err := db.EnsureLocalProfile(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.UpdateLocalName(context.Background(), n.name); err != nil {
		t.Fatal(err)
	}
	n.profile = profile
	t.Cleanup(func() { _ = n.db.Close() })
}

func (n *transitNode) closeDB() {
	_ = n.db.Close()
}

func (n *transitNode) newQueue(t *testing.T, clock *transitClock, maxMessages int) {
	queue, err := repository.NewTransitQueue(n.db, repository.TransitQueueOptions{
		TTL: 10 * time.Minute, MaxMessages: maxMessages, Now: clock.Now,
	})
	if err != nil {
		t.Fatal(err)
	}
	n.queue = queue
}

// transitStand — хостовый стенд A→B→C: настоящие базы, memoryTransport с
// записью кадров, синхронизированное подключение пар из P1.6 и управляемые
// часы очереди B.
type transitStand struct {
	t     *testing.T
	ctx   context.Context
	clock *transitClock

	a, b, c transitNode
	aLink   *recordingTransport
	bLink   *recordingTransport
	cLink   *recordingTransport

	abConn, bcConn [2]transport.ConnectionID
	connections    int
}

func newTransitStand(t *testing.T) *transitStand {
	s := &transitStand{t: t, ctx: context.Background(), clock: newTransitClock()}
	s.a.name, s.b.name, s.c.name = "a", "b", "c"
	s.a.dbPath, s.b.dbPath, s.c.dbPath = t.TempDir(), t.TempDir(), t.TempDir()
	s.a.openDB(t)
	s.b.openDB(t)
	s.c.openDB(t)
	s.aLink = &recordingTransport{memoryTransport: newMemoryTransport()}
	s.bLink = &recordingTransport{memoryTransport: newMemoryTransport()}
	s.cLink = &recordingTransport{memoryTransport: newMemoryTransport()}
	s.a.link, s.b.link, s.c.link = s.aLink, s.bLink, s.cLink
	s.aLink.link("a-b-base", s.bLink.memoryTransport, "b-a-base")
	s.bLink.link("b-a-base", s.aLink.memoryTransport, "a-b-base")
	s.bLink.link("b-c-base", s.cLink.memoryTransport, "c-b-base")
	s.cLink.link("c-b-base", s.bLink.memoryTransport, "b-c-base")
	return s
}

func (s *transitStand) nextConnection(prefix string) transport.ConnectionID {
	s.connections++
	return transport.ConnectionID(fmt.Sprintf("%s-%d", prefix, s.connections))
}

// connectPairSync синхронизированно поднимает пару (барьер P1.6) и ждёт
// взаимной идентификации; возвращает идентификаторы соединений для разрыва.
func (s *transitStand) connectPairSync(
	aNode, bNode *transitNode, prefix string,
) (transport.ConnectionID, transport.ConnectionID) {
	if aNode.engine == nil || bNode.engine == nil {
		s.t.Fatalf("движки пары не запущены: a=%v b=%v", aNode.engine, bNode.engine)
	}
	aConnection, bConnection := s.nextConnection(prefix), s.nextConnection(prefix)
	// Новые идентификаторы соединений регистрируются в маршрутах
	// memoryTransport: каждый повтор подключения использует свежие ID.
	aNode.link.link(aConnection, bNode.link.memoryTransport, bConnection)
	bNode.link.link(bConnection, aNode.link.memoryTransport, aConnection)
	connectPair(s.ctx, s.t, aNode.link.memoryTransport, bNode.link.memoryTransport,
		aConnection, bConnection)
	waitForNeighbor(s.t, aNode.engine, bNode.profile.ID)
	waitForNeighbor(s.t, bNode.engine, aNode.profile.ID)
	switch {
	case aNode == &s.a && bNode == &s.b:
		s.abConn = [2]transport.ConnectionID{aConnection, bConnection}
	case aNode == &s.b && bNode == &s.c:
		s.bcConn = [2]transport.ConnectionID{aConnection, bConnection}
	}
	return aConnection, bConnection
}

func waitForNeighborGone(t *testing.T, engine *Engine, id identity.NodeID) {
	t.Helper()
	if engine == nil {
		return
	}
	waitFor(t, func() bool {
		for _, neighbor := range engine.Neighbors() {
			if neighbor.NodeID == id {
				return false
			}
		}
		return true
	})
}

// disconnectAB разрывает сохранённую пару A↔B и ждёт удаления соседей.
func (s *transitStand) disconnectAB() {
	s.disconnectPair(s.aLink, s.bLink, s.abConn[0], s.abConn[1])
	waitForNeighborGone(s.t, s.a.engine, s.b.profile.ID)
	waitForNeighborGone(s.t, s.b.engine, s.a.profile.ID)
	s.abConn = [2]transport.ConnectionID{}
}

// disconnectBC разрывает сохранённую пару B↔C и ждёт удаления соседей.
func (s *transitStand) disconnectBC() {
	s.disconnectPair(s.bLink, s.cLink, s.bcConn[0], s.bcConn[1])
	waitForNeighborGone(s.t, s.b.engine, s.c.profile.ID)
	waitForNeighborGone(s.t, s.c.engine, s.b.profile.ID)
	s.bcConn = [2]transport.ConnectionID{}
}

// disconnectPair рвёт пару по обеим сторонам; разрыв для остановленного
// транспорта невозможен и пропускается.
func (s *transitStand) disconnectPair(
	aLink, bLink *recordingTransport, aConnection, bConnection transport.ConnectionID,
) {
	for _, pair := range []struct {
		link *recordingTransport
		id   transport.ConnectionID
	}{{aLink, aConnection}, {bLink, bConnection}} {
		_ = pair.link.emit(s.ctx, transport.Event{
			Type: transport.Disconnected, Connection: pair.id,
		})
	}
}

func waitForNeighbor(t *testing.T, engine *Engine, id identity.NodeID) {
	t.Helper()
	if engine == nil {
		t.Fatal("waitForNeighbor: движок не запущен")
	}
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		for _, neighbor := range engine.Neighbors() {
			if neighbor.NodeID == id {
				return
			}
		}
		time.Sleep(time.Millisecond)
	}
	t.Fatalf("сосед %s не идентифицирован, LastError: %v", id, engine.LastError())
}

func (s *transitStand) startA(hopLimit uint32) {
	aRoutes := map[identity.NodeID]Route{
		s.c.profile.ID: {NextHop: s.b.profile.ID, HopLimit: hopLimit},
	}
	engine, err := NewWithRoutes(s.a.db, s.a.db, s.aLink, aRoutes)
	if err != nil {
		s.t.Fatal(err)
	}
	s.t.Cleanup(func() { _ = engine.Stop() })
	s.a.engine = engine
	if err := engine.Start(s.ctx); err != nil {
		s.t.Fatal(err)
	}
}

func (s *transitStand) startB(queueLimit int, hopLimit uint32) {
	s.startBWithRoutes(map[identity.NodeID]Route{
		s.a.profile.ID: {NextHop: s.a.profile.ID, HopLimit: hopLimit},
		s.c.profile.ID: {NextHop: s.c.profile.ID, HopLimit: hopLimit},
	}, queueLimit)
}

// startBWithRoutes запускает B с явной таблицей маршрутов: вариант без
// маршрута к A моделирует отсутствие обратного пути для ACK.
func (s *transitStand) startBWithRoutes(
	routes map[identity.NodeID]Route, queueLimit int,
) {
	s.b.newQueue(s.t, s.clock, queueLimit)
	engine, err := NewWithTransitQueue(s.b.db, s.b.db, s.bLink, routes, s.b.queue)
	if err != nil {
		s.t.Fatal(err)
	}
	s.t.Cleanup(func() { _ = engine.Stop() })
	s.b.engine = engine
	if err := engine.Start(s.ctx); err != nil {
		s.t.Fatal(err)
	}
}

func (s *transitStand) stopB() {
	if err := s.b.engine.Stop(); err != nil {
		s.t.Fatalf("stop B: %v", err)
	}
	s.b.closeDB()
}

func (s *transitStand) startC() {
	cRoutes := map[identity.NodeID]Route{
		s.a.profile.ID: {NextHop: s.b.profile.ID, HopLimit: 2},
	}
	engine, err := NewWithRoutes(s.c.db, s.c.db, s.cLink, cRoutes)
	if err != nil {
		s.t.Fatal(err)
	}
	s.t.Cleanup(func() { _ = engine.Stop() })
	s.c.engine = engine
	if err := engine.Start(s.ctx); err != nil {
		s.t.Fatal(err)
	}
}

// storeOutgoingA сохраняет исходящее сообщение A для C.
func (s *transitStand) storeOutgoingA(text string) repository.ChatMessage {
	messageID, err := repository.NewChatMessageID()
	if err != nil {
		s.t.Fatal(err)
	}
	now := repository.NowUnixMS()
	stored, err := s.a.db.StoreOutgoingChat(s.ctx, repository.ChatMessage{
		OriginID: s.a.profile.ID, DestinationID: s.c.profile.ID, MessageID: messageID,
		Text: text, CreatedAtUnixMS: now, StoredAtUnixMS: now,
		LastAttemptAtUnixMS: now, Direction: repository.ChatOutgoing,
		Status: repository.ChatStatusPending,
	})
	if err != nil {
		s.t.Fatal(err)
	}
	return stored
}

func (s *transitStand) sendFromA(message repository.ChatMessage) {
	if err := s.a.engine.SendChat(s.ctx, message); err != nil {
		s.t.Fatalf("SendChat: %v", err)
	}
}

func (s *transitStand) queuedForC() []repository.ForwardingEntry {
	entries, err := s.b.queue.ReadyForForwarding(s.ctx, s.c.profile.ID, 0, 100)
	if err != nil {
		s.t.Fatalf("выборка очереди B: %v", err)
	}
	return entries
}

func (s *transitStand) cHistoryCount(messageID protocol.MessageID) int {
	page, _, err := s.c.db.PageChatMessages(s.ctx, s.a.profile.ID, 0, 50)
	if err != nil {
		s.t.Fatalf("история C: %v", err)
	}
	count := 0
	for _, row := range page {
		if protocol.MessageID(row.MessageID) == messageID {
			count++
		}
	}
	return count
}

func (s *transitStand) aDelivered(message repository.ChatMessage) bool {
	row, err := s.a.db.OutgoingChat(s.c.profile.ID, message.MessageID)
	if err != nil {
		return false
	}
	return row.Status == repository.ChatStatusDelivered
}

func (s *transitStand) assertADelivered(message repository.ChatMessage, delivered bool) {
	row, err := s.a.db.OutgoingChat(s.c.profile.ID, message.MessageID)
	if err != nil {
		s.t.Fatalf("исходящее A: %v", err)
	}
	if got := row.Status == repository.ChatStatusDelivered; got != delivered {
		s.t.Fatalf("доставка A: %v, ожидалось %v (статус %s)",
			got, delivered, row.Status)
	}
}

func (s *transitStand) assertBHistoryEmpty() {
	for _, peer := range []identity.NodeID{s.a.profile.ID, s.c.profile.ID} {
		page, _, err := s.b.db.PageChatMessages(s.ctx, peer, 0, 50)
		if err != nil || len(page) != 0 {
			s.t.Fatalf("транзитный узел записал историю для %s: %+v %v", peer, page, err)
		}
	}
}

func (s *transitStand) bSentDataToC(messageID protocol.MessageID) int {
	count := 0
	for _, packet := range s.bLink.dataPackets(s.t) {
		if packet.Data != nil && packet.Data.MessageID == messageID {
			count++
		}
	}
	return count
}

// Полный сценарий этапа: C недоступен, B сохраняет DATA, перезапускается на
// той же базе, после HELLO C выгружает очередь, ACK возвращается к A.
func TestTransitStandDeliversAfterRestart(t *testing.T) {
	s := newTransitStand(t)
	s.startA(2)
	s.startB(8, 8)
	s.connectPairSync(&s.a, &s.b, "a-b")

	// C недоступен: сообщение сохраняется в очереди B с бюджетом,
	// уменьшенным один раз; история B пуста, A ещё не доставлено.
	message := s.storeOutgoingA("привет через Б после перезапуска")
	s.sendFromA(message)
	var entry repository.ForwardingEntry
	waitFor(t, func() bool {
		page := s.queuedForC()
		if len(page) != 1 {
			return false
		}
		entry = page[0]
		return true
	})
	if entry.Meta.HopLimit != 1 {
		t.Fatalf("сохранённый бюджет %d, ожидался 1", entry.Meta.HopLimit)
	}
	if entry.Meta.PrevNode != s.a.profile.ID {
		t.Fatalf("предыдущий узел %s, ожидался A", entry.Meta.PrevNode)
	}
	if entry.Meta.PacketID == (protocol.PacketID{}) {
		t.Fatal("PacketID не сохранён")
	}
	if entry.ExpiresAtUnixMS != s.clock.Now().Add(10*time.Minute).UnixMilli() {
		t.Fatalf("срок хранения %d не соответствует постановке", entry.ExpiresAtUnixMS)
	}
	s.assertBHistoryEmpty()
	s.assertADelivered(message, false)
	savedExpires, savedSeq := entry.ExpiresAtUnixMS, entry.Seq

	// Перезапуск B: остановка, закрытие базы, повторное открытие того же
	// пути и новый Engine с увеличенным настроенным бюджетом маршрута.
	s.stopB()
	s.disconnectAB()
	s.b.openDB(t)
	s.startB(8, 16)
	s.connectPairSync(&s.a, &s.b, "a-b")
	waitFor(t, func() bool {
		page := s.queuedForC()
		return len(page) == 1 && page[0].Seq == savedSeq
	})
	if page := s.queuedForC(); page[0].Meta.HopLimit != 1 ||
		page[0].ExpiresAtUnixMS != savedExpires {
		t.Fatalf("перезапуск изменил запись: бюджет %d, срок %d",
			page[0].Meta.HopLimit, page[0].ExpiresAtUnixMS)
	}

	// Обратный путь восстановлен раньше подключения C: очередь не
	// выгружается адресату, которого нет среди соседей.
	s.startC()
	s.connectPairSync(&s.b, &s.c, "b-c")
	waitFor(t, func() bool { return s.cHistoryCount(message.MessageID) == 1 })
	waitFor(t, func() bool { return s.aDelivered(message) })
	s.assertADelivered(message, true)

	// Запись остаётся в очереди до истечения срока: очистки после ACK в
	// этом этапе нет, срок и бюджет не изменились.
	page := s.queuedForC()
	if len(page) != 1 || page[0].Seq != savedSeq ||
		page[0].ExpiresAtUnixMS != savedExpires || page[0].Meta.HopLimit != 1 {
		t.Fatalf("очередь после доставки: %+v", page)
	}
	s.assertBHistoryEmpty()

	// Повторный контакт: соединение рвётся по-настоящему, затем
	// восстанавливается; DATA повторяется с прежним PacketID и бюджетом,
	// C дедуплицирует и снова отвечает ACK, дубликата у C нет.
	s.disconnectBC()
	s.connectPairSync(&s.b, &s.c, "b-c")
	waitFor(t, func() bool { return s.bSentDataToC(message.MessageID) >= 2 })
	if count := s.cHistoryCount(message.MessageID); count != 1 {
		t.Fatalf("дубликат у C: %d записи", count)
	}
	s.assertADelivered(message, true)
	for _, packet := range s.bLink.dataPackets(s.t) {
		if packet.Data != nil && packet.Data.MessageID == message.MessageID {
			if packet.HopLimit != 1 {
				t.Fatalf("повторный DATA с бюджетом %d, ожидался 1", packet.HopLimit)
			}
			if page[0].Meta.PacketID != packet.ID {
				t.Fatalf("повторный DATA с новым PacketID: %x", packet.ID)
			}
		}
	}

	// Ещё один перезапуск с иным настроенным бюджетом маршрута: бюджет
	// записи прежний.
	s.stopB()
	s.b.openDB(t)
	s.startB(8, 4)
	if page := s.queuedForC(); len(page) != 1 || page[0].Meta.HopLimit != 1 {
		t.Fatalf("второй перезапуск изменил бюджет: %+v", page)
	}
	s.connectPairSync(&s.a, &s.b, "a-b")
	if s.a.engine.LastError() != nil || s.c.engine.LastError() != nil {
		t.Fatalf("ошибки штатного пути: A %v, C %v",
			s.a.engine.LastError(), s.c.engine.LastError())
	}
}

// Повторный контакт и выгрузка не меняют срок записи: reconnect после
// доставки не продлевает expires_at даже при повторном DATA.
func TestTransitStandReplayKeepsExpiry(t *testing.T) {
	s := newTransitStand(t)
	s.startA(2)
	s.startB(8, 8)
	s.startC()
	s.connectPairSync(&s.a, &s.b, "a-b")
	s.connectPairSync(&s.b, &s.c, "b-c")

	message := s.storeOutgoingA("проверка срока при повторе")
	s.sendFromA(message)
	var expires int64
	waitFor(t, func() bool {
		page := s.queuedForC()
		if len(page) != 1 {
			return false
		}
		expires = page[0].ExpiresAtUnixMS
		return true
	})
	waitFor(t, func() bool { return s.cHistoryCount(message.MessageID) == 1 })
	waitFor(t, func() bool { return s.aDelivered(message) })

	// Проходит время, контакт рвётся и восстанавливается: повторный DATA
	// не продлевает срок записи.
	s.clock.advance(5 * time.Minute)
	s.disconnectBC()
	s.connectPairSync(&s.b, &s.c, "b-c")
	waitFor(t, func() bool { return s.bSentDataToC(message.MessageID) >= 2 })
	page := s.queuedForC()
	if len(page) != 1 || page[0].ExpiresAtUnixMS != expires {
		t.Fatalf("срок записи изменился после повтора: %+v", page)
	}
	if s.cHistoryCount(message.MessageID) != 1 {
		t.Fatal("повтор создал дубликат у C")
	}
}

// На границе срока запись не отправляется: готовность проверяет Repository
// своими часами очереди.
func TestTransitStandExpiredRecordNotDelivered(t *testing.T) {
	s := newTransitStand(t)
	s.startA(2)
	s.startB(8, 8)
	s.connectPairSync(&s.a, &s.b, "a-b")
	message := s.storeOutgoingA("не доживёт до C")
	s.sendFromA(message)
	waitFor(t, func() bool { return len(s.queuedForC()) == 1 })

	s.clock.advance(10*time.Minute + time.Millisecond)
	s.startC()
	s.connectPairSync(&s.b, &s.c, "b-c")
	waitForNeighbor(t, s.b.engine, s.c.profile.ID)
	waitFor(t, func() bool { return len(s.bEngineNeighbors()) == 2 })
	if count := s.cHistoryCount(message.MessageID); count != 0 {
		t.Fatalf("просроченная запись доставлена: %d", count)
	}
	if page := s.queuedForC(); len(page) != 0 {
		t.Fatalf("просроченная запись вернулась выборкой: %+v", page)
	}
	if s.b.engine.LastError() != nil {
		t.Fatalf("граница срока не должна давать ошибку: %v", s.b.engine.LastError())
	}
}

// Исчерпанный бюджет: входящий HopLimit 1 прекращает пересылку, запись не
// создаётся, результат наблюдаем через LastError.
func TestTransitStandExhaustedBudgetDropsRecord(t *testing.T) {
	s := newTransitStand(t)
	s.startA(1)
	s.startB(8, 8)
	s.startC()
	s.connectPairSync(&s.a, &s.b, "a-b")
	s.connectPairSync(&s.b, &s.c, "b-c")
	message := s.storeOutgoingA("бюджет исчерпан")
	s.sendFromA(message)
	waitFor(t, func() bool {
		return errors.Is(s.b.engine.LastError(), ErrHopLimitExhausted)
	})
	if len(s.queuedForC()) != 0 {
		t.Fatal("запись с исчерпанным бюджетом сохранена")
	}
	if s.cHistoryCount(message.MessageID) != 0 {
		t.Fatal("пакет с бюджетом 1 доставлен")
	}
}

// Заполненная квота наблюдаема: первое сообщение сохранено, второе
// отклонено с ошибкой квоты.
func TestTransitStandQuotaErrorIsObservable(t *testing.T) {
	s := newTransitStand(t)
	s.startA(2)
	s.startB(1, 8)
	s.connectPairSync(&s.a, &s.b, "a-b")
	first := s.storeOutgoingA("первое в очереди")
	s.sendFromA(first)
	waitFor(t, func() bool { return len(s.queuedForC()) == 1 })
	second := s.storeOutgoingA("второе в переполненную очередь")
	s.sendFromA(second)
	waitFor(t, func() bool {
		return errors.Is(s.b.engine.LastError(), repository.ErrTransitQuotaExceeded)
	})
	page := s.queuedForC()
	if len(page) != 1 || page[0].MessageID != first.MessageID {
		t.Fatalf("очередь после отказа квоты: %+v", page)
	}
	s.assertADelivered(second, false)
}

// Отказ транспорта оставляет запись сохранённой; после восстановления связи
// очередь доставляет сообщение.
func TestTransitStandTransportErrorKeepsRecord(t *testing.T) {
	s := newTransitStand(t)
	s.startA(2)
	s.startB(8, 8)
	s.startC()
	s.connectPairSync(&s.a, &s.b, "a-b")
	s.connectPairSync(&s.b, &s.c, "b-c")
	message := s.storeOutgoingA("через отказавшее радио")
	s.bLink.sendErr = errors.New("радио выключено")
	s.sendFromA(message)
	waitFor(t, func() bool { return s.b.engine.LastError() != nil })
	page := s.queuedForC()
	if len(page) != 1 || page[0].MessageID != message.MessageID {
		t.Fatalf("очередь после отказа транспорта: %+v", page)
	}
	s.assertADelivered(message, false)

	// Радио восстановлено, контакт рвётся по-настоящему и восстанавливается:
	// очередь доставляет сохранённое сообщение.
	s.bLink.sendErr = nil
	s.disconnectBC()
	s.connectPairSync(&s.b, &s.c, "b-c")
	waitFor(t, func() bool { return s.cHistoryCount(message.MessageID) == 1 })
	waitFor(t, func() bool { return s.aDelivered(message) })
	s.assertADelivered(message, true)
}

// Если обратного пути нет, ACK не сохраняется: C хранит сообщение, A
// остаётся неподтверждённым — граница этапа, явно проверенная.
func TestTransitStandNoReversePathLeavesAUnconfirmed(t *testing.T) {
	s := newTransitStand(t)
	s.startA(2)
	// У B нет маршрута к A: ACK в сторону A отклоняется с ErrNoRoute.
	s.startBWithRoutes(map[identity.NodeID]Route{
		s.c.profile.ID: {NextHop: s.c.profile.ID, HopLimit: 8},
	}, 8)
	s.startC()
	s.connectPairSync(&s.a, &s.b, "a-b")
	s.connectPairSync(&s.b, &s.c, "b-c")
	message := s.storeOutgoingA("доставлено без подтверждения")
	s.sendFromA(message)
	waitFor(t, func() bool { return s.cHistoryCount(message.MessageID) == 1 })
	waitFor(t, func() bool {
		return errors.Is(s.b.engine.LastError(), ErrNoRoute)
	})
	s.assertADelivered(message, false)
	if count := s.cHistoryCount(message.MessageID); count != 1 {
		t.Fatalf("сообщение C: %d записи", count)
	}
}

// Строки версии 3 без метаданных не отправляются автоматически.
func TestTransitStandLegacyRowNotAutoSent(t *testing.T) {
	s := newTransitStand(t)
	s.startA(2)
	s.startB(8, 8)
	// Строка без метаданных попадает в очередь напрямую, как из схемы 3.
	if _, _, err := s.b.queue.Enqueue(s.ctx, repository.TransitMessage{
		OriginID: s.a.profile.ID, DestinationID: s.c.profile.ID,
		MessageID: protocol.MessageID{0x71}, Text: "из версии 3",
		CreatedAtUnixMS: repository.NowUnixMS(),
	}); err != nil {
		t.Fatal(err)
	}
	s.startC()
	s.connectPairSync(&s.a, &s.b, "a-b")
	s.connectPairSync(&s.b, &s.c, "b-c")
	waitForNeighbor(t, s.b.engine, s.c.profile.ID)
	if count := s.cHistoryCount(protocol.MessageID{0x71}); count != 0 {
		t.Fatalf("строка без метаданных отправлена: %d", count)
	}
	// Живой повтор того же сообщения приносит настоящий бюджет пакета.
	message := s.storeOutgoingA("повтор живого сообщения")
	s.sendFromA(message)
	waitFor(t, func() bool { return s.cHistoryCount(message.MessageID) == 1 })
	page := s.queuedForC()
	if len(page) != 1 || page[0].MessageID != message.MessageID {
		t.Fatalf("готовые к отправке: %+v", page)
	}
}

// Вспомогательно: соседи B для ожиданий по числу идентифицированных линков.
func (s *transitStand) bEngineNeighbors() []Neighbor {
	return s.b.engine.Neighbors()
}

// transitProbeTransport — транспорт для проверок выгрузки: записывает
// отправленные пакеты и может сдвигать часы очереди после первой отправки.
type transitProbeTransport struct {
	transport.Transport
	clock             *transitClock
	advanceAfterFirst bool
	packets           []protocol.Packet
}

func (r *transitProbeTransport) Send(
	ctx context.Context, connection transport.ConnectionID, frame []byte,
) error {
	packet, err := protocol.Decode(frame)
	if err != nil {
		return err
	}
	r.packets = append(r.packets, packet)
	if r.advanceAfterFirst && len(r.packets) == 1 {
		r.clock.advance(time.Minute)
	}
	return nil
}

// Истечение срока между отправками порции: после первой отправки наступает
// граница срока второй записи — она не отправляется. Готовность перед
// каждой отправкой повторно проверяет Repository своими часами.
func TestTransitUnloadSkipsExpiredBetweenSends(t *testing.T) {
	clock := newTransitClock()
	db, err := repository.Open(filepath.Join(t.TempDir(), "probe.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	queue, err := repository.NewTransitQueue(db, repository.TransitQueueOptions{
		TTL: time.Minute, MaxMessages: 100, Now: clock.Now,
	})
	if err != nil {
		t.Fatal(err)
	}
	sender, recipient := identity.NodeID{0xA1}, identity.NodeID{0xC1}
	ctx := context.Background()
	for i := 1; i <= 2; i++ {
		if _, _, err := queue.EnqueueForForwarding(ctx, repository.TransitMessage{
			OriginID: sender, DestinationID: recipient,
			MessageID: protocol.MessageID{byte(i)}, Text: fmt.Sprintf("сообщение %d", i),
			CreatedAtUnixMS: clock.Now().UnixMilli(),
		}, repository.TransitMeta{
			PacketID: protocol.PacketID{byte(i)}, HopLimit: 1, PrevNode: sender,
		}); err != nil {
			t.Fatal(err)
		}
	}
	link := &transitProbeTransport{clock: clock, advanceAfterFirst: true}
	engine := &Engine{
		transit: queue, transport: link,
		routes: map[identity.NodeID]Route{
			recipient: {NextHop: recipient, HopLimit: 2},
		},
		links: map[transport.ConnectionID]linkState{
			"b-c": {id: recipient},
		},
	}
	engine.unloadTo(ctx, recipient)

	if ready, err := queue.ReadyForForwarding(ctx, recipient, 0, 10); err != nil || len(ready) != 0 {
		t.Fatalf("выборка на границе срока: %+v err %v", ready, err)
	}
	if len(link.packets) != 1 {
		t.Fatalf("после первой отправки срок истёк, но отправлено %d DATA", len(link.packets))
	}
	if link.packets[0].Data.MessageID != (protocol.MessageID{1}) {
		t.Fatalf("отправлено не первое сообщение: %+v", link.packets[0])
	}
}

// Курсор выгрузки: все записи уходят по страницам без повторов и пропусков.
func TestTransitUnloadCursorAcrossPages(t *testing.T) {
	clock := newTransitClock()
	db, err := repository.Open(filepath.Join(t.TempDir(), "probe-pages.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	queue, err := repository.NewTransitQueue(db, repository.TransitQueueOptions{
		TTL: time.Minute, MaxMessages: 100, Now: clock.Now,
	})
	if err != nil {
		t.Fatal(err)
	}
	sender, recipient := identity.NodeID{0xA1}, identity.NodeID{0xC1}
	ctx := context.Background()
	const total = 35
	for i := 1; i <= total; i++ {
		if _, _, err := queue.EnqueueForForwarding(ctx, repository.TransitMessage{
			OriginID: sender, DestinationID: recipient,
			MessageID: protocol.MessageID{byte(i)}, Text: fmt.Sprintf("сообщение %d", i),
			CreatedAtUnixMS: clock.Now().UnixMilli(),
		}, repository.TransitMeta{
			PacketID: protocol.PacketID{byte(i)}, HopLimit: 1, PrevNode: sender,
		}); err != nil {
			t.Fatal(err)
		}
	}
	link := &transitProbeTransport{clock: clock}
	engine := &Engine{
		transit: queue, transport: link,
		routes: map[identity.NodeID]Route{
			recipient: {NextHop: recipient, HopLimit: 2},
		},
		links: map[transport.ConnectionID]linkState{
			"b-c": {id: recipient},
		},
	}
	engine.unloadTo(ctx, recipient)
	if len(link.packets) != total {
		t.Fatalf("отправлено %d из %d", len(link.packets), total)
	}
	for i, packet := range link.packets {
		if packet.Data.MessageID != (protocol.MessageID{byte(i + 1)}) {
			t.Fatalf("нарушен порядок или повтор на позиции %d: %x", i, packet.Data.MessageID)
		}
	}
}
