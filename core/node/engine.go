// Package node manages directly connected, HELLO-identified neighbours and
// direct chat delivery (DATA/ACK) with local persistence. Routing beyond one
// hop and topology propagation are intentionally absent.
package node

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"sort"
	"sync"
	"time"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/repository"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/transport"
)

const MaxConnections = 64

var (
	ErrStarted         = errors.New("network node already started")
	ErrInvalidProfile  = errors.New("invalid local profile")
	ErrUnknownLink     = errors.New("unknown transport connection")
	ErrTransportClosed = errors.New("transport event stream closed")
	ErrNotRunning      = errors.New("network node is not running")
	ErrNoNeighborLink  = errors.New("no identified neighbour link")
)

// ProfileSource is fulfilled by repository.Database. The stable NodeID is
// read from the existing local profile; Engine never creates another identity.
type ProfileSource interface {
	LocalProfile(context.Context) (repository.LocalProfile, error)
}

type Neighbor struct {
	NodeID     identity.NodeID
	Name       string
	LastSeen   time.Time
	Connection transport.ConnectionID
}

type linkState struct {
	id       identity.NodeID
	name     string
	lastSeen time.Time
}

type Engine struct {
	source    ProfileSource
	store     MessageStore
	transport transport.Transport

	lifecycle sync.Mutex
	mu        sync.RWMutex
	profile   repository.LocalProfile
	links     map[transport.ConnectionID]linkState
	lastError error
	cancel    context.CancelFunc
	done      chan struct{}
}

func New(source ProfileSource, store MessageStore, link transport.Transport) (*Engine, error) {
	if source == nil || store == nil || link == nil {
		return nil, errors.New("profile source, message store and transport are required")
	}
	return &Engine{source: source, store: store, transport: link}, nil
}

func (e *Engine) Start(ctx context.Context) error {
	e.lifecycle.Lock()
	defer e.lifecycle.Unlock()
	e.mu.RLock()
	started := e.done != nil
	e.mu.RUnlock()
	if started {
		return ErrStarted
	}
	profile, err := e.source.LocalProfile(ctx)
	if err != nil {
		return fmt.Errorf("load local profile: %w", err)
	}
	if !profile.ID.Valid() || !protocol.ValidName(profile.Name) {
		return ErrInvalidProfile
	}
	runCtx, cancel := context.WithCancel(ctx)
	events, err := e.transport.Start(runCtx)
	if err != nil {
		cancel()
		_ = e.transport.Stop()
		return fmt.Errorf("start transport: %w", err)
	}
	if events == nil {
		cancel()
		_ = e.transport.Stop()
		return errors.New("transport returned no event stream")
	}
	done := make(chan struct{})
	e.mu.Lock()
	e.profile = profile
	e.links = make(map[transport.ConnectionID]linkState)
	e.lastError = nil
	e.cancel = cancel
	e.done = done
	e.mu.Unlock()
	go e.run(runCtx, events, done)
	return nil
}

// Stop waits for the event loop and then releases transport resources.
// Repeated calls are harmless. The transport must unblock Stop promptly.
func (e *Engine) Stop() error {
	e.lifecycle.Lock()
	defer e.lifecycle.Unlock()
	e.mu.RLock()
	done, cancel := e.done, e.cancel
	e.mu.RUnlock()
	if done == nil {
		return nil
	}
	cancel()
	err := e.transport.Stop()
	<-done
	e.mu.Lock()
	e.done = nil
	e.cancel = nil
	e.links = nil
	e.profile = repository.LocalProfile{}
	e.mu.Unlock()
	if err != nil {
		return fmt.Errorf("stop transport: %w", err)
	}
	return nil
}

func (e *Engine) run(ctx context.Context, events <-chan transport.Event, done chan struct{}) {
	defer close(done)
	defer func() {
		e.mu.Lock()
		e.links = nil
		e.mu.Unlock()
	}()
	for {
		select {
		case <-ctx.Done():
			return
		case event, ok := <-events:
			if !ok {
				if ctx.Err() == nil {
					e.record(ErrTransportClosed)
				}
				return
			}
			e.handle(ctx, event)
		}
	}
}

