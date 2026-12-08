// Package node manages directly connected, HELLO-identified neighbours.
// Message delivery, routing and topology propagation are intentionally absent.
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
	transport transport.Transport

	lifecycle sync.Mutex
	mu        sync.RWMutex
	profile   repository.LocalProfile
	links     map[transport.ConnectionID]linkState
	lastError error
	cancel    context.CancelFunc
	done      chan struct{}
}

func New(source ProfileSource, link transport.Transport) (*Engine, error) {
	if source == nil || link == nil {
		return nil, errors.New("profile source and transport are required")
	}
	return &Engine{source: source, transport: link}, nil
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
		e.received(event.Connection, event.Data)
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

func (e *Engine) received(connection transport.ConnectionID, frame []byte) {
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
	if packet.Type != protocol.HelloType {
		if !link.id.Valid() {
			e.record(fmt.Errorf("%w: packet before HELLO", ErrUnknownLink))
		}
		return // DATA, ACK and TOPOLOGY handling begins in later milestones.
	}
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
