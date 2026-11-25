package repository

import (
	"context"
	"database/sql"
	"fmt"
)

const schemaVersion = 1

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
	return tx.Commit()
}
