package repository

import (
	"context"
	"database/sql"
	"errors"
	"path/filepath"
	"strings"
	"testing"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
)

func openChatDB(t *testing.T) (*Database, LocalProfile) {
	t.Helper()
	db, err := Open(filepath.Join(t.TempDir(), "sentinel.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	profile, err := db.EnsureLocalProfile(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	return db, profile
}

func peerNode(t *testing.T, seed byte) identity.NodeID {
	t.Helper()
	var peer identity.NodeID
	peer[0] = seed
	return peer
}

func (d *Database) countMessages(t *testing.T) int {
	t.Helper()
	var count int
	if err := d.db.QueryRow("SELECT COUNT(*) FROM messages").Scan(&count); err != nil {
		t.Fatal(err)
	}
	return count
}

func outgoingRow(t *testing.T, db *Database, local, peer identity.NodeID, text string) ChatMessage {
	t.Helper()
	id, err := NewChatMessageID()
	if err != nil {
		t.Fatal(err)
	}
	now := NowUnixMS()
	stored, err := db.StoreOutgoingChat(context.Background(), ChatMessage{
		OriginID: local, DestinationID: peer, MessageID: id, Text: text,
		CreatedAtUnixMS: now, StoredAtUnixMS: now, LastAttemptAtUnixMS: now,
		Direction: ChatOutgoing, Status: ChatStatusPending,
	})
	if err != nil {
		t.Fatal(err)
	}
	return stored
}

func TestMigrationKeepsProfileAndReopens(t *testing.T) {
	path := filepath.Join(t.TempDir(), "sentinel.db")
	first, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	profile, err := first.EnsureLocalProfile(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if err := first.Close(); err != nil {
		t.Fatal(err)
	}
	second, err := Open(path)
	if err != nil {
		t.Fatalf("reopen after migration: %v", err)
	}
	t.Cleanup(func() { _ = second.Close() })
	reread, err := second.LocalProfile(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if reread.ID != profile.ID || reread.Name != profile.Name {
		t.Fatal("migration changed the local profile")
	}
	var version int
	if err := second.db.QueryRow("PRAGMA user_version").Scan(&version); err != nil {
		t.Fatal(err)
	}
	if version != schemaVersion {
		t.Fatalf("версия схемы %d, ожидалась актуальная %d", version, schemaVersion)
	}
}

func TestValidChatText(t *testing.T) {
	valid := []string{"привет", "a", " текст ", strings.Repeat("ж", 2048)}
	for _, text := range valid {
		if !ValidChatText(text) {
			t.Fatalf("valid text rejected: %q", text[:8])
		}
	}
	invalid := []string{
		"", "   ", "\t\n ", strings.Repeat("ж", 2049),
		strings.Repeat("a", MaxChatTextBytes+1), "a\x00b",
	}
	for _, text := range invalid {
		if ValidChatText(text) {
			t.Fatalf("invalid text accepted: %q", text[:min(len(text), 8)])
		}
	}
}

func min(a, b int) int {
	if a < b {
		return a
	}
	return b
}

func TestStoreOutgoingChatAndHistory(t *testing.T) {
	db, local := openChatDB(t)
	peer := peerNode(t, 1)
	first := outgoingRow(t, db, local.ID, peer, "первое")
	second := outgoingRow(t, db, local.ID, peer, "второе")
	if first.Seq >= second.Seq {
		t.Fatalf("seq is not monotonic: %d then %d", first.Seq, second.Seq)
	}
	if first.Status != ChatStatusPending || first.LastAttemptAtUnixMS == 0 {
		t.Fatalf("unexpected outgoing row: %+v", first)
	}
	incoming := ChatMessage{
		OriginID: peer, DestinationID: local.ID,
		MessageID: protocol.MessageID{7}, Text: "ответ",
		CreatedAtUnixMS: NowUnixMS(), StoredAtUnixMS: NowUnixMS(),
		Direction: ChatIncoming, Status: ChatStatusReceived,
	}
	if _, _, err := db.SaveIncomingChat(context.Background(), incoming); err != nil {
		t.Fatal(err)
	}
	page, next, err := db.PageChatMessages(context.Background(), peer, 0, 50)
	if err != nil {
		t.Fatal(err)
	}
	if len(page) != 3 || next != 0 {
		t.Fatalf("page len %d next %d", len(page), next)
	}
	if page[0].Text != "первое" || page[1].Text != "второе" || page[2].Text != "ответ" {
		t.Fatalf("history is not in seq order: %+v", page)
	}
	// The dialogue filter excludes other peers.
	other := peerNode(t, 2)
	if _, _, err := db.SaveIncomingChat(context.Background(), ChatMessage{
		OriginID: other, DestinationID: local.ID,
		MessageID: protocol.MessageID{8}, Text: "чужое",
		CreatedAtUnixMS: NowUnixMS(), StoredAtUnixMS: NowUnixMS(),
		Direction: ChatIncoming, Status: ChatStatusReceived,
	}); err != nil {
		t.Fatal(err)
	}
	page, _, err = db.PageChatMessages(context.Background(), peer, 0, 50)
	if err != nil {
		t.Fatal(err)
	}
	if len(page) != 3 {
		t.Fatalf("another peer leaked into the dialogue: %+v", page)
	}
	// Paging: the cursor is the smallest seq of the returned page.
	page, next, err = db.PageChatMessages(context.Background(), peer, 0, 1)
	if err != nil {
		t.Fatal(err)
	}
	if len(page) != 1 || page[0].Text != "ответ" || next != page[0].Seq {
		t.Fatalf("page %d next %d, want newest only with cursor %d",
			page[0].Seq, next, page[0].Seq)
	}
	older, _, err := db.PageChatMessages(context.Background(), peer, next, 50)
	if err != nil {
		t.Fatal(err)
	}
	if len(older) != 2 || older[0].Text != "первое" || older[1].Text != "второе" {
		t.Fatalf("cursor page: %+v", older)
	}
}

func TestChatPaginationSkipsNothing(t *testing.T) {
	db, local := openChatDB(t)
	peer := peerNode(t, 21)
	for i := 0; i < 5; i++ {
		outgoingRow(t, db, local.ID, peer, "строка")
	}
	seen := map[int64]bool{}
	var order []int64
	var lastInPage int64
	cursor := int64(0)
	for rounds := 0; rounds < 10; rounds++ {
		page, next, err := db.PageChatMessages(context.Background(), peer, cursor, 2)
		if err != nil {
			t.Fatal(err)
		}
		for i, message := range page {
			if seen[message.Seq] {
				t.Fatalf("seq %d returned twice", message.Seq)
			}
			if i > 0 && message.Seq < lastInPage {
				t.Fatalf("page is not in ascending seq order: %v", page)
			}
			seen[message.Seq] = true
			lastInPage = message.Seq
			order = append(order, message.Seq)
		}
		if next == 0 {
			break
		}
		if len(page) == 0 {
			t.Fatal("cursor without rows: rows are being skipped")
		}
		cursor = next
	}
	if len(seen) != 5 {
		t.Fatalf("pagination returned %d of 5 rows: %v", len(seen), order)
	}
}

func TestIncomingDuplicateAndConflict(t *testing.T) {
	db, local := openChatDB(t)
	peer := peerNode(t, 3)
	createdAt := NowUnixMS()
	message := ChatMessage{
		OriginID: peer, DestinationID: local.ID,
		MessageID: protocol.MessageID{9}, Text: "дубль",
		CreatedAtUnixMS: createdAt, StoredAtUnixMS: NowUnixMS(),
		Direction: ChatIncoming, Status: ChatStatusReceived,
	}
	first, duplicate, err := db.SaveIncomingChat(context.Background(), message)
	if err != nil || duplicate {
		t.Fatalf("first save: stored %+v duplicate %v err %v", first, duplicate, err)
	}
	again, duplicate, err := db.SaveIncomingChat(context.Background(), ChatMessage{
		OriginID: peer, DestinationID: local.ID,
		MessageID: protocol.MessageID{9}, Text: "дубль",
		CreatedAtUnixMS: createdAt, StoredAtUnixMS: NowUnixMS(),
		Direction: ChatIncoming, Status: ChatStatusReceived,
	})
	if err != nil {
		t.Fatal(err)
	}
	if !duplicate || again.Seq != first.Seq || again.Text != first.Text {
		t.Fatalf("duplicate created a different row: %+v vs %+v", again, first)
	}
	rows := db.countMessages(t)
	if rows != 1 {
		t.Fatalf("duplicate stored a second row: %d", rows)
	}
	conflict := message
	conflict.Text = "другой текст"
	if _, _, err := db.SaveIncomingChat(context.Background(), conflict); !errors.Is(err, ErrChatConflict) {
		t.Fatalf("conflict error: %v", err)
	}
	if db.countMessages(t) != 1 {
		t.Fatal("conflict overwrote the history")
	}
}

func TestMarkChatDeliveredRules(t *testing.T) {
	db, local := openChatDB(t)
	peer := peerNode(t, 4)
	other := peerNode(t, 5)
	row := outgoingRow(t, db, local.ID, peer, "ждёт")
	incoming := ChatMessage{
		OriginID: peer, DestinationID: local.ID,
		MessageID: protocol.MessageID{11}, Text: "вход",
		CreatedAtUnixMS: NowUnixMS(), StoredAtUnixMS: NowUnixMS(),
		Direction: ChatIncoming, Status: ChatStatusReceived,
	}
	if _, _, err := db.SaveIncomingChat(context.Background(), incoming); err != nil {
		t.Fatal(err)
	}
	outgoingID := protocol.MessageID(row.MessageID)
	confirmed, err := db.MarkChatDelivered(context.Background(), peer, outgoingID)
	if err != nil || !confirmed {
		t.Fatalf("confirm: %v %v", confirmed, err)
	}
	confirmed, err = db.MarkChatDelivered(context.Background(), peer, outgoingID)
	if err != nil || !confirmed {
		t.Fatalf("repeated ACK must be idempotent: %v %v", confirmed, err)
	}
	reread, err := db.ChatMessageBySeq(row.Seq)
	if err != nil {
		t.Fatal(err)
	}
	if reread.Status != ChatStatusDelivered || reread.LastError != "" {
		t.Fatalf("delivered row: %+v", reread)
	}
	unknown, err := db.MarkChatDelivered(context.Background(), peer, protocol.MessageID{31})
	if err != nil || unknown {
		t.Fatalf("unknown ACK confirmed something: %v %v", unknown, err)
	}
	wrongPeer, err := db.MarkChatDelivered(context.Background(), other, outgoingID)
	if err != nil || wrongPeer {
		t.Fatalf("a foreign peer confirmed our message: %v %v", wrongPeer, err)
	}
	// A delivered message is never downgraded by a later attempt.
	if err := db.MarkChatAttempt(context.Background(), row.Seq,
		NowUnixMS(), ChatStatusUnconfirmed, "поздний повтор"); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("delivered row was downgraded: %v", err)
	}
}

func TestHistorySurvivesReopen(t *testing.T) {
	path := filepath.Join(t.TempDir(), "sentinel.db")
	first, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	profile, err := first.EnsureLocalProfile(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	peer := peerNode(t, 6)
	row := outgoingRow(t, first, profile.ID, peer, "переживает перезапуск")
	if err := first.Close(); err != nil {
		t.Fatal(err)
	}
	second, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = second.Close() })
	page, _, err := second.PageChatMessages(context.Background(), peer, 0, 50)
	if err != nil {
		t.Fatal(err)
	}
	if len(page) != 1 || page[0].Seq != row.Seq || page[0].Text != row.Text {
		t.Fatalf("history lost after reopen: %+v", page)
	}
}

func TestChatConversationsOrder(t *testing.T) {
	db, local := openChatDB(t)
	peerA := peerNode(t, 7)
	peerB := peerNode(t, 8)
	outgoingRow(t, db, local.ID, peerA, "ранний")
	outgoingRow(t, db, local.ID, peerA, "поздний")
	outgoingRow(t, db, local.ID, peerB, "другому")
	conversations, next, err := db.ChatConversations(context.Background(), 0, 10)
	if err != nil {
		t.Fatal(err)
	}
	if len(conversations) != 2 || next != 0 {
		t.Fatalf("conversations %+v next %d", conversations, next)
	}
	if conversations[0].PeerID != peerB || conversations[1].PeerID != peerA {
		t.Fatalf("conversations are not newest first: %+v", conversations)
	}
	page, next, err := db.ChatConversations(context.Background(), 0, 1)
	if err != nil {
		t.Fatal(err)
	}
	if len(page) != 1 || page[0].PeerID != peerB || next != page[0].LastSeq {
		t.Fatalf("conversation cursor: %+v next %d", page, next)
	}
	rest, next, err := db.ChatConversations(context.Background(), next, 10)
	if err != nil {
		t.Fatal(err)
	}
	if len(rest) != 1 || rest[0].PeerID != peerA || next != 0 {
		t.Fatalf("rest of conversations: %+v next %d", rest, next)
	}
}
