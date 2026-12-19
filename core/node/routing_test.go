package node

import (
	"context"
	"errors"
	"path/filepath"
	"strings"
	"testing"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/repository"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/transport"
)

// routeHopLimit is the explicit initial hop budget of the A↔C stand routes:
// one hop for A→B plus one for the B→C relay.
const routeHopLimit = 2

// relayNode opens one real temporary SQLite repository with a valid profile.
func relayNode(t *testing.T, name string) (*repository.Database, repository.LocalProfile) {
	t.Helper()
	db, err := repository.Open(filepath.Join(t.TempDir(), name+".db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	profile, err := db.EnsureLocalProfile(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.UpdateLocalName(context.Background(), name); err != nil {
		t.Fatal(err)
	}
	return db, profile
}

// relayStand wires three real-profile engines over the existing
// memoryTransport: only A↔B and B↔C are physically connected, A and C become
// peers exclusively through the explicit static routes of the stand.
type relayStand struct {
	aDB, bDB, cDB                *repository.Database
	aEngine, bEngine, cEngine    *Engine
	aLink, bLink, cLink          *recordingTransport
	aProfile, bProfile, cProfile repository.LocalProfile
}

func newRelayStand(
	t *testing.T, aHopLimit, cHopLimit uint32, cStore MessageStore,
) *relayStand {
	t.Helper()
	stand := &relayStand{}
	stand.aDB, stand.aProfile = relayNode(t, "Узел А")
	stand.bDB, stand.bProfile = relayNode(t, "Узел Б")
	stand.cDB, stand.cProfile = relayNode(t, "Узел В")
	if cStore == nil {
		cStore = stand.cDB
	}
	stand.aLink = &recordingTransport{memoryTransport: newMemoryTransport()}
	stand.bLink = &recordingTransport{memoryTransport: newMemoryTransport()}
	stand.cLink = &recordingTransport{memoryTransport: newMemoryTransport()}
	aRoutes := map[identity.NodeID]Route{
		stand.cProfile.ID: {NextHop: stand.bProfile.ID, HopLimit: aHopLimit},
	}
	// The relay resolves its own neighbours; the entries keep the trust rule
	// for foreign authors intact and carry no extra budget of their own.
	bRoutes := map[identity.NodeID]Route{
		stand.aProfile.ID: {NextHop: stand.aProfile.ID, HopLimit: 1},
		stand.cProfile.ID: {NextHop: stand.cProfile.ID, HopLimit: 1},
	}
	cRoutes := map[identity.NodeID]Route{
		stand.aProfile.ID: {NextHop: stand.bProfile.ID, HopLimit: cHopLimit},
	}
	nodes := []struct {
		routes map[identity.NodeID]Route
		link   *recordingTransport
		db     *repository.Database
		store  MessageStore
		engine **Engine
	}{
		{aRoutes, stand.aLink, stand.aDB, stand.aDB, &stand.aEngine},
		{bRoutes, stand.bLink, stand.bDB, stand.bDB, &stand.bEngine},
		{cRoutes, stand.cLink, stand.cDB, cStore, &stand.cEngine},
	}
	ctx := context.Background()
	for _, node := range nodes {
		engine, err := NewWithRoutes(node.db, node.store, node.link, node.routes)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _ = engine.Stop() })
		*node.engine = engine
		if err := engine.Start(ctx); err != nil {
			t.Fatal(err)
		}
	}
	stand.aLink.link("a-b", stand.bLink.memoryTransport, "b-a")
	stand.bLink.link("b-a", stand.aLink.memoryTransport, "a-b")
	stand.bLink.link("b-c", stand.cLink.memoryTransport, "c-b")
	stand.cLink.link("c-b", stand.bLink.memoryTransport, "b-c")
	connects := []struct {
		link *recordingTransport
		id   transport.ConnectionID
	}{{stand.aLink, "a-b"}, {stand.bLink, "b-a"}, {stand.bLink, "b-c"}, {stand.cLink, "c-b"}}
	for _, connect := range connects {
		if err := connect.link.emit(ctx, transport.Event{Type: transport.Connected, Connection: connect.id}); err != nil {
			t.Fatal(err)
		}
	}
	waitFor(t, func() bool {
		return len(stand.aEngine.Neighbors()) == 1 &&
			len(stand.bEngine.Neighbors()) == 2 &&
			len(stand.cEngine.Neighbors()) == 1
	})
	if _, known := stand.aEngine.LinkFor(stand.cProfile.ID); known {
		t.Fatal("A must not see C as a direct neighbour")
	}
	if _, known := stand.cEngine.LinkFor(stand.aProfile.ID); known {
		t.Fatal("C must not see A as a direct neighbour")
	}
	return stand
}

