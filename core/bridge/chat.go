package main

/*
#include <stdint.h>
#include <stdlib.h>
*/
import "C"

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"unsafe"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/repository"
)

// Chat status: 0 OK (a stored local result, not a delivery receipt),
// -1 invalid arguments, -2 database not open, -3 operation not allowed
// (self send, foreign retry), -6 internal/database error, -7 message not
// found for retry. Existing network codes are not redefined.
const (
	chatOK               = 0
	chatInvalid          = -1
	chatUninitialized    = -2
	chatInvalidOperation = -3
	chatInternal         = -6
	chatNotFound         = -7
)

// The ACK wait window belongs to Go; expiry is computed at read time from
// the stored attempt time, without a background worker.
const chatAckWindowMillis = int64(20_000)

type chatMessageJSON struct {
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

func chatMessagePtr(message repository.ChatMessage) *chatMessageJSON {
	var lastAttempt *int64
	if message.LastAttemptAtUnixMS != 0 {
		value := message.LastAttemptAtUnixMS
		lastAttempt = &value
	}
	var lastError *string
	if message.LastError != "" {
		value := message.LastError
		lastError = &value
	}
	return &chatMessageJSON{
		Seq:                 message.Seq,
		MessageID:           hex.EncodeToString(message.MessageID[:]),
		OriginNodeID:        hex.EncodeToString(message.OriginID[:]),
		DestinationNodeID:   hex.EncodeToString(message.DestinationID[:]),
		Text:                message.Text,
		CreatedAtUnixMS:     message.CreatedAtUnixMS,
		StoredAtUnixMS:      message.StoredAtUnixMS,
		LastAttemptAtUnixMS: lastAttempt,
		Status:              effectiveChatStatus(message, repository.NowUnixMS()),
		LastError:           lastError,
	}
}

// effectiveChatStatus renders the 20-second ACK window at read time: a
// pending attempt older than the window becomes unconfirmed without any
// background worker and without rewriting the stored row.
func effectiveChatStatus(message repository.ChatMessage, nowUnixMS int64) string {
	if message.Direction == repository.ChatOutgoing &&
		message.Status == repository.ChatStatusPending &&
		message.LastAttemptAtUnixMS > 0 &&
		nowUnixMS-message.LastAttemptAtUnixMS >= chatAckWindowMillis {
		return repository.ChatStatusUnconfirmed
	}
	return message.Status
}

func marshalChat(value any) (int, string) {
	encoded, err := json.Marshal(value)
	if err != nil {
		return chatInternal, ""
	}
	return chatOK, string(encoded)
}

// deliverChat enqueues one DATA packet for the message on the identified
// link of the peer. A successful enqueue only means the platform queue took
// the packet; the stored status stays pending until a validated ACK.
func deliverChat(ctx context.Context, local identity.NodeID, message repository.ChatMessage) (string, bool) {
	if network == nil || link == nil {
		return "сеть не запущена или сосед не найден", false
	}
	connection, known := network.LinkFor(message.DestinationID)
	if !known {
		return "сосед недоступен: прямое соединение не установлено", false
	}
	id, err := protocol.NewPacketID()
	if err != nil {
		return "не создан ID пакета", false
	}
	frame, err := protocol.Encode(protocol.Packet{
		Version: protocol.Version, ID: id, Origin: local,
		Destination: message.DestinationID, Type: protocol.DataType, HopLimit: 1,
		Data: &protocol.Data{
			MessageID:       protocol.MessageID(message.MessageID),
			CreatedAtUnixMS: message.CreatedAtUnixMS,
			Text:            message.Text,
		},
	})
	if err != nil {
		return "пакет не собран: " + err.Error(), false
	}
	if err := link.Send(ctx, connection, frame); err != nil {
		return "транспорт не принял пакет: " + err.Error(), false
	}
	return "", true
}

// chatSendGo stores one outgoing message before any transport work and
// returns the JSON state of the stored row.
func chatSendGo(peer, text []byte) (int, string) {
	mu.Lock()
	defer mu.Unlock()
	if database == nil {
		return chatUninitialized, ""
	}
	ctx := context.Background()
	local, err := database.LocalProfile(ctx)
	if err != nil {
		return chatInternal, ""
	}
	var destination identity.NodeID
	copy(destination[:], peer)
	if !destination.Valid() {
		return chatInvalid, ""
	}
	if destination == local.ID {
		return chatInvalidOperation, ""
	}
	if !repository.ValidChatText(string(text)) {
		return chatInvalid, ""
	}
	messageID, err := repository.NewChatMessageID()
	if err != nil {
		return chatInternal, ""
	}
	now := repository.NowUnixMS()
	stored, err := database.StoreOutgoingChat(ctx, repository.ChatMessage{
		OriginID: local.ID, DestinationID: destination, MessageID: messageID,
		Text: string(text), CreatedAtUnixMS: now, StoredAtUnixMS: now,
		LastAttemptAtUnixMS: now, Direction: repository.ChatOutgoing,
		Status: repository.ChatStatusPending,
	})
	if err != nil {
		if errors.Is(err, repository.ErrChatInvalid) {
			return chatInvalid, ""
		}
		return chatInternal, ""
	}
	// The message is stored before the transport work; a failed enqueue is
	// an honest unconfirmed attempt, never a lost message.
	if reason, enqueued := deliverChat(ctx, local.ID, stored); !enqueued {
		if err := database.MarkChatAttempt(ctx, stored.Seq, now,
			repository.ChatStatusUnconfirmed, reason); err != nil &&
			!errors.Is(err, sql.ErrNoRows) {
			return chatInternal, ""
		}
	}
	// A validated ACK may already have landed: return the stored truth.
	fresh, err := database.ChatMessageBySeq(stored.Seq)
	if err != nil {
		return chatInternal, ""
	}
	return marshalChat(chatMessagePtr(fresh))
}

// chatRetryGo repeats one outgoing attempt with the same message identity
// and a fresh packet. Delivered messages are returned unchanged.
func chatRetryGo(peer, messageID []byte) (int, string) {
	var zero protocol.MessageID
	if bytes.Equal(messageID, zero[:]) {
		return chatInvalid, ""
	}
	mu.Lock()
	defer mu.Unlock()
	if database == nil {
		return chatUninitialized, ""
	}
	ctx := context.Background()
	local, err := database.LocalProfile(ctx)
	if err != nil {
		return chatInternal, ""
	}
	var destination identity.NodeID
	copy(destination[:], peer)
	row, err := database.OutgoingChat(destination, protocol.MessageID(fromBytes(messageID)))
	switch {
	case err == nil:
	case errors.Is(err, repository.ErrChatInvalid):
		return chatInvalidOperation, ""
	case errors.Is(err, sql.ErrNoRows):
		return chatNotFound, ""
	default:
		return chatInternal, ""
	}
	if row.Status == repository.ChatStatusDelivered ||
		effectiveChatStatus(row, repository.NowUnixMS()) == repository.ChatStatusDelivered {
		// A confirmed message is never re-sent or rewritten.
		return marshalChat(chatMessagePtr(row))
	}
	now := repository.NowUnixMS()
	reason, enqueued := deliverChat(ctx, local.ID, row)
	status := repository.ChatStatusPending
	if !enqueued {
		status = repository.ChatStatusUnconfirmed
	}
	if err := database.MarkChatAttempt(ctx, row.Seq, now, status, reason); err != nil {
		return chatInternal, ""
	}
	fresh, err := database.ChatMessageBySeq(row.Seq)
	if err != nil {
		return chatInternal, ""
	}
	return marshalChat(chatMessagePtr(fresh))
}

func fromBytes(value []byte) [16]byte {
	var out [16]byte
	copy(out[:], value)
	return out
}

func chatMessagesGo(peer []byte, beforeSeq int64, limit int) (int, string) {
	if limit < 1 || limit > 100 || beforeSeq < 0 {
		return chatInvalid, ""
	}
	mu.Lock()
	defer mu.Unlock()
	if database == nil {
		return chatUninitialized, ""
	}
	var peerID identity.NodeID
	copy(peerID[:], peer)
	if !peerID.Valid() {
		return chatInvalid, ""
	}
	page, next, err := database.PageChatMessages(
		context.Background(), peerID, beforeSeq, limit)
	if err != nil {
		return chatInternal, ""
	}
	messages := make([]*chatMessageJSON, 0, len(page))
	for _, message := range page {
		messages = append(messages, chatMessagePtr(message))
	}
	var nextCursor *int64
	if next != 0 {
		value := next
		nextCursor = &value
	}
	return marshalChat(struct {
		Messages      []*chatMessageJSON `json:"messages"`
		NextBeforeSeq *int64             `json:"nextBeforeSeq"`
	}{messages, nextCursor})
}

type chatConversationJSON struct {
	PeerNodeID  string           `json:"peerNodeId"`
	LastSeq     int64            `json:"lastSeq"`
	LastMessage *chatMessageJSON `json:"lastMessage"`
}

func chatConversationsGo(beforeSeq int64, limit int) (int, string) {
	if limit < 1 || limit > 100 || beforeSeq < 0 {
		return chatInvalid, ""
	}
	mu.Lock()
	defer mu.Unlock()
	if database == nil {
		return chatUninitialized, ""
	}
	ctx := context.Background()
	conversations, next, err := database.ChatConversations(ctx, beforeSeq, limit)
	if err != nil {
		return chatInternal, ""
	}
	items := make([]chatConversationJSON, 0, len(conversations))
	for _, conversation := range conversations {
		message, err := database.ChatMessageBySeq(conversation.LastSeq)
		if err != nil {
			return chatInternal, ""
		}
		items = append(items, chatConversationJSON{
			PeerNodeID:  hex.EncodeToString(conversation.PeerID[:]),
			LastSeq:     conversation.LastSeq,
			LastMessage: chatMessagePtr(message),
		})
	}
	var nextCursor *int64
	if next != 0 {
		value := next
		nextCursor = &value
	}
	return marshalChat(struct {
		Conversations []chatConversationJSON `json:"conversations"`
		NextBeforeSeq *int64                 `json:"nextBeforeSeq"`
	}{items, nextCursor})
}

// The exported shims validate raw pointers and lengths before any copy.
// Outputs are zeroed on entry; the caller owns a non-null *out and releases
// it through NetworkFree, on every path.

//export ChatSend
func ChatSend(peer *C.uchar, peerLen C.int32_t, text *C.char, textLen C.int32_t, out **C.char) C.int32_t {
	if out == nil {
		return chatInvalid
	}
	*out = nil
	peerBytes, ok := inputBytes(unsafe.Pointer(peer), peerLen, 32)
	if !ok || len(peerBytes) != 32 {
		return chatInvalid
	}
	textBytes, ok := inputBytes(unsafe.Pointer(text), textLen, repository.MaxChatTextBytes)
	if !ok {
		return chatInvalid
	}
	code, payload := chatSendGo(peerBytes, textBytes)
	if code != chatOK {
		return C.int32_t(code)
	}
	*out = C.CString(payload)
	if *out == nil {
		return chatInternal
	}
	return chatOK
}

//export ChatRetry
func ChatRetry(peer *C.uchar, peerLen C.int32_t, message *C.uchar, messageLen C.int32_t, out **C.char) C.int32_t {
	if out == nil {
		return chatInvalid
	}
	*out = nil
	peerBytes, ok := inputBytes(unsafe.Pointer(peer), peerLen, 32)
	if !ok || len(peerBytes) != 32 {
		return chatInvalid
	}
	messageBytes, ok := inputBytes(unsafe.Pointer(message), messageLen, 16)
	if !ok || len(messageBytes) != 16 {
		return chatInvalid
	}
	code, payload := chatRetryGo(peerBytes, messageBytes)
	if code != chatOK {
		return C.int32_t(code)
	}
	*out = C.CString(payload)
	if *out == nil {
		return chatInternal
	}
	return chatOK
}

//export ChatMessages
func ChatMessages(peer *C.uchar, peerLen C.int32_t, beforeSeq C.int64_t, limit C.int32_t, out **C.char) C.int32_t {
	if out == nil {
		return chatInvalid
	}
	*out = nil
	peerBytes, ok := inputBytes(unsafe.Pointer(peer), peerLen, 32)
	if !ok || len(peerBytes) != 32 || limit < 1 || limit > 100 || beforeSeq < 0 {
		return chatInvalid
	}
	code, payload := chatMessagesGo(peerBytes, int64(beforeSeq), int(limit))
	if code != chatOK {
		return C.int32_t(code)
	}
	*out = C.CString(payload)
	if *out == nil {
		return chatInternal
	}
	return chatOK
}

//export ChatConversations
func ChatConversations(beforeSeq C.int64_t, limit C.int32_t, out **C.char) C.int32_t {
	if out == nil {
		return chatInvalid
	}
	*out = nil
	if limit < 1 || limit > 100 || beforeSeq < 0 {
		return chatInvalid
	}
	code, payload := chatConversationsGo(int64(beforeSeq), int(limit))
	if code != chatOK {
		return C.int32_t(code)
	}
	*out = C.CString(payload)
	if *out == nil {
		return chatInternal
	}
	return chatOK
}
