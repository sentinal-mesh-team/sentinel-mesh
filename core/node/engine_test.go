package node

import (
	"context"
	"errors"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/repository"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/transport"
)

// memoryTransport is test-only. It models ordered connection events and owned
// byte buffers, not Bluetooth or any production platform implementation.
type memoryTransport struct {
	mu       sync.Mutex
	events   chan transport.Event
	routes   map[transport.ConnectionID]memoryRoute
	started  bool
	sends    int
	gated    int
	sendErr  error
	stopErr  error
	sendGate <-chan struct{}
	startErr error
	stops    int
}

type memoryRoute struct {
	peer       *memoryTransport
	connection transport.ConnectionID
}

func newMemoryTransport() *memoryTransport {
	return &memoryTransport{routes: make(map[transport.ConnectionID]memoryRoute)}
}

func (m *memoryTransport) Start(context.Context) (<-chan transport.Event, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.startErr != nil {
		return nil, m.startErr
	}
	if m.started {
		return nil, errors.New("already started")
	}
	m.events = make(chan transport.Event, 32)
	m.started = true
	return m.events, nil
}

func (m *memoryTransport) Stop() error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.stops++
	m.started = false
	return m.stopErr
}

func (m *memoryTransport) Send(ctx context.Context, connection transport.ConnectionID, data []byte) error {
	m.mu.Lock()
	gate := m.sendGate
	if gate != nil {
		m.gated++ // The blocked ACK attempt stays observable for tests.
	}
	m.mu.Unlock()
	if gate != nil {
		select {
		case <-gate:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	m.mu.Lock()
	route, linked := m.routes[connection]
	if m.sendErr != nil {
		err := m.sendErr
		m.mu.Unlock()
		return err
	}
	if !m.started || !linked {
		m.mu.Unlock()
		return errors.New("connection unavailable")
	}
	m.sends++
	m.mu.Unlock()
	return route.peer.emit(ctx, transport.Event{
		Type: transport.Received, Connection: route.connection,
		Data: append([]byte(nil), data...),
	})
}

func (m *memoryTransport) emit(ctx context.Context, event transport.Event) error {
	m.mu.Lock()
	ch, started := m.events, m.started
	m.mu.Unlock()
	if !started {
		return errors.New("transport stopped")
	}
	select {
	case ch <- event:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	default:
		return errors.New("event queue full")
	}
}

func (m *memoryTransport) link(id transport.ConnectionID, peer *memoryTransport, peerID transport.ConnectionID) {
	m.mu.Lock()
	m.routes[id] = memoryRoute{peer: peer, connection: peerID}
	m.mu.Unlock()
}

func (m *memoryTransport) sendCount() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.sends
}

func (m *memoryTransport) gatedCount() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.gated
}

func testNode(t *testing.T, name string) (*Engine, *memoryTransport, repository.LocalProfile) {
	t.Helper()
	db, err := repository.Open(filepath.Join(t.TempDir(), "sentinel.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	profile, err := db.EnsureLocalProfile(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	profile, err = db.UpdateLocalName(context.Background(), name)
	if err != nil {
		t.Fatal(err)
	}
	link := newMemoryTransport()
	engine, err := New(db, db, link)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = engine.Stop() })
	return engine, link, profile
}

func waitFor(t *testing.T, condition func() bool) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if condition() {
			return
		}
		time.Sleep(time.Millisecond)
	}
	t.Fatal("condition not reached")
}

