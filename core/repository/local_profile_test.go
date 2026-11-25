package repository

import (
	"context"
	"database/sql"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestMigrationsAndProfilePersistence(t *testing.T) {
	path := filepath.Join(t.TempDir(), "nested", "sentinel.db")
	ctx := context.Background()
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(path); err != nil {
		t.Fatal(err)
	}
	var version int
	if err := db.db.QueryRow("PRAGMA user_version").Scan(&version); err != nil || version != schemaVersion {
		t.Fatalf("version %d: %v", version, err)
	}
	first, err := db.EnsureLocalProfile(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if first.ID == (NodeID{}) {
		t.Fatal("zero NodeID")
	}
	again, err := db.EnsureLocalProfile(ctx)
	if err != nil || again != first {
		t.Fatalf("repeat profile: %+v %v", again, err)
	}
	if _, err := db.db.Exec("INSERT INTO local_node(singleton,id,name,created_at,updated_at) VALUES(2, ?, 'other', 1, 1)", make([]byte, 32)); err == nil {
		t.Fatal("second local profile allowed")
	}
	if _, err := db.db.Exec("UPDATE local_node SET id = ? WHERE singleton = 1", []byte{1}); err == nil {
		t.Fatal("invalid NodeID allowed")
	}
	updated, err := db.UpdateLocalName(ctx, "  Новый узел  ")
	if err != nil || updated.Name != "Новый узел" || updated.ID != first.ID {
		t.Fatalf("update: %+v %v", updated, err)
	}
	for _, name := range []string{"", "  ", strings.Repeat("x", 33), "a\x00b", "\xff"} {
		if _, err := db.UpdateLocalName(ctx, name); err == nil {
			t.Fatalf("accepted invalid name %q", name)
		}
	}
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}
	db, err = Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if err := migrate(ctx, db.db); err != nil {
		t.Fatalf("repeat migration: %v", err)
	}
	reopened, err := db.EnsureLocalProfile(ctx)
	if err != nil || reopened.ID != first.ID || reopened.Name != updated.Name {
		t.Fatalf("persisted profile: %+v %v", reopened, err)
	}
}

func TestMalformedDatabaseAndFutureVersion(t *testing.T) {
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "sentinel.db")
	db, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.EnsureLocalProfile(ctx); err != nil {
		t.Fatal(err)
	}
	if _, err := db.db.Exec("UPDATE local_node SET name = ?", strings.Repeat("x", 33)); err != nil {
		t.Fatal(err)
	}
	if _, err := db.LocalProfile(ctx); err == nil {
		t.Fatal("accepted malformed stored name")
	}
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}
	raw, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := raw.Exec("PRAGMA user_version = 999"); err != nil {
		t.Fatal(err)
	}
	raw.Close()
	if _, err := Open(path); err == nil {
		t.Fatal("accepted unknown future schema")
	}
}
