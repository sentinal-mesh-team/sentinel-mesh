package main

import (
	"context"
	"encoding/hex"
	"encoding/json"
	"path/filepath"
	"strings"
	"testing"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/repository"
)

func chatTestDB(t *testing.T) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "data", "sentinel.db")
	if code := initialize(path); code != 0 {
		t.Fatalf("initialize: code %d", code)
	}
	t.Cleanup(func() { shutdown() })
}

func chatPeer(seed byte) identity.NodeID {
	var peer identity.NodeID
	peer[0] = seed
	return peer
}

func chatSend(peer identity.NodeID, text string) (int, string) {
	return chatSendGo(peer[:], []byte(text))
}

func chatRetry(peer identity.NodeID, messageID [16]byte) (int, string) {
	return chatRetryGo(peer[:], messageID[:])
}

func chatMessages(peer identity.NodeID, beforeSeq int64, limit int) (int, string) {
	return chatMessagesGo(peer[:], beforeSeq, limit)
}

func chatConversations(beforeSeq int64, limit int) (int, string) {
	return chatConversationsGo(beforeSeq, limit)
}

type chatMessageRow struct {
	Seq                 int64   `json:"seq"`
	MessageID           string  `json:"messageId"`
	OriginNodeID        string  `json:"originNodeId"`
	DestinationNodeID   string  `json:"destinationNodeId"`
	Text                string  `json:"text"`
	CreatedAtUnixMS     int64   `json:"createdAtUnixMs"`
	StoredAtUnixMS      int64   `json:"storedAtUnixMs"`
	LastAttemptAtUnixMS *int64  `json:"lastAttemptAtUnixMs"`
	Status              string  `json:"status"`
	LastError           *string `json:"lastError"`
}

func decodeMessage(t *testing.T, payload string) chatMessageRow {
	t.Helper()
	var row chatMessageRow
	if err := json.Unmarshal([]byte(payload), &row); err != nil {
		t.Fatalf("message JSON: %v (%s)", err, payload)
	}
	return row
}

func TestChatRequiresDatabase(t *testing.T) {
	if code, _ := chatConversations(0, 50); code != chatUninitialized {
		t.Fatalf("conversations without db: code %d", code)
	}
}