func TestTwoNodesExchangeHelloAndDisconnect(t *testing.T) {
	a, aLink, aProfile := testNode(t, "Узел А")
	b, bLink, bProfile := testNode(t, "Узел Б")
	if aProfile.ID == bProfile.ID {
		t.Fatal("independent profiles share a NodeID")
	}
	ctx := context.Background()
	if err := a.Start(ctx); err != nil {
		t.Fatal(err)
	}
	if err := b.Start(ctx); err != nil {
		t.Fatal(err)
	}
	aLink.link("a-b", bLink, "b-a")
	bLink.link("b-a", aLink, "a-b")
	gate := make(chan struct{})
	aLink.sendGate = gate
	bLink.sendGate = gate
	if err := aLink.emit(ctx, transport.Event{Type: transport.Connected, Connection: "a-b"}); err != nil {
		t.Fatal(err)
	}
	if err := bLink.emit(ctx, transport.Event{Type: transport.Connected, Connection: "b-a"}); err != nil {
		t.Fatal(err)
	}
	close(gate)
	waitFor(t, func() bool { return len(a.Neighbors()) == 1 && len(b.Neighbors()) == 1 })
	if got := a.Neighbors()[0]; got.NodeID != bProfile.ID || got.Name != bProfile.Name || got.Connection != "a-b" || got.LastSeen.IsZero() {
		t.Fatalf("A neighbour: %+v", got)
	}
	if got := b.Neighbors()[0]; got.NodeID != aProfile.ID || got.Name != aProfile.Name || got.Connection != "b-a" {
		t.Fatalf("B neighbour: %+v", got)
	}
	if err := aLink.emit(ctx, transport.Event{Type: transport.Connected, Connection: "a-b"}); err != nil {
		t.Fatal(err)
	}
	time.Sleep(10 * time.Millisecond)
	if aLink.sendCount() != 1 {
		t.Fatal("duplicate connect sent another HELLO")
	}
	for _, entry := range []struct {
		link *memoryTransport
		id   transport.ConnectionID
	}{{aLink, "a-b"}, {bLink, "b-a"}} {
		if err := entry.link.emit(ctx, transport.Event{Type: transport.Disconnected, Connection: entry.id}); err != nil {
			t.Fatal(err)
		}
	}
	waitFor(t, func() bool { return len(a.Neighbors()) == 0 && len(b.Neighbors()) == 0 })
	if err := aLink.emit(ctx, transport.Event{Type: transport.Connected, Connection: "a-b"}); err != nil {
		t.Fatal(err)
	}
	if err := bLink.emit(ctx, transport.Event{Type: transport.Connected, Connection: "b-a"}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool { return len(a.Neighbors()) == 1 && len(b.Neighbors()) == 1 })
	if aLink.sendCount() != 2 || bLink.sendCount() != 2 {
		t.Fatal("reconnect did not exchange HELLO")
	}
	if err := a.Stop(); err != nil {
		t.Fatal(err)
	}
	if err := b.Stop(); err != nil {
		t.Fatal(err)
	}
	if len(a.Neighbors()) != 0 || len(b.Neighbors()) != 0 {
		t.Fatal("stopped node still has neighbours")
	}
	if err := a.Stop(); err != nil {
		t.Fatal("second Stop should be harmless", err)
	}
}

func TestPendingLinkErrorsAndIdentityChange(t *testing.T) {
	engine, link, local := testNode(t, "Локальный")
	ctx := context.Background()
	if err := engine.Start(ctx); err != nil {
		t.Fatal(err)
	}
	if err := engine.Start(ctx); !errors.Is(err, ErrStarted) {
		t.Fatalf("second Start: %v", err)
	}
	sendError := errors.New("radio queue failed")
	link.mu.Lock()
	link.sendErr = sendError
	link.mu.Unlock()
	if err := link.emit(ctx, transport.Event{Type: transport.Connected, Connection: "link"}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool { return errors.Is(engine.LastError(), sendError) })
	if len(engine.Neighbors()) != 0 {
		t.Fatal("connection became neighbour without HELLO")
	}
	if err := link.emit(ctx, transport.Event{Type: transport.Received, Connection: "link", Data: []byte{0x0a, 0xff}}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool { return errors.Is(engine.LastError(), protocol.ErrMalformedWire) })
	peerID := identity.NodeID{9}
	hello := func(id identity.NodeID) []byte {
		frame, err := protocol.Encode(protocol.Packet{
			Version: protocol.Version, ID: protocol.PacketID{1}, Origin: id,
			Type: protocol.HelloType, HopLimit: 1, Hello: &protocol.Hello{Name: "Сосед"},
		})
		if err != nil {
			t.Fatal(err)
		}
		return frame
	}
	if err := link.emit(ctx, transport.Event{Type: transport.Received, Connection: "link", Data: hello(local.ID)}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool {
		return engine.LastError() != nil && engine.LastError().Error() == "peer claimed local NodeID"
	})
	if len(engine.Neighbors()) != 0 {
		t.Fatal("accepted self HELLO")
	}
	if err := link.emit(ctx, transport.Event{Type: transport.Received, Connection: "link", Data: hello(peerID)}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool { return len(engine.Neighbors()) == 1 })
	if engine.Neighbors()[0].NodeID != peerID {
		t.Fatal("bound wrong NodeID")
	}
	if err := link.emit(ctx, transport.Event{Type: transport.Received, Connection: "link", Data: hello(identity.NodeID{8})}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool {
		return engine.LastError() != nil && engine.LastError().Error() == "peer changed NodeID without disconnect"
	})
	if engine.Neighbors()[0].NodeID != peerID {
		t.Fatal("changed identity on active link")
	}
	asyncError := errors.New("asynchronous send failed")
	if err := link.emit(ctx, transport.Event{Type: transport.SendFailed, Connection: "link", Err: asyncError}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool { return errors.Is(engine.LastError(), asyncError) })
	if err := engine.Stop(); err != nil {
		t.Fatal(err)
	}
}