func (e *Engine) handle(ctx context.Context, event transport.Event) {
	if event.Connection == "" || len(event.Connection) > 128 {
		e.record(fmt.Errorf("%w: invalid connection ID", ErrUnknownLink))
		return
	}
	switch event.Type {
	case transport.Connected:
		e.connected(ctx, event.Connection)
	case transport.Disconnected:
		e.mu.Lock()
		delete(e.links, event.Connection)
		e.mu.Unlock()
	case transport.Received:
		e.received(ctx, event.Connection, event.Data)
	case transport.SendFailed:
		if event.Err == nil {
			e.record(errors.New("transport reported send failure without error"))
		} else {
			e.record(fmt.Errorf("send on %q: %w", event.Connection, event.Err))
		}
	default:
		e.record(fmt.Errorf("unknown transport event %d", event.Type))
	}
}

func (e *Engine) connected(ctx context.Context, connection transport.ConnectionID) {
	e.mu.Lock()
	if _, exists := e.links[connection]; exists {
		e.mu.Unlock()
		return // A duplicate event does not trigger another HELLO.
	}
	if len(e.links) >= MaxConnections {
		e.mu.Unlock()
		e.record(errors.New("too many direct connections"))
		return
	}
	e.links[connection] = linkState{} // Connected but not yet identified.
	profile := e.profile
	e.mu.Unlock()
	id, err := protocol.NewPacketID()
	if err != nil {
		e.record(fmt.Errorf("create HELLO ID: %w", err))
		return
	}
	frame, err := protocol.Encode(protocol.Packet{
		Version: protocol.Version, ID: id, Origin: profile.ID,
		Type: protocol.HelloType, HopLimit: 1,
		Hello: &protocol.Hello{Name: profile.Name},
	})
	if err != nil {
		e.record(fmt.Errorf("encode HELLO: %w", err))
		return
	}
	if err := e.transport.Send(ctx, connection, frame); err != nil {
		e.record(fmt.Errorf("send HELLO on %q: %w", connection, err))
	}
}

func (e *Engine) received(ctx context.Context, connection transport.ConnectionID, frame []byte) {
	e.mu.RLock()
	link, known := e.links[connection]
	localID := e.profile.ID
	e.mu.RUnlock()
	if !known {
		e.record(fmt.Errorf("%w: %q", ErrUnknownLink, connection))
		return
	}
	packet, err := protocol.Decode(frame)
	if err != nil {
		e.record(fmt.Errorf("receive on %q: %w", connection, err))
		return
	}
	if packet.Type == protocol.HelloType {
		e.hello(connection, link, localID, packet)
		return
	}
	// DATA and ACK are only meaningful from an identified neighbour; SQL
	// work and transport sends happen without holding the Engine mutex.
	if !link.id.Valid() {
		e.record(fmt.Errorf("%w: packet before HELLO", ErrUnknownLink))
		return
	}
	if packet.Origin != link.id {
		e.record(fmt.Errorf("%w: origin %s is not the link peer", ErrUnknownLink, packet.Origin))
		return
	}
	if packet.Destination != localID {
		e.record(fmt.Errorf("%w: packet for another destination", protocol.ErrInvalidPacket))
		return
	}
	if packet.HopLimit != 1 {
		e.record(fmt.Errorf("%w: direct chat requires hop limit 1", protocol.ErrInvalidPacket))
		return
	}
	switch packet.Type {
	case protocol.DataType:
		e.data(ctx, connection, packet, localID)
	case protocol.AckType:
		e.ack(ctx, packet)
	default:
		e.record(fmt.Errorf("%w: type %d from a neighbour", protocol.ErrInvalidPacket, packet.Type))
	}
}

// hello binds the link to the claimed NodeID after a valid HELLO.
func (e *Engine) hello(
	connection transport.ConnectionID, link linkState, localID identity.NodeID,
	packet protocol.Packet,
) {
	if packet.Origin == localID {
		e.record(errors.New("peer claimed local NodeID"))
		return
	}
	if link.id.Valid() && link.id != packet.Origin {
		e.record(errors.New("peer changed NodeID without disconnect"))
		return
	}
	e.mu.Lock()
	if _, exists := e.links[connection]; exists {
		e.links[connection] = linkState{
			id: packet.Origin, name: packet.Hello.Name, lastSeen: time.Now(),
		}
	}
	e.mu.Unlock()
}

