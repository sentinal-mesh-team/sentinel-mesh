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

// fakeStore records chat persistence as seen by the event loop.
type fakeStore struct {
	mu         sync.Mutex
	incoming   []repository.ChatMessage
	duplicates int
	saveErr    error
	delivered  []protocol.MessageID
	markErr    error
	markResult bool
}

func (f *fakeStore) SaveIncomingChat(
	_ context.Context, message repository.ChatMessage,
) (repository.ChatMessage, bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.saveErr != nil {
		return repository.ChatMessage{}, false, f.saveErr
	}
	for _, previous := range f.incoming {
		if previous.MessageID == message.MessageID {
			f.duplicates++
			return previous, true, nil
		}
	}
	f.incoming = append(f.incoming, message)
	return message, false, nil
}

func (f *fakeStore) MarkChatDelivered(
	_ context.Context, _ identity.NodeID, messageID protocol.MessageID,
) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.markErr != nil {
		return false, f.markErr
	}
	f.delivered = append(f.delivered, messageID)
	return f.markResult, nil
}

func (f *fakeStore) deliveredSnapshot() []protocol.MessageID {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]protocol.MessageID(nil), f.delivered...)
}

func (f *fakeStore) incomingSnapshot() []repository.ChatMessage {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]repository.ChatMessage(nil), f.incoming...)
}

