package repository

import (
	"context"
	"database/sql"
	"path/filepath"
	"testing"
	"time"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
)

// buildVersion2Database создаёт настоящую базу схемы 2: применяются SQL
// миграций 1 и 2 из контракта схемы, затем записываются профиль и история
// чата. Код версии 3 не участвует, поэтому тест проверяет именно обновление
// существующей базы, а не понижение user_version у уже обновлённой.
func buildVersion2Database(t *testing.T, path string) identity.NodeID {
	t.Helper()
	raw, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = raw.Close() }()
	raw.SetMaxOpenConns(1)
	if _, err := raw.Exec(`CREATE TABLE local_node (
		singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
		id BLOB NOT NULL UNIQUE CHECK(length(id) = 32),
		name TEXT NOT NULL CHECK(length(trim(name)) > 0),
		created_at INTEGER NOT NULL,
		updated_at INTEGER NOT NULL
	)`); err != nil {
		t.Fatal(err)
	}
	if _, err := raw.Exec("PRAGMA user_version = 1"); err != nil {
		t.Fatal(err)
	}
	if _, err := raw.Exec(`CREATE TABLE messages (
		seq INTEGER PRIMARY KEY,
		origin_id BLOB NOT NULL CHECK(length(origin_id) = 32),
		destination_id BLOB NOT NULL CHECK(length(destination_id) = 32),
		message_id BLOB NOT NULL CHECK(length(message_id) = 16),
		text TEXT NOT NULL,
		created_at INTEGER NOT NULL,
		stored_at INTEGER NOT NULL,
		last_attempt_at INTEGER,
		direction TEXT NOT NULL CHECK(direction IN ('out', 'in')),
		status TEXT NOT NULL CHECK(
			direction = 'in' AND status = 'received'
			OR direction = 'out' AND status IN ('pending', 'unconfirmed', 'delivered')
		),
		last_error TEXT,
		UNIQUE(origin_id, message_id)
	)`); err != nil {
		t.Fatal(err)
	}
	for _, index := range []string{
		"CREATE INDEX idx_messages_dialog_in ON messages(origin_id, seq)",
		"CREATE INDEX idx_messages_dialog_out ON messages(destination_id, seq)",
	} {
		if _, err := raw.Exec(index); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := raw.Exec("PRAGMA user_version = 2"); err != nil {
		t.Fatal(err)
	}
	// Данные, написанные ещё версией 2: постоянный профиль и две записи
	// истории чата.
	profileID := identity.NodeID{0xA2}
	relay := identity.NodeID{0xC1}
	outgoingID := protocol.MessageID{0x11}
	incomingID := protocol.MessageID{0x12}
	now := time.Now().UnixMilli()
	if _, err := raw.Exec(
		`INSERT INTO local_node(singleton, id, name, created_at, updated_at)
		VALUES(1, ?, 'Узел второй версии', ?, ?)`,
		profileID[:], now, now); err != nil {
		t.Fatal(err)
	}
	if _, err := raw.Exec(`INSERT INTO messages(
		origin_id, destination_id, message_id, text, created_at, stored_at,
		last_attempt_at, direction, status
	) VALUES(?, ?, ?, ?, ?, ?, ?, 'out', 'pending')`,
		profileID[:], relay[:], outgoingID[:],
		"исходящее из второй версии", now, now, now); err != nil {
		t.Fatal(err)
	}
	if _, err := raw.Exec(`INSERT INTO messages(
		origin_id, destination_id, message_id, text, created_at, stored_at,
		direction, status
	) VALUES(?, ?, ?, ?, ?, ?, 'in', 'received')`,
		relay[:], profileID[:], incomingID[:],
		"входящее из второй версии", now, now); err != nil {
		t.Fatal(err)
	}
	var version int
	if err := raw.QueryRow("PRAGMA user_version").Scan(&version); err != nil {
		t.Fatal(err)
	}
	if version != 2 {
		t.Fatalf("подготовлена версия %d, ожидалась 2", version)
	}
	return profileID
}

func TestMigrationUpgradesRealVersion2Database(t *testing.T) {
	path := filepath.Join(t.TempDir(), "upgrade.db")
	profileID := buildVersion2Database(t, path)

	first, err := Open(path)
	if err != nil {
		t.Fatalf("обновление базы версии 2: %v", err)
	}
	var version int
	if err := first.db.QueryRow("PRAGMA user_version").Scan(&version); err != nil {
		t.Fatal(err)
	}
	if version != schemaVersion {
		t.Fatalf("версия схемы %d, ожидалась %d", version, schemaVersion)
	}
	// Профиль и история пережили обновление.
	profile, err := first.LocalProfile(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if profile.ID != profileID || profile.Name != "Узел второй версии" {
		t.Fatalf("профиль изменён миграцией: %+v", profile)
	}
	peer := identity.NodeID{0xC1}
	page, next, err := first.PageChatMessages(context.Background(), peer, 0, 50)
	if err != nil || len(page) != 2 || next != 0 {
		t.Fatalf("история после миграции: %+v next %d err %v", page, next, err)
	}
	// Очередь работает на обновлённой базе.
	queue, err := NewTransitQueue(first, TransitQueueOptions{
		TTL: time.Minute, MaxMessages: 4,
	})
	if err != nil {
		t.Fatal(err)
	}
	entry, duplicate, err := queue.Enqueue(context.Background(), TransitMessage{
		OriginID: peer, DestinationID: profile.ID,
		MessageID: protocol.MessageID{0x21}, Text: "транзит на обновлённой базе",
		CreatedAtUnixMS: NowUnixMS(),
	})
	if err != nil || duplicate {
		t.Fatalf("постановка в очередь: %+v duplicate %v err %v", entry, duplicate, err)
	}
	if err := first.Close(); err != nil {
		t.Fatal(err)
	}

	// Повторное открытие и повторный запуск миграций ничего не меняют.
	second, err := Open(path)
	if err != nil {
		t.Fatalf("повторное открытие: %v", err)
	}
	t.Cleanup(func() { _ = second.Close() })
	if err := second.db.QueryRow("PRAGMA user_version").Scan(&version); err != nil {
		t.Fatal(err)
	}
	if version != schemaVersion {
		t.Fatalf("версия схемы после повторного открытия %d, ожидалась %d",
			version, schemaVersion)
	}
	if _, err := second.LocalProfile(context.Background()); err != nil {
		t.Fatal(err)
	}
	if _, _, err := second.PageChatMessages(context.Background(), peer, 0, 50); err != nil {
		t.Fatal(err)
	}
	queue, err = NewTransitQueue(second, TransitQueueOptions{
		TTL: time.Minute, MaxMessages: 4,
	})
	if err != nil {
		t.Fatal(err)
	}
	list, err := queue.ListForDestination(context.Background(), profile.ID, 10)
	if err != nil || len(list) != 1 || list[0].Text != "транзит на обновлённой базе" {
		t.Fatalf("очередь после повторного открытия: %+v err %v", list, err)
	}
}
