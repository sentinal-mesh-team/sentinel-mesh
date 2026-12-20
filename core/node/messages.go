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
// the link of its destination: the static route table picks the next hop and
// the initial hop budget, without a route the destination itself is the
// neighbour and the budget is the direct-chat hop limit of one. A nil error
// only means the transport accepted the packet; delivery is confirmed solely
// by the ACK path handled by the event loop. The packet origin is the
// Engine's own local profile, so the caller must pass a message it stored
// under that NodeID.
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
	return e.sendRouted(ctx, message.DestinationID, func(hopLimit uint32, id protocol.PacketID) (protocol.Packet, error) {
		return protocol.Packet{
			Version: protocol.Version, ID: id, Origin: profile.ID,
			Destination: message.DestinationID, Type: protocol.DataType,
			HopLimit: hopLimit,
			Data: &protocol.Data{
				MessageID:       protocol.MessageID(message.MessageID),
				CreatedAtUnixMS: message.CreatedAtUnixMS,
				Text:            message.Text,
			},
		}, nil
	})
}
