package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestInitializeShutdown(t *testing.T) {
	path := filepath.Join(t.TempDir(), "data", "sentinel.db")
	if code := initialize(path); code != 0 {
		t.Fatalf("initialize: code %d", code)
	}
	t.Cleanup(func() { shutdown() })
	if _, err := os.Stat(path); err != nil {
		t.Fatalf("database file: %v", err)
	}
	if code := initialize(path); code != 2 {
		t.Fatalf("duplicate initialize: code %d", code)
	}
	if code := shutdown(); code != 0 {
		t.Fatalf("shutdown: code %d", code)
	}
	if code := initialize(path); code != 0 {
		t.Fatalf("reinitialize: code %d", code)
	}
}
