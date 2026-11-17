package message

import "github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"

type ReceivedMessage struct {
	packet protocol.Packet
	ack    protocol.Packet
}

func NewReceivedMessage(packet protocol.Packet, ack protocol.Packet) ReceivedMessage {
	return ReceivedMessage{
		packet: packet,
		ack:    ack,
	}
}

func (r ReceivedMessage) GetPacket() protocol.Packet {
	return r.packet
}

func (r ReceivedMessage) GetACK() protocol.Packet {
	return r.ack
}
