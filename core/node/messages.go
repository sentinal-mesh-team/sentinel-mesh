package node

import (
	"context"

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
