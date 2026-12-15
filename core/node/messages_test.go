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
	// Both sides use real SQLite repositories and replay exactly what the
	// bridge does: store outgoing → DATA → peer stores → ACK → delivered.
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
	aLink, bLink := newMemoryTransport(), newMemoryTransport()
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
	bLink.link("b-a", aLink, "a-b")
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
	messageID, err := repository.NewChatMessageID()
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now().UnixMilli()
	stored, err := aDB.StoreOutgoingChat(ctx, repository.ChatMessage{
		OriginID: aProfile.ID, DestinationID: bProfile.ID, MessageID: messageID,
		Text: "сообщение через реальную пару БД", CreatedAtUnixMS: now,
		StoredAtUnixMS: now, LastAttemptAtUnixMS: now,
		Direction: repository.ChatOutgoing, Status: repository.ChatStatusPending,
	})
	if err != nil {
		t.Fatal(err)
	}
	packetID, err := protocol.NewPacketID()
	if err != nil {
		t.Fatal(err)
	}
	frame, err := protocol.Encode(protocol.Packet{
		Version: protocol.Version, ID: packetID, Origin: aProfile.ID,
		Destination: bProfile.ID, Type: protocol.DataType, HopLimit: 1,
		Data: &protocol.Data{
			MessageID: messageID, CreatedAtUnixMS: stored.CreatedAtUnixMS,
			Text: stored.Text,
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := aLink.Send(ctx, connection, frame); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool {
		page, _, err := bDB.PageChatMessages(ctx, aProfile.ID, 0, 10)
		return err == nil && len(page) == 1 && page[0].Text == stored.Text
	})
	waitFor(t, func() bool {
		reread, err := aDB.ChatMessageBySeq(stored.Seq)
		return err == nil && reread.Status == repository.ChatStatusDelivered
	})

	// A link drop and reconnect: the same DATA arriving again is answered
	// with an ACK, does not duplicate the row and keeps the delivered state.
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
	if err := aLink.Send(ctx, newConnection, frame); err != nil {
		t.Fatal(err)
	}
	waitFor(t, func() bool {
		page, _, err := bDB.PageChatMessages(ctx, aProfile.ID, 0, 10)
		return err == nil && len(page) == 1
	})
	reread, err := aDB.ChatMessageBySeq(stored.Seq)
	if err != nil || reread.Status != repository.ChatStatusDelivered {
		t.Fatalf("late duplicate broke the delivered status: %+v %v", reread, err)
	}
}