func (s *relayStand) storeOutgoing(t *testing.T, text string) repository.ChatMessage {
	t.Helper()
	messageID, err := repository.NewChatMessageID()
	if err != nil {
		t.Fatal(err)
	}
	now := repository.NowUnixMS()
	stored, err := s.aDB.StoreOutgoingChat(context.Background(), repository.ChatMessage{
		OriginID: s.aProfile.ID, DestinationID: s.cProfile.ID, MessageID: messageID,
		Text: text, CreatedAtUnixMS: now, StoredAtUnixMS: now,
		LastAttemptAtUnixMS: now, Direction: repository.ChatOutgoing,
		Status: repository.ChatStatusPending,
	})
	if err != nil {
		t.Fatal(err)
	}
	return stored
}

func (s *relayStand) cIncoming(t *testing.T, messageID protocol.MessageID) int {
	t.Helper()
	page, _, err := s.cDB.PageChatMessages(context.Background(), s.aProfile.ID, 0, 50)
	if err != nil {
		t.Fatal(err)
	}
	count := 0
	for _, row := range page {
		if protocol.MessageID(row.MessageID) == messageID {
			count++
		}
	}
	return count
}

func (s *relayStand) bHistoryEmpty(t *testing.T) {
	t.Helper()
	for _, peer := range []identity.NodeID{s.aProfile.ID, s.cProfile.ID} {
		page, _, err := s.bDB.PageChatMessages(context.Background(), peer, 0, 50)
		if err != nil || len(page) != 0 {
			t.Fatalf("transit engine stored history for %s: %+v %v", peer, page, err)
		}
	}
}

