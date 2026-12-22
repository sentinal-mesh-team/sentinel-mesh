package repository

import (
	"context"
	"errors"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
)

// transitClock — управляемые часы: сроки и границы проверяются без Sleep.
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

func openTransitDB(t *testing.T) (*Database, *TransitQueue, *transitClock) {
	t.Helper()
	db, err := Open(filepath.Join(t.TempDir(), "transit.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	clock := newTransitClock()
	queue, err := NewTransitQueue(db, TransitQueueOptions{
		TTL: 10 * time.Minute, MaxMessages: 8, Now: clock.Now,
	})
	if err != nil {
		t.Fatal(err)
	}
	return db, queue, clock
}

func transitMessage(origin, destination identity.NodeID, id byte, text string) TransitMessage {
	return TransitMessage{
		OriginID: origin, DestinationID: destination,
		MessageID: protocol.MessageID{id}, Text: text,
		CreatedAtUnixMS: NowUnixMS(),
	}
}

func TestTransitQueueRejectsInvalidSetupAndInput(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "setup.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	if _, err := NewTransitQueue(nil, TransitQueueOptions{TTL: time.Second, MaxMessages: 1}); !errors.Is(err, ErrTransitInvalid) {
		t.Fatalf("нулевая база принята: %v", err)
	}
	for _, options := range []TransitQueueOptions{
		{MaxMessages: 1},
		{TTL: time.Millisecond - 1, MaxMessages: 1},
		{TTL: -time.Second, MaxMessages: 1},
		{TTL: time.Second},
		{TTL: time.Second, MaxMessages: -1},
	} {
		if _, err := NewTransitQueue(db, options); !errors.Is(err, ErrTransitInvalid) {
			t.Fatalf("настройки %+v приняты: %v", options, err)
		}
	}
	_, queue, _ := openTransitDB(t)
	relay, sender := identity.NodeID{0xC1}, identity.NodeID{0xA1}
	invalid := []TransitMessage{
		transitMessage(identity.NodeID{}, relay, 1, "текст"),
		transitMessage(sender, identity.NodeID{}, 1, "текст"),
		transitMessage(sender, relay, 0, "текст"),
		transitMessage(sender, relay, 1, "   "),
		transitMessage(sender, relay, 1, "текст\x00"),
		transitMessage(sender, relay, 1, strings.Repeat("ж", MaxChatTextBytes+1)),
	}
	withoutTime := transitMessage(sender, relay, 2, "текст")
	withoutTime.CreatedAtUnixMS = 0
	invalid = append(invalid, withoutTime)
	for _, message := range invalid {
		if _, _, err := queue.Enqueue(context.Background(), message); !errors.Is(err, ErrTransitInvalid) {
			t.Fatalf("сообщение %+v принято: %v", message, err)
		}
	}
	if _, err := queue.ListForDestination(context.Background(), identity.NodeID{}, 5); !errors.Is(err, ErrTransitInvalid) {
		t.Fatalf("нулевой адресат принят: %v", err)
	}
	for _, limit := range []int{0, -1} {
		if _, err := queue.ListForDestination(context.Background(), relay, limit); !errors.Is(err, ErrTransitInvalid) {
			t.Fatalf("выборка с лимитом %d принята: %v", limit, err)
		}
	}
}

// Тест проверяет защиту от переполнения при вычислении срока: часы стоят на
// значении, где enqueued + TTL уже не помещается в int64.
func TestTransitQueueRejectsExpiryOverflow(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "overflow.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	queue, err := NewTransitQueue(db, TransitQueueOptions{
		TTL: 2000 * time.Second, MaxMessages: 4,
		Now: func() time.Time { return time.Unix(9223372036854770, 0) },
	})
	if err != nil {
		t.Fatal(err)
	}
	relay, sender := identity.NodeID{0xC1}, identity.NodeID{0xA1}
	if _, _, err := queue.Enqueue(context.Background(),
		transitMessage(sender, relay, 1, "переполнение")); !errors.Is(err, ErrTransitInvalid) {
		t.Fatalf("переполнение срока не обнаружено: %v", err)
	}
}

