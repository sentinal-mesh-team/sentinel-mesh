package node

import (
	"context"
	"fmt"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/repository"
)

// MessageStore is the chat persistence boundary of the Engine.
// repository.Database implements it; the C bridge performs its own queries
// directly and never routes user operations through the event loop.
type MessageStore interface {
	// SaveIncomingChat stores one incoming DATA transactionally and reports
	// whether this exact message was already stored (duplicate).
	SaveIncomingChat(
		ctx context.Context, message repository.ChatMessage,
	) (repository.ChatMessage, bool, error)

	// MarkChatDelivered confirms an outgoing message after a validated ACK
	// from the destination peer; false means the ACK matched nothing.
	MarkChatDelivered(
		ctx context.Context, peer identity.NodeID, messageID protocol.MessageID,
	) (bool, error)
}

// SendChat enqueues one DATA packet for an already stored outgoing message on
// the currently identified link of its destination. A nil error only means the
// transport accepted the packet; delivery is confirmed solely by the ACK path
// handled by the event loop. The packet origin is the Engine's own local
// profile, so the caller must pass a message it stored under that NodeID.
func (e *Engine) SendChat(ctx context.Context, message repository.ChatMessage) error {
	e.mu.RLock()
	profile := e.profile
	e.mu.RUnlock()
	if !profile.ID.Valid() {
		return ErrNotRunning
	}
	if message.OriginID != profile.ID {
		return fmt.Errorf("message origin %s is not the local node %s",
			message.OriginID, profile.ID)
	}
	connection, known := e.LinkFor(message.DestinationID)
	if !known {
		return fmt.Errorf("%w: %s", ErrNoNeighborLink, message.DestinationID)
	}
	id, err := protocol.NewPacketID()
	if err != nil {
		return fmt.Errorf("create packet ID: %w", err)
	}
	frame, err := protocol.Encode(protocol.Packet{
		Version: protocol.Version, ID: id, Origin: profile.ID,
		Destination: message.DestinationID, Type: protocol.DataType, HopLimit: 1,
		Data: &protocol.Data{
			MessageID:       protocol.MessageID(message.MessageID),
			CreatedAtUnixMS: message.CreatedAtUnixMS,
			Text:            message.Text,
		},
	})
	if err != nil {
		return fmt.Errorf("encode DATA: %w", err)
	}
	// The Engine mutex is not held across the transport call.
	return e.transport.Send(ctx, connection, frame)
}
