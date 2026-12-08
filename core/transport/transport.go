// Package transport defines the ordered event boundary between Go Core and a
// platform-specific direct-link adapter. No Bluetooth API belongs here.
package transport

import "context"

// ConnectionID identifies one temporary physical link, not a logical NodeID.
type ConnectionID string

type EventType uint8

const (
	Connected EventType = iota + 1
	Disconnected
	Received
	SendFailed
)

// Event is owned by the receiver after it enters Events. Data must not be
// mutated or reused by the transport after publication.
type Event struct {
	Type       EventType
	Connection ConnectionID
	Data       []byte
	Err        error
}

// Transport emits events in order on one channel. Start and Stop must be safe
// against repeated calls; Send must be safe against concurrent Stop. Send may
// enqueue asynchronously but must copy data before returning. Immediate queue
// errors return from Send; later failures arrive as SendFailed events.
type Transport interface {
	Start(context.Context) (<-chan Event, error)
	Send(context.Context, ConnectionID, []byte) error
	Stop() error
}