func TestTransitQueuePersistsAcrossReopenAndFiltersDestination(t *testing.T) {
	path := filepath.Join(t.TempDir(), "persist.db")
	clock := newTransitClock()
	build := func() (*Database, *TransitQueue) {
		db, err := Open(path)
		if err != nil {
			t.Fatal(err)
		}
		queue, err := NewTransitQueue(db, TransitQueueOptions{
			TTL: 10 * time.Minute, MaxMessages: 8, Now: clock.Now,
		})
		if err != nil {
			t.Fatal(err)
		}
		return db, queue
	}
	first, queue := build()
	relay, sender, other := identity.NodeID{0xC1}, identity.NodeID{0xA1}, identity.NodeID{0xD1}
	message := transitMessage(sender, relay, 1, "для В")
	entry, duplicate, err := queue.Enqueue(context.Background(), message)
	if err != nil || duplicate {
		t.Fatalf("постановка: duplicate %v err %v", duplicate, err)
	}
	if entry.EnqueuedAtUnixMS != clock.Now().UnixMilli() ||
		entry.ExpiresAtUnixMS != entry.EnqueuedAtUnixMS+600_000 {
		t.Fatalf("времена записи: %+v", entry)
	}
	if _, _, err := queue.Enqueue(context.Background(),
		transitMessage(sender, other, 2, "для другого")); err != nil {
		t.Fatal(err)
	}
	if err := first.Close(); err != nil {
		t.Fatal(err)
	}

	// Повторное открытие базы: очередь снова работает, запись сохранилась.
	second, queue := build()
	t.Cleanup(func() { _ = second.Close() })
	repeat, duplicate, err := queue.Enqueue(context.Background(), message)
	if err != nil || !duplicate {
		t.Fatalf("повтор после переоткрытия: duplicate %v err %v", duplicate, err)
	}
	if repeat.Seq != entry.Seq || repeat.EnqueuedAtUnixMS != entry.EnqueuedAtUnixMS ||
		repeat.ExpiresAtUnixMS != entry.ExpiresAtUnixMS {
		t.Fatalf("повтор продлил срок: %+v vs %+v", repeat, entry)
	}
	list, err := queue.ListForDestination(context.Background(), relay, 10)
	if err != nil || len(list) != 1 || list[0] != entry {
		t.Fatalf("выборка для В: %+v err %v", list, err)
	}
	if list, err = queue.ListForDestination(context.Background(), other, 10); err != nil || len(list) != 1 {
		t.Fatalf("выборка для другого адресата: %+v err %v", list, err)
	}
	if list[0].DestinationID != other {
		t.Fatalf("чужой адресат в записи: %+v", list[0])
	}
	if list, err = queue.ListForDestination(context.Background(), sender, 10); err != nil || len(list) != 0 {
		t.Fatalf("адресат-отправитель получил записи: %+v err %v", list, err)
	}
}

func TestTransitQueueDuplicateKeepsOriginalTimes(t *testing.T) {
	_, queue, clock := openTransitDB(t)
	relay, sender := identity.NodeID{0xC1}, identity.NodeID{0xA1}
	ctx := context.Background()
	message := transitMessage(sender, relay, 5, "повтор")
	first, duplicate, err := queue.Enqueue(ctx, message)
	if err != nil || duplicate {
		t.Fatalf("первая постановка: duplicate %v err %v", duplicate, err)
	}
	clock.advance(5 * time.Minute)
	repeat, duplicate, err := queue.Enqueue(ctx, message)
	if err != nil || !duplicate {
		t.Fatalf("повтор: duplicate %v err %v", duplicate, err)
	}
	if repeat.Seq != first.Seq || repeat.EnqueuedAtUnixMS != first.EnqueuedAtUnixMS ||
		repeat.ExpiresAtUnixMS != first.ExpiresAtUnixMS {
		t.Fatalf("повтор продлил срок хранения: %+v vs %+v", repeat, first)
	}
	// Повтор после истечения срока: прежние времена сохраняются, просроченная
	// строка в выборку не попадает и не оживает.
	clock.advance(6 * time.Minute)
	expired, duplicate, err := queue.Enqueue(ctx, message)
	if err != nil || !duplicate {
		t.Fatalf("повтор после истечения: duplicate %v err %v", duplicate, err)
	}
	if expired.ExpiresAtUnixMS != first.ExpiresAtUnixMS {
		t.Fatalf("истечение пересчитано: %+v vs %+v", expired, first)
	}
	if list, err := queue.ListForDestination(ctx, relay, 10); err != nil || len(list) != 0 {
		t.Fatalf("просроченная запись вернулась: %+v err %v", list, err)
	}
}