func TestThreeNodeRelayDeliversWithEndToEndAck(t *testing.T) {
	stand := newRelayStand(t, routeHopLimit, routeHopLimit, nil)
	ctx := context.Background()

	// The held barrier at C keeps its ACK from leaving C: B has already
	// relayed the DATA without storing it, C has committed the incoming row
	// while A still waits for the confirmation of the final author.
	ackGate := holdSends(t, stand.cLink.memoryTransport)
	first := stand.storeOutgoing(t, "привет через Б")
	if err := stand.aEngine.SendChat(ctx, first); err != nil {
		t.Fatalf("SendChat: %v", err)
	}
	waitFor(t, func() bool { return stand.cIncoming(t, first.MessageID) == 1 })
	stand.bHistoryEmpty(t)

	aData := stand.aLink.dataPackets(t)
	bData := stand.bLink.dataPackets(t)
	if len(aData) != 1 || len(bData) != 1 {
		t.Fatalf("recorded DATA: %d on A, %d on B", len(aData), len(bData))
	}
	if aData[0].HopLimit != routeHopLimit {
		t.Fatalf("A created DATA with hop limit %d", aData[0].HopLimit)
	}
	if bData[0].HopLimit != routeHopLimit-1 {
		t.Fatalf("B relayed DATA with hop limit %d", bData[0].HopLimit)
	}
	if bData[0].ID != aData[0].ID || bData[0].Origin != stand.aProfile.ID ||
		bData[0].Destination != stand.cProfile.ID ||
		bData[0].Data.MessageID != aData[0].Data.MessageID ||
		bData[0].Data.Text != first.Text {
		t.Fatalf("B changed the relayed packet: %+v vs %+v", bData[0], aData[0])
	}
	if row, err := stand.aDB.ChatMessageBySeq(first.Seq); err != nil ||
		row.Status != repository.ChatStatusPending {
		t.Fatalf("A before the end ACK: %+v %v", row, err)
	}

	close(ackGate)
	waitFor(t, func() bool {
		reread, err := stand.aDB.ChatMessageBySeq(first.Seq)
		return err == nil && reread.Status == repository.ChatStatusDelivered
	})
	stand.bHistoryEmpty(t)

	// The ACK trace mirrors the DATA path: C confirms as the final author
	// with its own hop budget, B relays it without an ACK of its own.
	cAcks := stand.cLink.ackPackets(t)
	bAcks := stand.bLink.ackPackets(t)
	if len(cAcks) != 1 || len(bAcks) != 1 {
		t.Fatalf("recorded ACKs: %d on C, %d on B", len(cAcks), len(bAcks))
	}
	if cAcks[0].Origin != stand.cProfile.ID || cAcks[0].Destination != stand.aProfile.ID ||
		cAcks[0].HopLimit != routeHopLimit ||
		cAcks[0].Ack.MessageID != (protocol.MessageID)(first.MessageID) {
		t.Fatalf("C ACK header: %+v", cAcks[0])
	}
	if bAcks[0].HopLimit != routeHopLimit-1 || bAcks[0].ID != cAcks[0].ID {
		t.Fatalf("B relayed ACK: %+v vs %+v", bAcks[0], cAcks[0])
	}

	// Repeated deliveries keep exactly one row at C: the same message
	// identity with a fresh packet ID, then the original frame again.
	retryGate := holdSends(t, stand.cLink.memoryTransport)
	gatedBaseline := stand.cLink.gatedCount()
	second := stand.storeOutgoing(t, "повтор через транзит")
	if err := stand.aEngine.SendChat(ctx, second); err != nil {
		t.Fatalf("retry SendChat: %v", err)
	}
	waitFor(t, func() bool { return stand.cIncoming(t, second.MessageID) == 1 })
	if err := stand.aEngine.SendChat(ctx, second); err != nil {
		t.Fatalf("manual retry: %v", err)
	}
	waitFor(t, func() bool { return len(stand.bLink.dataPackets(t)) == 3 })
	bSecond := stand.bLink.dataPackets(t)
	if bSecond[1].Data.MessageID != (protocol.MessageID)(second.MessageID) ||
		bSecond[2].Data.MessageID != (protocol.MessageID)(second.MessageID) {
		t.Fatal("retry lost the message identity")
	}
	if bSecond[1].ID == bSecond[2].ID {
		t.Fatal("retry reused the packet ID")
	}
	original := stand.aLink.dataFrame(t, second.MessageID)
	if err := stand.aLink.Send(ctx, "a-b", original); err != nil {
		t.Fatal(err)
	}
	close(retryGate)
	// Three delivered DATA frames mean three ACK attempts by C; the repeated
	// confirmations are idempotent and the peer keeps a single row.
	waitFor(t, func() bool { return stand.cLink.gatedCount() == gatedBaseline+3 })
	waitFor(t, func() bool {
		reread, err := stand.aDB.ChatMessageBySeq(second.Seq)
		return err == nil && reread.Status == repository.ChatStatusDelivered
	})
	if count := stand.cIncoming(t, second.MessageID); count != 1 {
		t.Fatalf("repeats produced %d rows at C", count)
	}
	stand.bHistoryEmpty(t)
}

func TestHopLimitExhaustedDataStopsAtRelay(t *testing.T) {
	stand := newRelayStand(t, 1, routeHopLimit, nil)
	first := stand.storeOutgoing(t, "не дойдёт")
	if err := stand.aEngine.SendChat(context.Background(), first); err != nil {
		t.Fatalf("SendChat: %v", err)
	}
	waitFor(t, func() bool {
		return errors.Is(stand.bEngine.LastError(), ErrHopLimitExhausted)
	})
	if count := stand.cIncoming(t, first.MessageID); count != 0 {
		t.Fatalf("C stored an exhausted packet: %d rows", count)
	}
	stand.bHistoryEmpty(t)
	if row, err := stand.aDB.ChatMessageBySeq(first.Seq); err != nil ||
		row.Status != repository.ChatStatusPending {
		t.Fatalf("A status: %+v %v", row, err)
	}
}

func TestHopLimitExhaustedAckStopsAtRelay(t *testing.T) {
	stand := newRelayStand(t, routeHopLimit, 1, nil)
	first := stand.storeOutgoing(t, "ack не вернётся")
	if err := stand.aEngine.SendChat(context.Background(), first); err != nil {
		t.Fatalf("SendChat: %v", err)
	}
	waitFor(t, func() bool { return stand.cIncoming(t, first.MessageID) == 1 })
	waitFor(t, func() bool {
		return errors.Is(stand.bEngine.LastError(), ErrHopLimitExhausted)
	})
	if row, err := stand.aDB.ChatMessageBySeq(first.Seq); err != nil ||
		row.Status != repository.ChatStatusPending {
		t.Fatalf("A stays unconfirmed: %+v %v", row, err)
	}
	if count := stand.cIncoming(t, first.MessageID); count != 1 {
		t.Fatalf("C rows: %d", count)
	}
	stand.bHistoryEmpty(t)
}