func TestChatSendRejectsSelfAndInvalidText(t *testing.T) {
	chatTestDB(t)
	profile, err := database.LocalProfile(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if code, _ := chatSend(profile.ID, "себе"); code != chatInvalidOperation {
		t.Fatalf("self send: code %d", code)
	}
	other := chatPeer(9)
	if code, _ := chatSend(other, "   "); code != chatInvalid {
		t.Fatalf("spaces-only text: code %d", code)
	}
	if code, _ := chatSend(other, strings.Repeat("ж", 2049)); code != chatInvalid {
		t.Fatalf("too long text: code %d", code)
	}
	if code, _ := chatSend(chatPeer(0), "текст"); code != chatInvalid {
		t.Fatalf("zero peer: code %d", code)
	}
}

func TestChatSendStoresUnconfirmedWithoutNetwork(t *testing.T) {
	chatTestDB(t)
	peer := chatPeer(10)
	code, payload := chatSend(peer, "первое сообщение")
	if code != chatOK {
		t.Fatalf("send: code %d", code)
	}
	row := decodeMessage(t, payload)
	if row.Status != repository.ChatStatusUnconfirmed || row.LastError == nil {
		t.Fatalf("offline send: %+v", row)
	}
	if row.LastAttemptAtUnixMS == nil {
		t.Fatal("the first attempt time is missing")
	}
	if len(row.MessageID) != 32 || len(row.OriginNodeID) != 64 ||
		len(row.DestinationNodeID) != 64 {
		t.Fatalf("ID fields: %+v", row)
	}
	profile, err := database.LocalProfile(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if row.OriginNodeID != hex.EncodeToString(profile.ID[:]) {
		t.Fatal("origin is not the local NodeID")
	}
	if row.DestinationNodeID != hex.EncodeToString(peer[:]) {
		t.Fatal("wrong destination")
	}

	code, payload = chatMessages(peer, 0, 50)
	if code != chatOK {
		t.Fatalf("messages: code %d", code)
	}
	var page struct {
		Messages      []chatMessageRow `json:"messages"`
		NextBeforeSeq *int64           `json:"nextBeforeSeq"`
	}
	if err := json.Unmarshal([]byte(payload), &page); err != nil {
		t.Fatal(err)
	}
	if len(page.Messages) != 1 || page.NextBeforeSeq != nil {
		t.Fatalf("history page: %+v", page)
	}

	code, payload = chatConversations(0, 50)
	if code != chatOK {
		t.Fatalf("conversations: code %d", code)
	}
	var conversations struct {
		Conversations []struct {
			PeerNodeID  string         `json:"peerNodeId"`
			LastSeq     int64          `json:"lastSeq"`
			LastMessage chatMessageRow `json:"lastMessage"`
		} `json:"conversations"`
	}
	if err := json.Unmarshal([]byte(payload), &conversations); err != nil {
		t.Fatal(err)
	}
	if len(conversations.Conversations) != 1 ||
		conversations.Conversations[0].PeerNodeID != hex.EncodeToString(peer[:]) ||
		conversations.Conversations[0].LastMessage.Seq != row.Seq {
		t.Fatalf("conversations: %+v", conversations)
	}
}

func TestChatAckWindowAndRetry(t *testing.T) {
	chatTestDB(t)
	peer := chatPeer(11)
	code, payload := chatSend(peer, "ждёт подтверждения")
	if code != chatOK {
		t.Fatalf("send: code %d", code)
	}
	row := decodeMessage(t, payload)
	messageIDBytes, err := hex.DecodeString(row.MessageID)
	if err != nil {
		t.Fatal(err)
	}
	var messageID protocol.MessageID
	copy(messageID[:], messageIDBytes)

	// Age the only attempt past the 20-second window: the read-time status
	// becomes unconfirmed without any background worker.
	stored, err := database.ChatMessageBySeq(row.Seq)
	if err != nil {
		t.Fatal(err)
	}
	if err := database.MarkChatAttempt(context.Background(), stored.Seq,
		stored.LastAttemptAtUnixMS-21_000, repository.ChatStatusPending, ""); err != nil {
		t.Fatal(err)
	}
	aged, err := database.ChatMessageBySeq(row.Seq)
	if err != nil {
		t.Fatal(err)
	}
	if status := effectiveChatStatus(aged, repository.NowUnixMS()); status != repository.ChatStatusUnconfirmed {
		t.Fatalf("aged status: %s", status)
	}

	// A validated ACK from the destination confirms the message.
	confirmed, err := database.MarkChatDelivered(context.Background(), peer, messageID)
	if err != nil || !confirmed {
		t.Fatalf("confirm: %v %v", confirmed, err)
	}

	// Retry of a delivered message returns it unchanged.
	code, payload = chatRetry(peer, messageID)
	if code != chatOK {
		t.Fatalf("retry of delivered: code %d", code)
	}
	confirmedRow := decodeMessage(t, payload)
	if confirmedRow.Status != repository.ChatStatusDelivered ||
		confirmedRow.Seq != row.Seq {
		t.Fatalf("retry changed the delivered message: %+v", confirmedRow)
	}

	// Retry of an unknown message is -7; retry of an incoming message is -3.
	if code, _ := chatRetry(peer, protocol.MessageID{31}); code != chatNotFound {
		t.Fatalf("retry unknown: code %d", code)
	}
	profile, err := database.LocalProfile(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	incoming := repository.ChatMessage{
		OriginID: peer, DestinationID: profile.ID,
		MessageID: protocol.MessageID{32}, Text: "входящее",
		CreatedAtUnixMS: repository.NowUnixMS(), StoredAtUnixMS: repository.NowUnixMS(),
		Direction: repository.ChatIncoming, Status: repository.ChatStatusReceived,
	}
	if _, _, err := database.SaveIncomingChat(context.Background(), incoming); err != nil {
		t.Fatal(err)
	}
	if code, _ := chatRetry(peer, incoming.MessageID); code != chatInvalidOperation {
		t.Fatalf("retry of incoming: code %d", code)
	}
}

func TestChatMessagesValidationAndEmptyPage(t *testing.T) {
	chatTestDB(t)
	peer := chatPeer(12)
	if code, _ := chatMessages(peer, -1, 50); code != chatInvalid {
		t.Fatalf("negative cursor: code %d", code)
	}
	if code, _ := chatMessages(peer, 0, 0); code != chatInvalid {
		t.Fatalf("zero limit: code %d", code)
	}
	if code, _ := chatMessages(peer, 0, 101); code != chatInvalid {
		t.Fatalf("too large limit: code %d", code)
	}
	code, payload := chatMessages(peer, 0, 50)
	if code != chatOK {
		t.Fatalf("empty history: code %d", code)
	}
	if !strings.Contains(payload, `"messages":[]`) {
		t.Fatalf("empty page: %s", payload)
	}
}

func TestChatRetryNotFoundWithoutHistory(t *testing.T) {
	chatTestDB(t)
	if code, _ := chatRetry(chatPeer(13), [16]byte{}); code != chatInvalid {
		t.Fatalf("retry of a zero message ID: code %d", code)
	}
	var unknown [16]byte
	unknown[0] = 0xAB
	if code, _ := chatRetry(chatPeer(13), unknown); code != chatNotFound {
		t.Fatalf("retry of an unknown message: code %d", code)
	}
}

func TestChatDeliveredNotOverwrittenByLateAttempt(t *testing.T) {
	chatTestDB(t)
	peer := chatPeer(14)
	code, payload := chatSend(peer, "будет доставлено")
	if code != chatOK {
		t.Fatalf("send: code %d", code)
	}
	row := decodeMessage(t, payload)
	raw, err := hex.DecodeString(row.MessageID)
	if err != nil {
		t.Fatal(err)
	}
	var messageID protocol.MessageID
	copy(messageID[:], raw)
	confirmed, err := database.MarkChatDelivered(context.Background(), peer, messageID)
	if err != nil || !confirmed {
		t.Fatalf("confirm: %v %v", confirmed, err)
	}
	// A retry must not enqueue or rewrite the confirmed message.
	code, payload = chatRetry(peer, messageID)
	if code != chatOK {
		t.Fatalf("retry: code %d", code)
	}
	after := decodeMessage(t, payload)
	if after.Status != repository.ChatStatusDelivered {
		t.Fatalf("delivered overwritten: %+v", after)
	}
}

// The Engine exists but is not running and no neighbour is identified: both
// send and retry store the honest unconfirmed attempt through Engine.SendChat.
func TestChatSendAndRetryWithIdleNetwork(t *testing.T) {
	chatTestDB(t)
	if code := NetworkInitialize(); code != netOK {
		t.Fatalf("network initialize: code %d", code)
	}
	peer := chatPeer(15)
	code, payload := chatSend(peer, "сеть ещё не запущена")
	if code != chatOK {
		t.Fatalf("send: code %d", code)
	}
	row := decodeMessage(t, payload)
	if row.Status != repository.ChatStatusUnconfirmed || row.LastError == nil {
		t.Fatalf("idle network send: %+v", row)
	}
	raw, err := hex.DecodeString(row.MessageID)
	if err != nil {
		t.Fatal(err)
	}
	var messageID protocol.MessageID
	copy(messageID[:], raw)

	code, payload = chatRetry(peer, messageID)
	if code != chatOK {
		t.Fatalf("retry: code %d", code)
	}
	retried := decodeMessage(t, payload)
	if retried.Seq != row.Seq || retried.Status != repository.ChatStatusUnconfirmed {
		t.Fatalf("retry created a new row or lost the reason: %+v", retried)
	}
	code, payload = chatMessages(peer, 0, 50)
	if code != chatOK {
		t.Fatalf("messages: code %d", code)
	}
	var page struct {
		Messages []chatMessageRow `json:"messages"`
	}
	if err := json.Unmarshal([]byte(payload), &page); err != nil {
		t.Fatal(err)
	}
	if len(page.Messages) != 1 {
		t.Fatalf("retry duplicated the history: %+v", page.Messages)
	}
}

// A running Engine without an identified neighbour reaches the
// ErrNoNeighborLink branch: both attempts store the honest unconfirmed state
// with the unreachable-neighbour reason, the retry keeps the row identity.
func TestChatSendAndRetryWithRunningNetworkWithoutNeighbour(t *testing.T) {
	chatTestDB(t)
	if code := NetworkInitialize(); code != netOK {
		t.Fatalf("network initialize: code %d", code)
	}
	if err := network.Start(context.Background()); err != nil {
		t.Fatalf("network start: %v", err)
	}
	t.Cleanup(func() { _ = network.Stop() })

	const unavailableReason = "сосед недоступен: прямое соединение не установлено"
	peer := chatPeer(16)
	code, payload := chatSend(peer, "сосед не найден")
	if code != chatOK {
		t.Fatalf("send: code %d", code)
	}
	row := decodeMessage(t, payload)
	if row.Status != repository.ChatStatusUnconfirmed || row.LastError == nil ||
		*row.LastError != unavailableReason {
		t.Fatalf("send without a neighbour: %+v", row)
	}
	raw, err := hex.DecodeString(row.MessageID)
	if err != nil {
		t.Fatal(err)
	}
	var messageID protocol.MessageID
	copy(messageID[:], raw)

	code, payload = chatRetry(peer, messageID)
	if code != chatOK {
		t.Fatalf("retry: code %d", code)
	}
	retried := decodeMessage(t, payload)
	if retried.Seq != row.Seq || retried.Status != repository.ChatStatusUnconfirmed ||
		retried.LastError == nil || *retried.LastError != unavailableReason {
		t.Fatalf("retry of an unreachable neighbour: %+v", retried)
	}
	if retried.MessageID != row.MessageID || retried.Text != row.Text ||
		retried.CreatedAtUnixMS != row.CreatedAtUnixMS ||
		retried.OriginNodeID != row.OriginNodeID ||
		retried.DestinationNodeID != row.DestinationNodeID {
		t.Fatalf("retry changed the message identity: %+v", retried)
	}
	if retried.LastAttemptAtUnixMS == nil || *retried.LastAttemptAtUnixMS < *row.LastAttemptAtUnixMS {
		t.Fatalf("retry did not record a new attempt: %+v", retried)
	}
	code, payload = chatMessages(peer, 0, 50)
	if code != chatOK {
		t.Fatalf("messages: code %d", code)
	}
	var page struct {
		Messages []chatMessageRow `json:"messages"`
	}
	if err := json.Unmarshal([]byte(payload), &page); err != nil {
		t.Fatal(err)
	}
	if len(page.Messages) != 1 {
		t.Fatalf("history rows after the retry: %+v", page.Messages)
	}
}