func TestTransitQueueConflictAndForeignMessageID(t *testing.T) {
	_, queue, _ := openTransitDB(t)
	alice, bob, relay := identity.NodeID{0xA1}, identity.NodeID{0xB2}, identity.NodeID{0xC1}
	ctx := context.Background()
	entry, _, err := queue.Enqueue(ctx, transitMessage(alice, relay, 7, "оригинал"))
	if err != nil {
		t.Fatal(err)
	}
	conflicts := []TransitMessage{
		transitMessage(alice, relay, 7, "другой текст"),
		transitMessage(alice, identity.NodeID{0xD1}, 7, "оригинал"),
	}
	changedTime := transitMessage(alice, relay, 7, "оригинал")
	changedTime.CreatedAtUnixMS += 1
	conflicts = append(conflicts, changedTime)
	for _, conflict := range conflicts {
		if _, _, err := queue.Enqueue(ctx, conflict); !errors.Is(err, ErrTransitConflict) {
			t.Fatalf("конфликт %+v не обнаружен: %v", conflict, err)
		}
	}
	list, err := queue.ListForDestination(ctx, relay, 10)
	if err != nil || len(list) != 1 || list[0] != entry {
		t.Fatalf("конфликт изменил запись: %+v err %v", list, err)
	}
	// Одинаковый MessageID разных авторов обозначает разные сообщения.
	foreign, duplicate, err := queue.Enqueue(ctx, transitMessage(bob, relay, 7, "оригинал"))
	if err != nil || duplicate {
		t.Fatalf("чужой ключ: duplicate %v err %v", duplicate, err)
	}
	if foreign.Seq == entry.Seq {
		t.Fatal("одинаковый MessageID разных авторов совпал")
	}
	if list, err = queue.ListForDestination(ctx, relay, 10); err != nil || len(list) != 2 {
		t.Fatalf("обе записи должны храниться: %+v err %v", list, err)
	}
}

func TestTransitQueueExpiryBoundary(t *testing.T) {
	_, queue, clock := openTransitDB(t)
	relay, sender := identity.NodeID{0xC1}, identity.NodeID{0xA1}
	ctx := context.Background()
	entry, _, err := queue.Enqueue(ctx, transitMessage(sender, relay, 3, "граница"))
	if err != nil {
		t.Fatal(err)
	}
	// Непосредственно до срока запись ещё возвращается.
	clock.advance(599_999 * time.Millisecond)
	if list, err := queue.ListForDestination(ctx, relay, 10); err != nil || len(list) != 1 {
		t.Fatalf("выборка до срока: %+v err %v", list, err)
	}
	// На границе now == expires_at запись уже просрочена; после — тем более.
	clock.advance(1 * time.Millisecond)
	if entry.ExpiresAtUnixMS != clock.Now().UnixMilli() {
		t.Fatalf("граница срока: %d против %d", entry.ExpiresAtUnixMS, clock.Now().UnixMilli())
	}
	if list, err := queue.ListForDestination(ctx, relay, 10); err != nil || len(list) != 0 {
		t.Fatalf("запись на границе срока вернулась: %+v err %v", list, err)
	}
	clock.advance(time.Minute)
	if list, err := queue.ListForDestination(ctx, relay, 10); err != nil || len(list) != 0 {
		t.Fatalf("просроченная запись вернулась: %+v err %v", list, err)
	}
}

