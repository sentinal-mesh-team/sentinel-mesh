package main

import (
	"context"
	"encoding/hex"
	"fmt"
	"path/filepath"
	"strings"
	"testing"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
)

func staticConfig(payload string) int32 {
	return initializeNetworkWithRoutes([]byte(payload))
}

func openBridgeDatabase(t *testing.T) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "sentinel.db")
	if code := initialize(path); code != 0 {
		t.Fatalf("initialize: code %d", code)
	}
	t.Cleanup(func() { shutdown() })
	profile, err := database.LocalProfile(context.Background())
	if err != nil {
		t.Fatalf("local profile: %v", err)
	}
	return hex.EncodeToString(profile.ID[:])
}

func routeEntry(destination, nextHop string, hopLimit int) string {
	return fmt.Sprintf(
		`{"destination": "%s", "nextHop": "%s", "hopLimit": %d}`,
		destination, nextHop, hopLimit)
}

func standConfig(localID, peerID, remoteID string) string {
	return fmt.Sprintf(
		`{"version": 1, "localNodeId": "%s", "routes": [%s]}`,
		localID, routeEntry(remoteID, peerID, 2))
}

func TestNetworkInitializeWithRoutesWithoutDatabase(t *testing.T) {
	if code := staticConfig(standConfig("ab"+strings.Repeat("11", 31), "cd"+strings.Repeat("22", 31), "ee"+strings.Repeat("33", 31))); code != -2 {
		t.Fatalf("static init without database: code %d", code)
	}
	// An empty payload is an invalid argument before the state is examined.
	if code := staticConfig(""); code != -1 {
		t.Fatalf("empty payload without database: code %d", code)
	}
}

func TestNetworkInitializeWithRoutesAcceptsStandTable(t *testing.T) {
	// One database for the whole test: every reopen keeps the same identity.
	path := filepath.Join(t.TempDir(), "sentinel.db")
	if code := initialize(path); code != 0 {
		t.Fatalf("initialize: code %d", code)
	}
	t.Cleanup(func() { shutdown() })
	profile, err := database.LocalProfile(context.Background())
	if err != nil {
		t.Fatalf("local profile: %v", err)
	}
	localID := hex.EncodeToString(profile.ID[:])
	peerID := "bb" + strings.Repeat("22", 31)
	remoteID := "cc" + strings.Repeat("33", 31)

	if code := staticConfig(standConfig(localID, peerID, remoteID)); code != 0 {
		t.Fatalf("static init: code %d", code)
	}
	if network == nil || link == nil {
		t.Fatal("static engine was not published")
	}
	// The regular initialization stays idempotent after the static one and
	// must not replace the routed Engine.
	if code := int(NetworkInitialize()); code != 0 {
		t.Fatalf("direct init after static: code %d", code)
	}
	if len(network.Neighbors()) != 0 {
		t.Fatal("engine started without a Start call")
	}

	if code := shutdown(); code != 0 {
		t.Fatalf("shutdown: code %d", code)
	}

	// Hop budget boundaries: 1 and the protocol maximum are both accepted;
	// hex NodeIDs of any case are accepted by the parser.
	if code := initialize(path); code != 0 {
		t.Fatalf("reinitialize: code %d", code)
	}
	bounded := fmt.Sprintf(
		`{"version": 1, "localNodeId": "%s", "routes": [%s, %s]}`,
		strings.ToUpper(localID),
		routeEntry(remoteID, peerID, 1),
		routeEntry(strings.ToUpper(peerID), strings.ToUpper(remoteID), int(protocol.MaxHopLimit)))
	if code := staticConfig(bounded); code != 0 {
		t.Fatalf("bounded hop limits: code %d", code)
	}

	if code := shutdown(); code != 0 {
		t.Fatalf("shutdown: code %d", code)
	}

	// The size boundary: a valid table padded to exactly 16384 bytes fits.
	if code := initialize(path); code != 0 {
		t.Fatalf("reinitialize: code %d", code)
	}
	full := standConfig(localID, peerID, remoteID)
	padded := full + strings.Repeat(" ", networkConfigMaxBytes-len(full))
	if code := staticConfig(padded); code != 0 {
		t.Fatalf("padded table: code %d", code)
	}
}

