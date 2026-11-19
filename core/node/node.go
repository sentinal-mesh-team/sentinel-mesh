package node

import (
	"github.com/sentinal-mesh-team/sentinel-mesh/core/message"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
)

type Transport interface {
	Send(neighbor protocol.NodeID, packet []byte) error
}

type Node struct {
	id               protocol.NodeID
	receivedMessages []message.ReceivedMessage
	outgoingMessages []message.OutgoingMessage
	neighbors        []protocol.NodeID
	transport        Transport
}

func NewNode(id protocol.NodeID, transport Transport) *Node {
	return &Node{
		id:               id,
		transport:        transport,
		receivedMessages: make([]message.ReceivedMessage, 0),
		outgoingMessages: make([]message.OutgoingMessage, 0),
	}
}

func (n *Node) GetID() protocol.NodeID {
	return n.id
}

func (n *Node) NeighborConnected(id protocol.NodeID) {
	n.neighbors = append(n.neighbors, id)
}

func (n *Node) NeighborDisconnected(id protocol.NodeID) {
	for i, neighborID := range n.neighbors {
		if id == neighborID {
			n.neighbors = append(n.neighbors[:i], n.neighbors[i+1:]...)
		}
	}
}

func (n *Node) GetReceivedMessages() []message.ReceivedMessage {
	messages := make([]message.ReceivedMessage, len(n.receivedMessages))
	copy(messages, n.receivedMessages)
	return messages
}

func (n *Node) IsDelivered(id protocol.PacketID) bool {
	for _, v := range n.outgoingMessages {
		if v.GetPacket().GetID() == id && v.GetDelivered() {
			return true
		}
	}
	return false
}

func (n *Node) Receive(p protocol.Packet) error {
	if p.GetRecipient() != n.id {
		return nil
	}

	switch p.GetPacketType() {

	case protocol.DATA:
		for _, received := range n.receivedMessages {
			data := received.GetPacket()
			if data.GetSender() == p.GetSender() && data.GetID() == p.GetID() {
				if data.GetText() != p.GetText() {
					return ErrPacketConflict
				}
				ack := received.GetACK()
				n.transport.Send()
				return nil
			}
		}

		ack := protocol.NewAckPacket(n.id, p.GetSender(), p.GetID())
		received := message.NewReceivedMessage(p, ack)
		n.receivedMessages = append(n.receivedMessages, received)
		return nil

	case protocol.ACK:
		for i, outgoing := range n.outgoingMessages {
			if outgoing.GetPacket().GetRecipient() == p.GetSender() && outgoing.GetPacket().GetID() == p.GetAckedPacketID() {
				n.outgoingMessages[i].SetDelivered(true)
				return nil
			}
		}
		return nil

	default:
		return nil

	}
}

func (n *Node) RegisterOutgoing(p protocol.Packet) error {

	if p.GetPacketType() != protocol.DATA {
		return ErrInvalidPacketType
	}
	if p.GetSender() != n.id {
		return ErrInvalidSender
	}
	for _, v := range n.outgoingMessages {
		if v.GetPacket().GetID() == p.GetID() {
			return ErrAlreadyRegistered
		}
	}
	n.outgoingMessages = append(n.outgoingMessages, message.NewOutgoingMessage(p))
	return nil
}

func (n *Node) GetPendingPackets() []protocol.Packet {
	pendingPackets := make([]protocol.Packet, 0, 5)
	for _, outgoing := range n.outgoingMessages {
		if !outgoing.GetDelivered() {
			pendingPackets = append(pendingPackets, outgoing.GetPacket())
		}
	}
	return pendingPackets
}
