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
	routes    map[identity.NodeID]Route
	transit   TransitStore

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

// NewWithRoutes enables static multi-hop forwarding: the Engine keeps a copy
// of the caller-owned table and relays DATA/ACK toward routed destinations.
// Dynamic route updates are out of scope; direct chat keeps working without
// table entries through New's behaviour.
func NewWithRoutes(
	source ProfileSource, store MessageStore, link transport.Transport,
	routes map[identity.NodeID]Route,
) (*Engine, error) {
	engine, err := New(source, store, link)
	if err != nil {
		return nil, err
	}
	copied, err := copyRoutes(routes)
	if err != nil {
		return nil, err
	}
	engine.routes = copied
	return engine, nil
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
		e.hello(ctx, connection, link, localID, packet)
		return
	}
	// DATA and ACK are only meaningful from an identified neighbour; a
	// foreign author is accepted only when a static route forwards that
	// origin through this peer. SQL work and transport sends happen without
	// holding the Engine mutex.
	if !link.id.Valid() {
		e.record(fmt.Errorf("%w: packet before HELLO", ErrUnknownLink))
		return
	}
	if packet.Origin != link.id && !routeAllowsPeer(e.routes, link.id, packet.Origin) {
		e.record(fmt.Errorf("%w: origin %s is not the link peer", ErrUnknownLink, formatID(packet.Origin)))
		return
	}
	if packet.Destination == localID {
		// Direct chat keeps its strict one-hop budget; a routed final node
		// accepts the packet with whatever positive budget remains, because
		// the initial budget is a property of the whole route.
		if len(e.routes) == 0 && packet.HopLimit != 1 {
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
		return
	}
	if e.transit != nil && packet.Type == protocol.DataType {
		e.enqueueTransitData(ctx, link.id, packet)
		return
	}
	e.forward(ctx, connection, link.id, packet)
}

// forward relays one transit DATA/ACK toward its routed destination. The
// Engine stores nothing and answers no ACK for transit; failures stay
// observable through LastError.
func (e *Engine) forward(
	ctx context.Context, incoming transport.ConnectionID, peer identity.NodeID,
	packet protocol.Packet,
) {
	if len(e.routes) == 0 {
		e.record(fmt.Errorf("%w: packet for another destination", protocol.ErrInvalidPacket))
		return
	}
	if packet.Type != protocol.DataType && packet.Type != protocol.AckType {
		e.record(fmt.Errorf("%w: type %d is not forwardable", protocol.ErrInvalidPacket, packet.Type))
		return
	}
	route, known := e.routes[packet.Destination]
	if !known {
		e.record(fmt.Errorf("%w: %s", ErrNoRoute, formatID(packet.Destination)))
		return
	}
	if route.NextHop == peer {
		e.record(fmt.Errorf("%w: %s via %s", ErrRoutingLoop, formatID(packet.Destination), formatID(peer)))
		return
	}
	if packet.HopLimit <= 1 {
		e.record(fmt.Errorf("%w: %s", ErrHopLimitExhausted, formatID(packet.Destination)))
		return
	}
	connection, known := e.LinkFor(route.NextHop)
	if !known {
		e.record(fmt.Errorf("%w: next hop %s is not a neighbour", ErrNoNeighborLink, formatID(route.NextHop)))
		return
	}
	transit := protocol.Packet{
		Version: packet.Version, ID: packet.ID, Origin: packet.Origin,
		Destination: packet.Destination, Type: packet.Type,
		HopLimit: packet.HopLimit - 1,
	}
	if packet.Type == protocol.DataType {
		transit.Data = packet.Data
	} else {
		transit.Ack = packet.Ack
	}
	frame, err := protocol.Encode(transit)
	if err != nil {
		e.record(fmt.Errorf("encode transit %d: %w", packet.Type, err))
		return
	}
	// The Engine mutex is not held across the transport call.
	if err := e.transport.Send(ctx, connection, frame); err != nil {
		e.record(fmt.Errorf("forward on %q: %w", connection, err))
	}
}

// hello binds the link to the claimed NodeID after a valid HELLO.
func (e *Engine) hello(
	ctx context.Context, connection transport.ConnectionID, link linkState,
	localID identity.NodeID, packet protocol.Packet,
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
	_, exists := e.links[connection]
	if exists {
		e.links[connection] = linkState{
			id: packet.Origin, name: packet.Hello.Name, lastSeen: time.Now(),
		}
	}
	e.mu.Unlock()
	if !exists {
		return
	}
	// Повторный HELLO уже идентифицированного соединения не запускает
	// новую выгрузку очереди.
	if !link.id.Valid() && e.transit != nil {
		e.unloadRoutesTo(ctx, packet.Origin)
	}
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
	ack := protocol.Packet{
		Version: protocol.Version, Origin: localID,
		Destination: packet.Origin, Type: protocol.AckType,
		Ack: &protocol.Ack{MessageID: packet.Data.MessageID},
	}
	if len(e.routes) == 0 {
		// Direct chat answers on the incoming link as before.
		id, err := protocol.NewPacketID()
		if err != nil {
			e.record(fmt.Errorf("create ACK ID: %w", err))
			return
		}
		ack.ID = id
		ack.HopLimit = 1
		frame, err := protocol.Encode(ack)
		if err != nil {
			e.record(fmt.Errorf("encode ACK: %w", err))
			return
		}
		if err := e.transport.Send(ctx, connection, frame); err != nil {
			e.record(fmt.Errorf("send ACK on %q: %w", connection, err))
		}
		return
	}
	// Routed mode: the final author may be several hops away, so the ACK
	// follows the static route toward the origin.
	if err := e.sendRouted(ctx, packet.Origin, func(hopLimit uint32, id protocol.PacketID) (protocol.Packet, error) {
		ack.ID = id
		ack.HopLimit = hopLimit
		return ack, nil
	}); err != nil {
		e.record(fmt.Errorf("send ACK to %s: %w", formatID(packet.Origin), err))
	}
}

// sendRouted creates one new packet addressed to destination through the
// static route table and hands it to the transport. The transport error is
// returned unwrapped so callers can match it with errors.Is.
func (e *Engine) sendRouted(
	ctx context.Context, destination identity.NodeID,
	build func(hopLimit uint32, id protocol.PacketID) (protocol.Packet, error),
) error {
	nextHop, hopLimit := resolveRoute(e.routes, destination)
	id, err := protocol.NewPacketID()
	if err != nil {
		return fmt.Errorf("create packet ID: %w", err)
	}
	packet, err := build(hopLimit, id)
	if err != nil {
		return fmt.Errorf("build packet: %w", err)
	}
	connection, known := e.LinkFor(nextHop)
	if !known {
		return fmt.Errorf("%w: %s", ErrNoNeighborLink, formatID(nextHop))
	}
	frame, err := protocol.Encode(packet)
	if err != nil {
		return fmt.Errorf("encode packet: %w", err)
	}
	// The Engine mutex is not held across the transport call.
	return e.transport.Send(ctx, connection, frame)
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
