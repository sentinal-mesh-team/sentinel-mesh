package message

import "github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"

type OutgoingMessage struct {
	packet    protocol.Packet
	delivered bool
}

func (o OutgoingMessage) GetPacket() protocol.Packet {
	return o.packet
}

func (o OutgoingMessage) GetDelivered() bool {
	return o.delivered
}

func (o *OutgoingMessage) SetDelivered(delivered bool) {
	o.delivered = delivered
}
func NewOutgoingMessage(packet protocol.Packet) OutgoingMessage {
	return OutgoingMessage{
		packet:    packet,
		delivered: false,
	}
}