func TestStopUnblocksAndRejectsLateEvents(t *testing.T) {
	engine, link, _ := testNode(t, "Узел")
	if err := engine.Start(context.Background()); err != nil {
		t.Fatal(err)
	}
	stopped := make(chan error, 1)
	go func() { stopped <- engine.Stop() }()
	select {
	case err := <-stopped:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(time.Second):
		t.Fatal("Stop hung")
	}
	if err := link.emit(context.Background(), transport.Event{Type: transport.Connected, Connection: "late"}); err == nil {
		t.Fatal("stopped transport accepted late event")
	}
}

func TestStartFailureReleasesTransport(t *testing.T) {
	engine, link, _ := testNode(t, "Узел")
	want := errors.New("radio unavailable")
	link.startErr = want
	if err := engine.Start(context.Background()); !errors.Is(err, want) {
		t.Fatalf("Start error: %v", err)
	}
	if link.stops != 1 {
		t.Fatal("transport was not cleaned after failed Start")
	}
	if err := engine.Stop(); err != nil {
		t.Fatal("Stop after failed Start:", err)
	}
}

func TestTwoLinksForOneNodeStayDeduplicated(t *testing.T) {
	engine, link, _ := testNode(t, "Локальный")
	ctx := context.Background()
	if err := engine.Start(ctx); err != nil {
		t.Fatal(err)
	}
	link.mu.Lock()
	link.sendErr = errors.New("test link has no peer")
	link.mu.Unlock()
	remote := identity.NodeID{7}
	frame, err := protocol.Encode(protocol.Packet{
		Version: protocol.Version, ID: protocol.PacketID{1}, Origin: remote,
		Type: protocol.HelloType, HopLimit: 1, Hello: &protocol.Hello{Name: "Сосед"},
	})
	if err != nil {
		t.Fatal(err)
	}
	for _, id := range []transport.ConnectionID{"one", "two"} {
		if err := link.emit(ctx, transport.Event{Type: transport.Connected, Connection: id}); err != nil {
			t.Fatal(err)
		}
		if err := link.emit(ctx, transport.Event{Type: transport.Received, Connection: id, Data: frame}); err != nil {
			t.Fatal(err)
		}
	}
	waitFor(t, func() bool { return len(engine.Neighbors()) == 1 })
	if err := link.emit(ctx, transport.Event{Type: transport.Disconnected, Connection: "one"}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool {
		neighbors := engine.Neighbors()
		return len(neighbors) == 1 && neighbors[0].Connection == "two"
	})
	if err := link.emit(ctx, transport.Event{Type: transport.Disconnected, Connection: "two"}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool { return len(engine.Neighbors()) == 0 })
}
