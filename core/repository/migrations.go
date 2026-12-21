package repository

import (
	"context"
	"database/sql"
	"fmt"
)

const schemaVersion = 4

func migrate(ctx context.Context, db *sql.DB) (err error) {
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()

	var version int
	if err = tx.QueryRowContext(ctx, "PRAGMA user_version").Scan(&version); err != nil {
		return err
	}
	if version > schemaVersion {
		return fmt.Errorf("unsupported database schema version %d", version)
	}
	if version < 1 {
		if _, err = tx.ExecContext(ctx, `CREATE TABLE local_node (
			singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
			id BLOB NOT NULL UNIQUE CHECK(length(id) = 32),
			name TEXT NOT NULL CHECK(length(trim(name)) > 0),
			created_at INTEGER NOT NULL,
			updated_at INTEGER NOT NULL
		)`); err != nil {
			return fmt.Errorf("migration 1: %w", err)
		}
		if _, err = tx.ExecContext(ctx, "PRAGMA user_version = 1"); err != nil {
			return err
		}
	}
	if version < 2 {
		if _, err = tx.ExecContext(ctx, `CREATE TABLE messages (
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
			return fmt.Errorf("migration 2: %w", err)
		}
		if _, err = tx.ExecContext(ctx,
			"CREATE INDEX idx_messages_dialog_in ON messages(origin_id, seq)",
		); err != nil {
			return fmt.Errorf("migration 2: %w", err)
		}
		if _, err = tx.ExecContext(ctx,
			"CREATE INDEX idx_messages_dialog_out ON messages(destination_id, seq)",
		); err != nil {
			return fmt.Errorf("migration 2: %w", err)
		}
		if _, err = tx.ExecContext(ctx, "PRAGMA user_version = 2"); err != nil {
			return err
		}
	}
	if version < 3 {
		if _, err = tx.ExecContext(ctx, `CREATE TABLE transit_messages (
			seq INTEGER PRIMARY KEY,
			origin_id BLOB NOT NULL CHECK(length(origin_id) = 32),
			destination_id BLOB NOT NULL CHECK(length(destination_id) = 32),
			message_id BLOB NOT NULL CHECK(length(message_id) = 16),
			text TEXT NOT NULL,
			created_at INTEGER NOT NULL CHECK(created_at > 0),
			enqueued_at INTEGER NOT NULL CHECK(enqueued_at > 0),
			expires_at INTEGER NOT NULL CHECK(expires_at > enqueued_at),
			UNIQUE(origin_id, message_id)
		)`); err != nil {
			return fmt.Errorf("миграция 3: %w", err)
		}
		if _, err = tx.ExecContext(ctx,
			"CREATE INDEX idx_transit_destination ON transit_messages(destination_id, seq)",
		); err != nil {
			return fmt.Errorf("миграция 3: %w", err)
		}
		if _, err = tx.ExecContext(ctx, "PRAGMA user_version = 3"); err != nil {
			return err
		}
	}
	if version < 4 {
		// Метаданные пересылки: исходный PacketID подготовленного DATA,
		// оставшийся бюджет переходов и узел-отправитель для проверки
		// возврата назад. Строки transit_messages без метаданных
		// (поставленные в схеме 3) автоматически не отправляются.
		if _, err = tx.ExecContext(ctx, `CREATE TABLE transit_forwarding (
			seq INTEGER PRIMARY KEY REFERENCES transit_messages(seq) ON DELETE CASCADE,
			packet_id BLOB NOT NULL UNIQUE CHECK(length(packet_id) = 16),
			hop_limit INTEGER NOT NULL CHECK(hop_limit > 0),
			prev_node BLOB NOT NULL CHECK(length(prev_node) = 32)
		)`); err != nil {
			return fmt.Errorf("миграция 4: %w", err)
		}
		if _, err = tx.ExecContext(ctx, "PRAGMA user_version = 4"); err != nil {
			return err
		}
	}
	return tx.Commit()
}