// A routed final node accepts an addressed packet with whatever positive hop
// budget remains on arrival, and answers with its own route budget; the
// strict hop-1 rule stays a property of direct chat only.
func TestRelayAcceptsRemainingHopBudgetAtFinalNode(t *testing.T) {
	for _, tc := range []struct {
		name             string
		aBudget, cBudget uint32
		dataAtC, ackAtA  uint32
	}{
		{"initial budget of three", 3, 3, 2, 2},
		{"mixed budgets", 2, 3, 1, 2},
	} {
		t.Run(tc.name, func(t *testing.T) {
			stand := newRelayStand(t, tc.aBudget, tc.cBudget, nil)
			first := stand.storeOutgoing(t, "запас переходов")
			if err := stand.aEngine.SendChat(context.Background(), first); err != nil {
				t.Fatalf("SendChat: %v", err)
			}
			waitFor(t, func() bool { return stand.cIncoming(t, first.MessageID) == 1 })
			bData := stand.bLink.dataPackets(t)
			if len(bData) != 1 || bData[0].HopLimit != tc.dataAtC {
				t.Fatalf("B relayed DATA with hop limit %d, want %d",
					bData[0].HopLimit, tc.dataAtC)
			}
			waitFor(t, func() bool {
				reread, err := stand.aDB.ChatMessageBySeq(first.Seq)
				return err == nil && reread.Status == repository.ChatStatusDelivered
			})
			bAcks := stand.bLink.ackPackets(t)
			if len(bAcks) != 1 || bAcks[0].HopLimit != tc.ackAtA {
				t.Fatalf("B relayed ACK with hop limit %d, want %d",
					bAcks[0].HopLimit, tc.ackAtA)
			}
			if count := stand.cIncoming(t, first.MessageID); count != 1 {
				t.Fatalf("C rows: %d", count)
			}
			stand.bHistoryEmpty(t)
		})
	}
}

func TestRoutingRejectsUnknownDestinationAndForeignOrigin(t *testing.T) {
	stand := newRelayStand(t, routeHopLimit, routeHopLimit, nil)
	ctx := context.Background()
	newPacket := func(origin, destination identity.NodeID) []byte {
		t.Helper()
		id, err := protocol.NewPacketID()
		if err != nil {
			t.Fatal(err)
		}
		frame, err := protocol.Encode(protocol.Packet{
			Version: protocol.Version, ID: id, Origin: origin,
			Destination: destination, Type: protocol.DataType, HopLimit: routeHopLimit,
			Data: &protocol.Data{
				MessageID:       protocol.MessageID{9},
				CreatedAtUnixMS: repository.NowUnixMS(), Text: "транзит",
			},
		})
		if err != nil {
			t.Fatal(err)
		}
		return frame
	}

	// A destination without a table entry is not relayed.
	if err := stand.aLink.Send(ctx, "a-b",
		newPacket(stand.aProfile.ID, identity.NodeID{99})); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool {
		return errors.Is(stand.bEngine.LastError(), ErrNoRoute)
	})

	// A foreign author needs a static route through the sending peer.
	foreign := identity.NodeID{77}
	if err := stand.aLink.Send(ctx, "a-b",
		newPacket(foreign, stand.cProfile.ID)); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool {
		last := stand.bEngine.LastError()
		return errors.Is(last, ErrUnknownLink) &&
			strings.Contains(last.Error(), "not the link peer")
	})

	// A packet on an unidentified link stays rejected before HELLO.
	if err := stand.bLink.emit(ctx, transport.Event{
		Type: transport.Received, Connection: "b-x",
		Data: newPacket(stand.aProfile.ID, stand.cProfile.ID),
	}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool {
		last := stand.bEngine.LastError()
		return errors.Is(last, ErrUnknownLink) &&
			strings.Contains(last.Error(), "b-x")
	})

	// A routed relay without a live link to the next hop fails honestly.
	if err := stand.bLink.emit(ctx, transport.Event{
		Type: transport.Disconnected, Connection: "b-c",
	}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool { return len(stand.bEngine.Neighbors()) == 1 })
	first := stand.storeOutgoing(t, "нет линка дальше")
	if err := stand.aEngine.SendChat(ctx, first); err != nil {
		t.Fatalf("SendChat: %v", err)
	}
	waitFor(t, func() bool {
		last := stand.bEngine.LastError()
		return errors.Is(last, ErrNoNeighborLink) &&
			strings.Contains(last.Error(), "next hop")
	})
	if count := stand.cIncoming(t, first.MessageID); count != 0 {
		t.Fatalf("C stored without a link: %d rows", count)
	}
}