func TestNetworkInitializeWithRoutesRejectsInvalidConfigurations(t *testing.T) {
	localID := openBridgeDatabase(t)
	peerID := "bb" + strings.Repeat("22", 31)
	remoteID := "cc" + strings.Repeat("33", 31)
	valid := standConfig(localID, peerID, remoteID)

	tooManyRoutes := make([]string, 0, networkConfigMaxRoutes+1)
	for i := 0; i <= networkConfigMaxRoutes; i++ {
		tooManyRoutes = append(tooManyRoutes,
			routeEntry(fmt.Sprintf("%064x", i+1), peerID, 1))
	}
	oversized := valid + strings.Repeat(" ", networkConfigMaxBytes+1)

	cases := map[string]string{
		"broken json":           `{"version": 1,`,
		"unknown field":         fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "extra": true, "routes": [%s]}`, localID, routeEntry(remoteID, peerID, 2)),
		"trailing object":       valid + ` {}`,
		"trailing garbage":      valid + ` x`,
		"version zero":          fmt.Sprintf(`{"version": 0, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(remoteID, peerID, 2)),
		"version missing":       fmt.Sprintf(`{"localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(remoteID, peerID, 2)),
		"local id missing":      fmt.Sprintf(`{"version": 1, "routes": [%s]}`, routeEntry(remoteID, peerID, 2)),
		"routes missing":        fmt.Sprintf(`{"version": 1, "localNodeId": "%s"}`, localID),
		"routes empty":          fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": []}`, localID),
		"local id short":        standConfig("ab", peerID, remoteID),
		"local id non-hex":      standConfig(strings.Repeat("zz", 32), peerID, remoteID),
		"local id zero":         standConfig(strings.Repeat("00", 32), peerID, remoteID),
		"destination invalid":   fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry("cc", peerID, 2)),
		"next hop zero":         fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(remoteID, strings.Repeat("00", 32), 2)),
		"hop limit zero":        fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(remoteID, peerID, 0)),
		"hop limit over max":    fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(remoteID, peerID, int(protocol.MaxHopLimit)+1)),
		"hop limit missing":     fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [{"destination": "%s", "nextHop": "%s"}]}`, localID, remoteID, peerID),
		"hop limit fractional":  fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [{"destination": "%s", "nextHop": "%s", "hopLimit": 2.5}]}`, localID, remoteID, peerID),
		"hop limit negative":    fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [{"destination": "%s", "nextHop": "%s", "hopLimit": -1}]}`, localID, remoteID, peerID),
		"hop limit as string":   fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [{"destination": "%s", "nextHop": "%s", "hopLimit": "2"}]}`, localID, remoteID, peerID),
		"route fields missing":  fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [{"destination": "%s", "hopLimit": 2}]}`, localID, remoteID),
		"duplicate destination": fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s, %s]}`, localID, routeEntry(remoteID, peerID, 2), routeEntry(remoteID, peerID, 1)),
		"destination is local":  fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(localID, peerID, 1)),
		"next hop is local":     fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, routeEntry(remoteID, localID, 2)),
		"local id mismatch":     standConfig(strings.Repeat("dd", 32), peerID, remoteID),
		"too many routes":       fmt.Sprintf(`{"version": 1, "localNodeId": "%s", "routes": [%s]}`, localID, strings.Join(tooManyRoutes, ", ")),
		"oversized payload":     oversized,
	}

	for name, payload := range cases {
		if code := staticConfig(payload); code != -1 {
			t.Fatalf("%s: code %d, want -1", name, code)
		}
		if network != nil {
			t.Fatalf("%s: partial initialization left an engine", name)
		}
	}

	// A rejected configuration leaves no state: the direct engine is still
	// created afterwards and a further static attempt is a state error.
	if code := int(NetworkInitialize()); code != 0 {
		t.Fatalf("direct init after failures: code %d", code)
	}
	if code := staticConfig(valid); code != -3 {
		t.Fatalf("static init with existing engine: code %d", code)
	}
	// The direct engine stays untouched by the rejected static attempt.
	if code := int(NetworkInitialize()); code != 0 {
		t.Fatalf("direct init repeat: code %d", code)
	}
	if len(network.Neighbors()) != 0 {
		t.Fatal("rejected static attempt replaced the engine")
	}
}