// Квота считается по всем строкам таблицы, включая просроченные: это
// ограничение этапа, предотвращающее оживление сообщений. Дубликаты
// принимаются и при заполненной очереди, вытеснения нет.
func TestTransitQueueQuotaIncludesExpiredRows(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "quota.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	clock := newTransitClock()
	queue, err := NewTransitQueue(db, TransitQueueOptions{
		TTL: 10 * time.Minute, MaxMessages: 2, Now: clock.Now,
	})
	if err != nil {
		t.Fatal(err)
	}
	relay, sender := identity.NodeID{0xC1}, identity.NodeID{0xA1}
	ctx := context.Background()
	quotaMessage := transitMessage(sender, relay, 1, "первое")
	first, _, err := queue.Enqueue(ctx, quotaMessage)
	if err != nil {
		t.Fatal(err)
	}
	second, _, err := queue.Enqueue(ctx, transitMessage(sender, relay, 2, "второе"))
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err := queue.Enqueue(ctx, transitMessage(sender, relay, 3, "третье")); !errors.Is(err, ErrTransitQuotaExceeded) {
		t.Fatalf("квота не сработала: %v", err)
	}
	if list, err := queue.ListForDestination(ctx, relay, 10); err != nil || len(list) != 2 {
		t.Fatalf("прежние записи недоступны: %+v err %v", list, err)
	}
	if _, duplicate, err := queue.Enqueue(ctx, quotaMessage); err != nil || !duplicate {
		t.Fatalf("дубликат при заполненной очереди: duplicate %v err %v", duplicate, err)
	}
	// Просроченные строки сохраняются и продолжают занимать квоту.
	clock.advance(11 * time.Minute)
	if list, err := queue.ListForDestination(ctx, relay, 10); err != nil || len(list) != 0 {
		t.Fatalf("просроченные записи вернулись: %+v err %v", list, err)
	}
	if _, _, err := queue.Enqueue(ctx, transitMessage(sender, relay, 4, "четвёртое")); !errors.Is(err, ErrTransitQuotaExceeded) {
		t.Fatalf("просроченные строки должны занимать квоту: %v", err)
	}
	var stored int
	if err := db.db.QueryRow("SELECT COUNT(*) FROM transit_messages").Scan(&stored); err != nil {
		t.Fatal(err)
	}
	if stored != 2 {
		t.Fatalf("в таблице %d строк, ожидалось 2", stored)
	}
	_ = first
	_ = second
}

// Конкурентные постановки через один Database: дубликатов нет, квота не
// превышается, ошибки явные.
func TestTransitQueueConcurrentEnqueues(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "concurrent.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	clock := newTransitClock()
	queue, err := NewTransitQueue(db, TransitQueueOptions{
		TTL: time.Hour, MaxMessages: 4, Now: clock.Now,
	})
	if err != nil {
		t.Fatal(err)
	}
	relay, sender := identity.NodeID{0xC1}, identity.NodeID{0xA1}
	const senders = 8
	prepared := make([]TransitMessage, senders)
	for i := range prepared {
		prepared[i] = transitMessage(sender, relay, byte(i+1), "сообщение")
	}
	var wg sync.WaitGroup
	unique := make([]error, senders)
	for i := 0; i < senders; i++ {
		wg.Add(1)
		go func(index int) {
			defer wg.Done()
			_, _, unique[index] = queue.Enqueue(context.Background(), prepared[index])
		}(i)
	}
	wg.Wait()
	enqueued, quota := 0, 0
	for _, err := range unique {
		switch {
		case err == nil:
			enqueued++
		case errors.Is(err, ErrTransitQuotaExceeded):
			quota++
		default:
			t.Fatalf("неожиданная ошибка постановки: %v", err)
		}
	}
	if enqueued != 4 || quota != senders-4 {
		t.Fatalf("успешных %d, отклонённых %d, ожидалось %d и %d",
			enqueued, quota, 4, senders-4)
	}
	// Параллельная постановка одного уже сохранённого сообщения создаёт
	// ровно одну строку: дубликаты принимаются и при заполненной очереди.
	stored, err := queue.ListForDestination(context.Background(), relay, 10)
	if err != nil || len(stored) != 4 {
		t.Fatalf("строки после конкуренции: %+v err %v", stored, err)
	}
	target := stored[0].TransitMessage
	same := make([]error, senders)
	for i := 0; i < senders; i++ {
		wg.Add(1)
		go func(index int) {
			defer wg.Done()
			_, duplicate, err := queue.Enqueue(context.Background(), target)
			if err == nil && !duplicate {
				same[index] = errors.New("повтор не распознан как дубликат")
				return
			}
			same[index] = err
		}(i)
	}
	wg.Wait()
	for _, err := range same {
		if err != nil {
			t.Fatalf("параллельный дубликат: %v", err)
		}
	}
	if list, err := queue.ListForDestination(context.Background(), relay, 10); err != nil || len(list) != 4 {
		t.Fatalf("строки после дубликатов: %+v err %v", list, err)
	}
}