// data stores the incoming message and only after a committed save answers
// with an ACK. A storage failure leaves the message unacknowledged.
func (e *Engine) data(
	ctx context.Context, connection transport.ConnectionID,
	packet protocol.Packet, localID identity.NodeID,
) {
	_, duplicate, err := e.store.SaveIncomingChat(ctx, repository.ChatMessage{
		OriginID: packet.Origin, DestinationID: localID,
		MessageID: packet.Data.MessageID, Text: packet.Data.Text,
		CreatedAtUnixMS: packet.Data.CreatedAtUnixMS,
		StoredAtUnixMS:  time.Now().UnixMilli(),
		Direction:       repository.ChatIncoming, Status: repository.ChatStatusReceived,
	})
	if err != nil {
		e.record(fmt.Errorf("store incoming message: %w", err))
		return
	}
	// A repeated DATA is answered with the same ACK again; nothing new is
	// stored and the duplicate flag stays observable to future debugging.
	_ = duplicate
	id, err := protocol.NewPacketID()
	if err != nil {
		e.record(fmt.Errorf("create ACK ID: %w", err))
		return
	}
	ack, err := protocol.Encode(protocol.Packet{
		Version: protocol.Version, ID: id, Origin: localID,
		Destination: packet.Origin, Type: protocol.AckType, HopLimit: 1,
		Ack: &protocol.Ack{MessageID: packet.Data.MessageID},
	})
	if err != nil {
		e.record(fmt.Errorf("encode ACK: %w", err))
		return
	}
	if err := e.transport.Send(ctx, connection, ack); err != nil {
		e.record(fmt.Errorf("send ACK on %q: %w", connection, err))
	}
}

// ack marks the peer-confirmed outgoing message delivered. A foreign or
// unknown ACK never changes the history.
func (e *Engine) ack(ctx context.Context, packet protocol.Packet) {
	confirmed, err := e.store.MarkChatDelivered(ctx, packet.Origin, packet.Ack.MessageID)
	if err != nil {
		e.record(fmt.Errorf("confirm delivery: %w", err))
		return
	}
	if !confirmed {
		e.record(fmt.Errorf("%w: no matching outgoing message for ACK", ErrUnknownLink))
	}
}

// LinkFor returns one deterministic connection of an identified neighbour:
// the same choice as Neighbors() makes for that NodeID.
func (e *Engine) LinkFor(peer identity.NodeID) (transport.ConnectionID, bool) {
	for _, neighbor := range e.Neighbors() {
		if neighbor.NodeID == peer {
			return neighbor.Connection, true
		}
	}
	return "", false
}

// Neighbors returns one snapshot per logical NodeID, even if it has several
// direct connections. A disconnected link disappears immediately.
func (e *Engine) Neighbors() []Neighbor {
	e.mu.RLock()
	byID := make(map[identity.NodeID]Neighbor)
	for connection, state := range e.links {
		if !state.id.Valid() {
			continue
		}
		current, exists := byID[state.id]
		if !exists || state.lastSeen.After(current.LastSeen) ||
			(state.lastSeen.Equal(current.LastSeen) && connection < current.Connection) {
			byID[state.id] = Neighbor{
				NodeID: state.id, Name: state.name,
				LastSeen: state.lastSeen, Connection: connection,
			}
		}
	}
	e.mu.RUnlock()
	out := make([]Neighbor, 0, len(byID))
	for _, neighbor := range byID {
		out = append(out, neighbor)
	}
	sort.Slice(out, func(i, j int) bool {
		return bytes.Compare(out[i].NodeID[:], out[j].NodeID[:]) < 0
	})
	return out
}

// LastError reports the most recent protocol or transport error. It does not
// turn an unidentified connection into a neighbour.
func (e *Engine) LastError() error {
	e.mu.RLock()
	defer e.mu.RUnlock()
	return e.lastError
}

func (e *Engine) record(err error) {
	e.mu.Lock()
	e.lastError = err
	e.mu.Unlock()
}