func TestForwardSendFailureStaysWithoutAck(t *testing.T) {
	stand := newRelayStand(t, routeHopLimit, routeHopLimit, nil)
	sendError := errors.New("radio queue failed")
	stand.bLink.mu.Lock()
	stand.bLink.sendErr = sendError
	stand.bLink.mu.Unlock()
	first := stand.storeOutgoing(t, "транспорт не принял")
	if err := stand.aEngine.SendChat(context.Background(), first); err != nil {
		t.Fatalf("SendChat: %v", err)
	}
	waitFor(t, func() bool {
		return errors.Is(stand.bEngine.LastError(), sendError)
	})
	if count := stand.cIncoming(t, first.MessageID); count != 0 {
		t.Fatalf("C stored a failed relay: %d rows", count)
	}
	if row, err := stand.aDB.ChatMessageBySeq(first.Seq); err != nil ||
		row.Status != repository.ChatStatusPending {
		t.Fatalf("A status: %+v %v", row, err)
	}
}

func TestRelayStorageFailureSuppressesAck(t *testing.T) {
	saveError := errors.New("disk full")
	stand := newRelayStand(t, routeHopLimit, routeHopLimit, &fakeStore{saveErr: saveError})
	first := stand.storeOutgoing(t, "не сохранится у В")
	if err := stand.aEngine.SendChat(context.Background(), first); err != nil {
		t.Fatalf("SendChat: %v", err)
	}
	waitFor(t, func() bool {
		return errors.Is(stand.cEngine.LastError(), saveError)
	})
	// The failed storage already ended the event handling: no ACK attempt
	// was made beyond the initial HELLO.
	if sends := stand.cLink.sendCount(); sends != 1 {
		t.Fatalf("C sent %d frames despite the storage failure", sends)
	}
	if row, err := stand.aDB.ChatMessageBySeq(first.Seq); err != nil ||
		row.Status != repository.ChatStatusPending {
		t.Fatalf("A status: %+v %v", row, err)
	}
}

func TestNewWithRoutesValidatesAndCopiesTable(t *testing.T) {
	db, err := repository.Open(filepath.Join(t.TempDir(), "routes.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	link := newMemoryTransport()
	if _, err := NewWithRoutes(db, db, link, map[identity.NodeID]Route{
		identity.NodeID{}: {NextHop: identity.NodeID{1}, HopLimit: 1},
	}); err == nil {
		t.Fatal("zero destination accepted")
	}
	if _, err := NewWithRoutes(db, db, link, map[identity.NodeID]Route{
		identity.NodeID{1}: {NextHop: identity.NodeID{}, HopLimit: 1},
	}); err == nil {
		t.Fatal("zero next hop accepted")
	}
	if _, err := NewWithRoutes(db, db, link, map[identity.NodeID]Route{
		identity.NodeID{1}: {NextHop: identity.NodeID{2}, HopLimit: 0},
	}); err == nil {
		t.Fatal("zero hop limit accepted")
	}
	if _, err := NewWithRoutes(db, db, link, map[identity.NodeID]Route{
		identity.NodeID{1}: {NextHop: identity.NodeID{2}, HopLimit: protocol.MaxHopLimit + 1},
	}); err == nil {
		t.Fatal("oversized hop limit accepted")
	}
	routes := map[identity.NodeID]Route{
		identity.NodeID{1}: {NextHop: identity.NodeID{2}, HopLimit: 3},
	}
	engine, err := NewWithRoutes(db, db, link, routes)
	if err != nil {
		t.Fatal(err)
	}
	routes[identity.NodeID{1}] = Route{NextHop: identity.NodeID{9}, HopLimit: 9}
	delete(routes, identity.NodeID{1})
	nextHop, hopLimit := resolveRoute(engine.routes, identity.NodeID{1})
	if nextHop != (identity.NodeID{2}) || hopLimit != 3 {
		t.Fatalf("table copy leaked caller edits: %s %d", nextHop, hopLimit)
	}
	// Without an entry the direct-chat behaviour stays in force.
	nextHop, hopLimit = resolveRoute(engine.routes, identity.NodeID{7})
	if nextHop != (identity.NodeID{7}) || hopLimit != 1 {
		t.Fatalf("fallback route: %s %d", nextHop, hopLimit)
	}
}