func TestTransitQueueKeepsChatHistoryUntouched(t *testing.T) {
	db, queue, _ := openTransitDB(t)
	relay, sender := identity.NodeID{0xC1}, identity.NodeID{0xA1}
	ctx := context.Background()
	if _, _, err := queue.Enqueue(ctx, transitMessage(sender, relay, 1, "транзит")); err != nil {
		t.Fatal(err)
	}
	page, next, err := db.PageChatMessages(ctx, relay, 0, 50)
	if err != nil || len(page) != 0 || next != 0 {
		t.Fatalf("очередь создала историю чата: %+v next %d err %v", page, next, err)
	}
	conversations, _, err := db.ChatConversations(ctx, 0, 50)
	if err != nil || len(conversations) != 0 {
		t.Fatalf("очередь создала диалоги: %+v err %v", conversations, err)
	}
	// Запись истории чата не попадает в очередь транзита.
	if _, err := db.StoreOutgoingChat(ctx, ChatMessage{
		OriginID: sender, DestinationID: relay, MessageID: protocol.MessageID{9},
		Text: "прямое сообщение", CreatedAtUnixMS: NowUnixMS(),
		StoredAtUnixMS: NowUnixMS(), LastAttemptAtUnixMS: NowUnixMS(),
		Direction: ChatOutgoing, Status: ChatStatusPending,
	}); err != nil {
		t.Fatal(err)
	}
	list, err := queue.ListForDestination(ctx, relay, 10)
	if err != nil || len(list) != 1 || list[0].Text != "транзит" {
		t.Fatalf("история попала в очередь: %+v err %v", list, err)
	}
	if page, _, err = db.PageChatMessages(ctx, relay, 0, 50); err != nil || len(page) != 1 {
		t.Fatalf("история изменилась очередью: %+v err %v", page, err)
	}
}

// forwardingMeta — метаданные подготовленного DATA для тестов.
func forwardingMeta(prev identity.NodeID, id byte, hop uint32) TransitMeta {
	return TransitMeta{PacketID: protocol.PacketID{id}, HopLimit: hop, PrevNode: prev}
}

func TestTransitQueueForwardingEnqueueReadyAndCursor(t *testing.T) {
	_, queue, clock := openTransitDB(t)
	sender, relay, recipient := identity.NodeID{0xA1}, identity.NodeID{0xB1}, identity.NodeID{0xC1}
	ctx := context.Background()
	first, _, err := queue.EnqueueForForwarding(ctx,
		transitMessage(sender, recipient, 1, "первое"), forwardingMeta(relay, 0x21, 1))
	if err != nil {
		t.Fatal(err)
	}
	second, _, err := queue.EnqueueForForwarding(ctx,
		transitMessage(sender, recipient, 2, "второе"), forwardingMeta(relay, 0x22, 1))
	if err != nil {
		t.Fatal(err)
	}
	// Обычная постановка без метаданных не отправляется автоматически.
	if _, _, err := queue.Enqueue(ctx, transitMessage(sender, recipient, 3, "без метаданных")); err != nil {
		t.Fatal(err)
	}
	// Другой адресат не попадает в выборку.
	if _, _, err := queue.EnqueueForForwarding(ctx,
		transitMessage(sender, relay, 4, "не мне"), forwardingMeta(sender, 0x24, 1)); err != nil {
		t.Fatal(err)
	}

	page, err := queue.ReadyForForwarding(ctx, recipient, 0, 1)
	if err != nil || len(page) != 1 {
		t.Fatalf("первая порция: %+v err %v", page, err)
	}
	if page[0].Seq != first.Seq || page[0].Meta != (TransitMeta{
		PacketID: protocol.PacketID{0x21}, HopLimit: 1, PrevNode: relay,
	}) {
		t.Fatalf("метаданные первой записи: %+v", page[0])
	}
	// Курсорная выборка продолжает после seq первой записи.
	rest, err := queue.ReadyForForwarding(ctx, recipient, page[0].Seq, 10)
	if err != nil || len(rest) != 1 || rest[0].Seq != second.Seq {
		t.Fatalf("вторая порция: %+v err %v", rest, err)
	}
	if got, err := queue.ReadyForForwarding(ctx, relay, 0, 10); err != nil || len(got) != 1 {
		t.Fatalf("выборка по другому адресату: %+v err %v", got, err)
	}
	// Истёкшие записи не возвращаются.
	clock.advance(11 * time.Minute)
	if list, err := queue.ReadyForForwarding(ctx, recipient, 0, 10); err != nil || len(list) != 0 {
		t.Fatalf("просроченные записи вернулись: %+v err %v", list, err)
	}
}