func dataPacket(t *testing.T, origin, destination identity.NodeID, messageID byte, text string) []byte {
	t.Helper()
	id, err := protocol.NewPacketID()
	if err != nil {
		t.Fatal(err)
	}
	frame, err := protocol.Encode(protocol.Packet{
		Version: protocol.Version, ID: id, Origin: origin, Destination: destination,
		Type: protocol.DataType, HopLimit: 1,
		Data: &protocol.Data{
			MessageID:       protocol.MessageID{messageID},
			CreatedAtUnixMS: time.Now().UnixMilli(), Text: text,
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	return frame
}

func ackPacket(t *testing.T, origin, destination identity.NodeID, messageID byte) []byte {
	t.Helper()
	id, err := protocol.NewPacketID()
	if err != nil {
		t.Fatal(err)
	}
	frame, err := protocol.Encode(protocol.Packet{
		Version: protocol.Version, ID: id, Origin: origin, Destination: destination,
		Type: protocol.AckType, HopLimit: 1,
		Ack: &protocol.Ack{MessageID: protocol.MessageID{messageID}},
	})
	if err != nil {
		t.Fatal(err)
	}
	return frame
}

// startedEngine runs a real-profile engine with the given chat store and
// returns it, its transport handle and the local NodeID.
func startedEngine(
	t *testing.T, name string, store MessageStore,
) (*Engine, *memoryTransport, identity.NodeID) {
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
	link := newMemoryTransport()
	engine, err := New(db, store, link)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = engine.Stop() })
	if err := engine.Start(context.Background()); err != nil {
		t.Fatal(err)
	}
	return engine, link, profile.ID
}

func identifyPeer(
	t *testing.T, link *memoryTransport, peerID identity.NodeID,
) *memoryTransport {
	t.Helper()
	ctx := context.Background()
	peer := newMemoryTransport()
	if _, err := peer.Start(ctx); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = peer.Stop() })
	link.link("link", peer, "peer-in")
	peer.link("peer-in", link, "link")
	if err := link.emit(ctx, transport.Event{
		Type: transport.Connected, Connection: "link",
	}); err != nil {
		t.Fatal(err)
	}
	hello, err := protocol.Encode(protocol.Packet{
		Version: protocol.Version, ID: protocol.PacketID{1}, Origin: peerID,
		Type: protocol.HelloType, HopLimit: 1, Hello: &protocol.Hello{Name: "Сосед"},
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := link.emit(ctx, transport.Event{
		Type: transport.Received, Connection: "link", Data: hello,
	}); err != nil {
		t.Fatal(err)
	}
	return peer
}

// recordingTransport records the frames the Engine hands to the transport
// (with their connection) so relay traces and retries can be verified: a
// fresh packet ID with the same message identity, hop budgets, headers.
type recordingTransport struct {
	*memoryTransport

	mu     sync.Mutex
	frames []recordedFrame
}

type recordedFrame struct {
	connection transport.ConnectionID
	data       []byte
}

func (r *recordingTransport) Send(
	ctx context.Context, connection transport.ConnectionID, data []byte,
) error {
	r.mu.Lock()
	r.frames = append(r.frames, recordedFrame{
		connection: connection, data: append([]byte(nil), data...),
	})
	r.mu.Unlock()
	return r.memoryTransport.Send(ctx, connection, data)
}

func (r *recordingTransport) recordedPackets(
	t *testing.T, kind protocol.Type,
) []protocol.Packet {
	t.Helper()
	r.mu.Lock()
	defer r.mu.Unlock()
	var packets []protocol.Packet
	for _, frame := range r.frames {
		packet, err := protocol.Decode(frame.data)
		if err != nil {
			t.Fatalf("decode recorded frame: %v", err)
		}
		if packet.Type == kind {
			packets = append(packets, packet)
		}
	}
	return packets
}

func (r *recordingTransport) dataPackets(t *testing.T) []protocol.Packet {
	return r.recordedPackets(t, protocol.DataType)
}

func (r *recordingTransport) ackPackets(t *testing.T) []protocol.Packet {
	return r.recordedPackets(t, protocol.AckType)
}

func (r *recordingTransport) dataFrame(
	t *testing.T, messageID protocol.MessageID,
) []byte {
	t.Helper()
	r.mu.Lock()
	defer r.mu.Unlock()
	for i := len(r.frames) - 1; i >= 0; i-- {
		packet, err := protocol.Decode(r.frames[i].data)
		if err != nil {
			t.Fatalf("decode recorded frame: %v", err)
		}
		if packet.Type == protocol.DataType && packet.Data.MessageID == messageID {
			return append([]byte(nil), r.frames[i].data...)
		}
	}
	t.Fatalf("no recorded DATA frame for %x", messageID)
	return nil
}

func holdSends(t *testing.T, link *memoryTransport) chan struct{} {
	t.Helper()
	gate := make(chan struct{})
	link.mu.Lock()
	link.sendGate = gate
	link.mu.Unlock()
	return gate
}

func TestIncomingDataStoredBeforeAckAndDuplicateReAcked(t *testing.T) {
	store := &fakeStore{}
	engine, link, localID := startedEngine(t, "Получатель", store)
	peerID := identity.NodeID{42}
	identifyPeer(t, link, peerID)
	waitFor(t, func() bool { return len(engine.Neighbors()) == 1 })

	frame := dataPacket(t, peerID, localID, 5, "привет от соседа")
	if err := link.emit(context.Background(), transport.Event{
		Type: transport.Received, Connection: "link", Data: frame,
	}); err != nil {
		t.Fatal(err)
	}
	// HELLO and one ACK: the ACK went out only after the synchronous store
	// inside the same event handling.
	waitFor(t, func() bool { return link.sendCount() == 2 })
	if rows := len(store.incomingSnapshot()); rows != 1 {
		t.Fatalf("stored %d incoming messages", rows)
	}

	// A repeated DATA adds no row and answers with the same ACK again.
	if err := link.emit(context.Background(), transport.Event{
		Type: transport.Received, Connection: "link", Data: frame,
	}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool { return link.sendCount() == 3 })
	store.mu.Lock()
	defer store.mu.Unlock()
	if len(store.incoming) != 1 || store.duplicates != 1 {
		t.Fatalf("duplicate handling: %d rows, %d duplicates",
			len(store.incoming), store.duplicates)
	}
}

func TestStorageFailureSuppressesAck(t *testing.T) {
	store := &fakeStore{saveErr: errors.New("disk full")}
	engine, link, localID := startedEngine(t, "Получатель", store)
	peerID := identity.NodeID{43}
	identifyPeer(t, link, peerID)
	waitFor(t, func() bool { return len(engine.Neighbors()) == 1 })
	baseline := link.sendCount()
	if err := link.emit(context.Background(), transport.Event{
		Type: transport.Received, Connection: "link",
		Data: dataPacket(t, peerID, localID, 6, "не сохранится"),
	}); err != nil {
		t.Fatal(err)
	}
	time.Sleep(20 * time.Millisecond)
	if link.sendCount() != baseline {
		t.Fatal("ACK was sent although the storage failed")
	}
	if engine.LastError() == nil || !errors.Is(engine.LastError(), store.saveErr) {
		t.Fatalf("storage failure left no diagnostic: %v", engine.LastError())
	}
}

func TestForeignAndMalformedDataRejected(t *testing.T) {
	store := &fakeStore{}
	engine, link, localID := startedEngine(t, "Локальный", store)
	peerID := identity.NodeID{44}
	identifyPeer(t, link, peerID)
	waitFor(t, func() bool { return len(engine.Neighbors()) == 1 })
	baseline := link.sendCount()

	// DATA for another destination is not stored and not acknowledged.
	if err := link.emit(context.Background(), transport.Event{
		Type: transport.Received, Connection: "link",
		Data: dataPacket(t, peerID, identity.NodeID{99}, 7, "не мой"),
	}); err != nil {
		t.Fatal(err)
	}
	// A DATA from a sender that is not the link peer is rejected.
	if err := link.emit(context.Background(), transport.Event{
		Type: transport.Received, Connection: "link",
		Data: dataPacket(t, identity.NodeID{98}, localID, 8, "самозванец"),
	}); err != nil {
		t.Fatal(err)
	}
	// DATA before HELLO on a fresh link is rejected.
	if err := link.emit(context.Background(), transport.Event{
		Type: transport.Received, Connection: "other",
		Data: dataPacket(t, peerID, localID, 9, "без приветствия"),
	}); err != nil {
		t.Fatal(err)
	}
	time.Sleep(20 * time.Millisecond)
	if rows := len(store.incomingSnapshot()); rows != 0 {
		t.Fatalf("rejected DATA was stored: %d rows", rows)
	}
	if link.sendCount() != baseline {
		t.Fatal("a rejected DATA produced an ACK")
	}
}

func TestForeignAckDoesNotConfirm(t *testing.T) {
	store := &fakeStore{}
	engine, link, localID := startedEngine(t, "Отправитель", store)
	peerID := identity.NodeID{45}
	identifyPeer(t, link, peerID)
	waitFor(t, func() bool { return len(engine.Neighbors()) == 1 })
	if err := link.emit(context.Background(), transport.Event{
		Type: transport.Received, Connection: "link",
		Data: ackPacket(t, peerID, localID, 77),
	}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool { return len(store.deliveredSnapshot()) == 1 })
	if engine.LastError() == nil {
		t.Fatal("a foreign ACK left no diagnostic")
	}
}

func TestChatLoopWithRealRepositories(t *testing.T) {
	// Both sides use real SQLite repositories; the outgoing path goes
	// through Engine.SendChat exactly as the C bridge calls it:
	// store outgoing → DATA → peer stores → ACK → delivered.
	aDB, err := repository.Open(filepath.Join(t.TempDir(), "a.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = aDB.Close() })
	bDB, err := repository.Open(filepath.Join(t.TempDir(), "b.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = bDB.Close() })
	aProfile, err := aDB.EnsureLocalProfile(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	bProfile, err := bDB.EnsureLocalProfile(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if _, err := bDB.UpdateLocalName(context.Background(), "Получатель"); err != nil {
		t.Fatal(err)
	}
	aLink := &recordingTransport{memoryTransport: newMemoryTransport()}
	bLink := newMemoryTransport()
	aEngine, err := New(aDB, aDB, aLink)
	if err != nil {
		t.Fatal(err)
	}
	bEngine, err := New(bDB, bDB, bLink)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = aEngine.Stop(); _ = bEngine.Stop() })
	ctx := context.Background()
	if err := aEngine.Start(ctx); err != nil {
		t.Fatal(err)
	}
	if err := bEngine.Start(ctx); err != nil {
		t.Fatal(err)
	}
	aLink.link("a-b", bLink, "b-a")
	bLink.link("b-a", aLink.memoryTransport, "a-b")
	if err := aLink.emit(ctx, transport.Event{Type: transport.Connected, Connection: "a-b"}); err != nil {
		t.Fatal(err)
	}
	if err := bLink.emit(ctx, transport.Event{Type: transport.Connected, Connection: "b-a"}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool { return len(aEngine.Neighbors()) == 1 && len(bEngine.Neighbors()) == 1 })

	connection, known := aEngine.LinkFor(bProfile.ID)
	if !known || connection != "a-b" {
		t.Fatalf("LinkFor: %q %v", connection, known)
	}
	if _, known := aEngine.LinkFor(aProfile.ID); known {
		t.Fatal("LinkFor returned the local node")
	}

	storeOutgoing := func(text string) repository.ChatMessage {
		t.Helper()
		messageID, err := repository.NewChatMessageID()
		if err != nil {
			t.Fatal(err)
		}
		now := time.Now().UnixMilli()
		stored, err := aDB.StoreOutgoingChat(ctx, repository.ChatMessage{
			OriginID: aProfile.ID, DestinationID: bProfile.ID, MessageID: messageID,
			Text: text, CreatedAtUnixMS: now, StoredAtUnixMS: now,
			LastAttemptAtUnixMS: now, Direction: repository.ChatOutgoing,
			Status: repository.ChatStatusPending,
		})
		if err != nil {
			t.Fatal(err)
		}
		return stored
	}
	bIncoming := func(messageID protocol.MessageID) int {
		t.Helper()
		page, _, err := bDB.PageChatMessages(ctx, aProfile.ID, 0, 50)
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

	// The held barrier keeps B's ACK from reaching A: the peer commits the
	// incoming row while the sender still waits for the confirmation.
	ackGate := holdSends(t, bLink)
	first := storeOutgoing("сообщение через реальную пару БД")
	if err := aEngine.SendChat(ctx, first); err != nil {
		t.Fatalf("SendChat: %v", err)
	}
	waitFor(t, func() bool { return bIncoming(first.MessageID) == 1 })
	if row, err := aDB.ChatMessageBySeq(first.Seq); err != nil ||
		row.Status != repository.ChatStatusPending {
		t.Fatalf("status before the ACK: %+v %v", row, err)
	}
	close(ackGate)
	waitFor(t, func() bool {
		reread, err := aDB.ChatMessageBySeq(first.Seq)
		return err == nil && reread.Status == repository.ChatStatusDelivered
	})

	// A manual retry of an unconfirmed message uses the same method with a
	// fresh packet ID and the same message identity, no peer row added.
	retryGate := holdSends(t, bLink)
	second := storeOutgoing("второе сообщение")
	if err := aEngine.SendChat(ctx, second); err != nil {
		t.Fatalf("SendChat: %v", err)
	}
	waitFor(t, func() bool { return bIncoming(second.MessageID) == 1 })
	if err := aEngine.SendChat(ctx, second); err != nil {
		t.Fatalf("retry SendChat: %v", err)
	}
	// B is blocked in the held ACK send, so the repeated DATA is queued but
	// not yet processed: the peer still keeps exactly one row.
	if count := bIncoming(second.MessageID); count != 1 {
		t.Fatalf("queued retry produced %d rows", count)
	}
	data := aLink.dataPackets(t)
	if len(data) != 3 {
		t.Fatalf("recorded %d DATA packets", len(data))
	}
	if data[0].Data.MessageID != (protocol.MessageID)(first.MessageID) {
		t.Fatalf("first packet identity: %+v", data[0].Data)
	}
	for _, packet := range data[1:] {
		if packet.Data.MessageID != (protocol.MessageID)(second.MessageID) {
			t.Fatalf("retry lost the message identity: %+v", packet.Data)
		}
		if packet.Data.Text != second.Text ||
			packet.Data.CreatedAtUnixMS != second.CreatedAtUnixMS {
			t.Fatalf("retry changed the payload: %+v", packet.Data)
		}
		if packet.Origin != aProfile.ID || packet.Destination != bProfile.ID ||
			packet.Version != protocol.Version || packet.HopLimit != 1 {
			t.Fatalf("wrong DATA header: %+v", packet)
		}
	}
	if data[1].ID == data[2].ID || data[1].ID == data[0].ID || data[2].ID == data[0].ID {
		t.Fatalf("a packet ID was reused: %v %v %v", data[0].ID, data[1].ID, data[2].ID)
	}
	close(retryGate)
	waitFor(t, func() bool {
		reread, err := aDB.ChatMessageBySeq(second.Seq)
		return err == nil && reread.Status == repository.ChatStatusDelivered
	})
	if count := bIncoming(second.MessageID); count != 1 {
		t.Fatalf("repeated DATA stored %d rows", count)
	}

	// A link drop and reconnect: the same DATA arriving again is answered
	// with an ACK, does not duplicate the row and keeps the delivered state.
	staleFrame := aLink.dataFrame(t, first.MessageID)
	if err := aLink.emit(ctx, transport.Event{Type: transport.Disconnected, Connection: "a-b"}); err != nil {
		t.Fatal(err)
	}
	if err := bLink.emit(ctx, transport.Event{Type: transport.Disconnected, Connection: "b-a"}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool { return len(aEngine.Neighbors()) == 0 })
	if err := aLink.emit(ctx, transport.Event{Type: transport.Connected, Connection: "a-b"}); err != nil {
		t.Fatal(err)
	}
	if err := bLink.emit(ctx, transport.Event{Type: transport.Connected, Connection: "b-a"}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool { return len(aEngine.Neighbors()) == 1 })
	newConnection, known := aEngine.LinkFor(bProfile.ID)
	if !known {
		t.Fatal("no link after reconnect")
	}
	lateGate := holdSends(t, bLink)
	gatedBaseline := bLink.gatedCount()
	if err := aLink.Send(ctx, newConnection, staleFrame); err != nil {
		t.Fatal(err)
	}
	// The gated ACK attempt proves B processed the duplicate and committed
	// no second row; releasing it delivers the repeated ACK to A.
	waitFor(t, func() bool { return bLink.gatedCount() == gatedBaseline+1 })
	if count := bIncoming(first.MessageID); count != 1 {
		t.Fatalf("late duplicate created %d rows", count)
	}
	close(lateGate)
	reread, err := aDB.ChatMessageBySeq(first.Seq)
	if err != nil || reread.Status != repository.ChatStatusDelivered {
		t.Fatalf("late duplicate broke the delivered status: %+v %v", reread, err)
	}
}

func TestSendChatRejectsStoppedEngineAndMissingNeighbour(t *testing.T) {
	engine, _, profile := testNode(t, "Отправитель")
	ctx := context.Background()
	message := repository.ChatMessage{
		OriginID: profile.ID, DestinationID: identity.NodeID{21},
		MessageID: protocol.MessageID{1}, Text: "текст",
		CreatedAtUnixMS: repository.NowUnixMS(),
		Direction:       repository.ChatOutgoing, Status: repository.ChatStatusPending,
	}
	if err := engine.SendChat(ctx, message); !errors.Is(err, ErrNotRunning) {
		t.Fatalf("send before Start: %v", err)
	}
	if err := engine.Start(ctx); err != nil {
		t.Fatal(err)
	}
	if err := engine.SendChat(ctx, message); !errors.Is(err, ErrNoNeighborLink) {
		t.Fatalf("send without a neighbour: %v", err)
	}
	foreign := message
	foreign.OriginID = identity.NodeID{99}
	if err := engine.SendChat(ctx, foreign); err == nil || errors.Is(err, ErrNoNeighborLink) {
		t.Fatalf("foreign origin accepted: %v", err)
	}
	if err := engine.Stop(); err != nil {
		t.Fatal(err)
	}
	if err := engine.SendChat(ctx, message); !errors.Is(err, ErrNotRunning) {
		t.Fatalf("send after Stop: %v", err)
	}
}

func TestSendChatReportsImmediateTransportFailure(t *testing.T) {
	store := &fakeStore{}
	engine, link, localID := startedEngine(t, "Отправитель", store)
	peerID := identity.NodeID{22}
	identifyPeer(t, link, peerID)
	waitFor(t, func() bool { return len(engine.Neighbors()) == 1 })
	message := repository.ChatMessage{
		OriginID: localID, DestinationID: peerID,
		MessageID: protocol.MessageID{2}, Text: "не уйдёт",
		CreatedAtUnixMS: repository.NowUnixMS(),
		Direction:       repository.ChatOutgoing, Status: repository.ChatStatusPending,
	}
	sendError := errors.New("radio rejected the packet")
	link.mu.Lock()
	link.sendErr = sendError
	link.mu.Unlock()
	if err := engine.SendChat(context.Background(), message); !errors.Is(err, sendError) {
		t.Fatalf("immediate transport failure: %v", err)
	}
}
