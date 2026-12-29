package node

import (
	"encoding/hex"
	"errors"
	"fmt"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
)

// formatID печатает NodeID строчными hex-символами: тексты ошибок уходят
// через C ABI в Dart и обязаны оставаться валидным UTF-8 даже для сырых
// 32-байтовых идентификаторов.
func formatID(id identity.NodeID) string { return hex.EncodeToString(id[:]) }

var (
	ErrNoRoute           = errors.New("no static route to destination")
	ErrHopLimitExhausted = errors.New("hop limit exhausted")
	ErrRoutingLoop       = errors.New("packet would return to the sending peer")
)

// Route is one static entry of the routing table: packets addressed to
// Destination leave through NextHop, and a newly created packet toward
// Destination starts with that hop budget. Transit forwarding only uses
// NextHop; its budget travels inside the packet.
type Route struct {
	NextHop  identity.NodeID
	HopLimit uint32
}

// copyRoutes validates and copies the caller-owned table so later map edits
// cannot change a running Engine. Dynamic updates are out of scope.
func copyRoutes(routes map[identity.NodeID]Route) (map[identity.NodeID]Route, error) {
	if routes == nil {
		return nil, nil
	}
	copied := make(map[identity.NodeID]Route, len(routes))
	for destination, route := range routes {
		if !destination.Valid() || !route.NextHop.Valid() {
			return nil, fmt.Errorf("invalid route IDs for %s", formatID(destination))
		}
		if route.HopLimit < 1 || route.HopLimit > protocol.MaxHopLimit {
			return nil, fmt.Errorf("invalid hop limit %d for %s", route.HopLimit, formatID(destination))
		}
		copied[destination] = route
	}
	return copied, nil
}

// resolveRoute returns the next hop and the initial hop budget for a newly
// created packet toward destination. Without a static route the destination
// itself is the next hop with the direct-chat budget of one hop.
func resolveRoute(routes map[identity.NodeID]Route, destination identity.NodeID) (identity.NodeID, uint32) {
	if route, known := routes[destination]; known {
		return route.NextHop, route.HopLimit
	}
	return destination, 1
}

// routeAllowsPeer reports whether a packet authored by origin may arrive on a
// link identified as peer. Static routes keep the HELLO trust model: only a
// configured route forwards foreign traffic through that peer.
func routeAllowsPeer(routes map[identity.NodeID]Route, peer, origin identity.NodeID) bool {
	route, known := routes[origin]
	return known && route.NextHop == peer
}