func TestTransitQueueForwardingDuplicateKeepsBudgetAndTimes(t *testing.T) {
	_, queue, _ := openTransitDB(t)
	sender, relay, recipient := identity.NodeID{0xA1}, identity.NodeID{0xB1}, identity.NodeID{0xC1}
	ctx := context.Background()
	message := transitMessage(sender, recipient, 5, "текст")
	first, duplicate, err := queue.EnqueueForForwarding(ctx,
		message, forwardingMeta(relay, 0x25, 2))
	if err != nil || duplicate {
		t.Fatalf("первая постановка: %+v duplicate=%v err %v", first, duplicate, err)
	}
	// Повтор с большим бюджетом: сохранённый бюджет и времена прежние.
	repeat, duplicate, err := queue.EnqueueForForwarding(ctx,
		message, forwardingMeta(relay, 0x26, 4))
	if err != nil || !duplicate {
		t.Fatalf("повтор: duplicate=%v err %v", duplicate, err)
	}
	if repeat.Seq != first.Seq || repeat.ExpiresAtUnixMS != first.ExpiresAtUnixMS {
		t.Fatalf("повтор изменил запись: %+v против %+v", repeat, first)
	}
	page, err := queue.ReadyForForwarding(ctx, recipient, 0, 10)
	if err != nil || len(page) != 1 {
		t.Fatalf("выборка после повтора: %+v err %v", page, err)
	}
	if page[0].Meta.HopLimit != 2 || page[0].Meta.PacketID != (protocol.PacketID{0x25}) {
		t.Fatalf("метаданные после повтора с большим бюджетом: %+v", page[0].Meta)
	}
	// Повтор с меньшим бюджетом допускает только уменьшение.
	if _, _, err := queue.EnqueueForForwarding(ctx,
		message, forwardingMeta(relay, 0x27, 1)); err != nil {
		t.Fatal(err)
	}
	page, err = queue.ReadyForForwarding(ctx, recipient, 0, 10)
	if err != nil || len(page) != 1 || page[0].Meta.HopLimit != 1 {
		t.Fatalf("бюджет после уменьшения: %+v err %v", page, err)
	}
}

func TestTransitQueueForwardingValidation(t *testing.T) {
	_, queue, _ := openTransitDB(t)
	sender, relay, recipient := identity.NodeID{0xA1}, identity.NodeID{0xB1}, identity.NodeID{0xC1}
	ctx := context.Background()
	for _, tc := range []struct {
		name string
		meta TransitMeta
	}{
		{"нулевой бюджет", forwardingMeta(relay, 0x31, 0)},
		{"нулевой предыдущий узел", TransitMeta{PacketID: protocol.PacketID{0x32}, HopLimit: 1}},
	} {
		if _, _, err := queue.EnqueueForForwarding(ctx,
			transitMessage(sender, recipient, 6, tc.name), tc.meta); !errors.Is(err, ErrTransitInvalid) {
			t.Fatalf("%s: err %v", tc.name, err)
		}
	}
}

// Дубль постановки для строки версии 3 без метаданных добавляет бюджет
// реально пришедшего пакета: выдумывать его из маршрута нельзя, но
// фактически повторившийся пакет несёт собственный оставшийся бюджет.
func TestTransitQueueForwardingLegacyRowGainsRealBudget(t *testing.T) {
	_, queue, _ := openTransitDB(t)
	sender, relay, recipient := identity.NodeID{0xA1}, identity.NodeID{0xB1}, identity.NodeID{0xC1}
	ctx := context.Background()
	message := transitMessage(sender, recipient, 7, "из версии 3")
	if _, _, err := queue.Enqueue(ctx, message); err != nil {
		t.Fatal(err)
	}
	if page, err := queue.ReadyForForwarding(ctx, recipient, 0, 10); err != nil || len(page) != 0 {
		t.Fatalf("строка без метаданных вернулась: %+v err %v", page, err)
	}
	if _, _, err := queue.EnqueueForForwarding(ctx,
		message, forwardingMeta(relay, 0x37, 3)); err != nil {
		t.Fatal(err)
	}
	page, err := queue.ReadyForForwarding(ctx, recipient, 0, 10)
	if err != nil || len(page) != 1 || page[0].Meta.HopLimit != 3 {
		t.Fatalf("строка без метаданных не получила реальный бюджет: %+v err %v", page, err)
	}
}
