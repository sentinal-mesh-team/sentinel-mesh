package protocol

type PacketType uint8

const (
	DATA PacketType = 1
	ACK  PacketType = 2
)

type Packet struct {
	id            PacketID
	aсkedPacketID PacketID
	sender        NodeID
	recipient     NodeID
	text          string
	packetType    PacketType
}

func (p Packet) GetRecipient() NodeID {
	return p.recipient
}

func (p Packet) GetSender() NodeID {
	return p.sender
}
func (p Packet) GetText() string {
	return p.text
}
func (p Packet) GetID() PacketID {
	return p.id
}
func (p Packet) GetAckedPacketID() PacketID {
	return p.aсkedPacketID
}
func (p Packet) GetPacketType() PacketType {
	return p.packetType
}
func NewDataPacket(sender NodeID, recipient NodeID, text string) Packet {
	id := GeneratePacketID()
	return Packet{
		id:            id,
		aсkedPacketID: PacketID{},
		packetType:    DATA,
		sender:        sender,
		recipient:     recipient,
		text:          text,
	}
}

func NewAckPacket(sender NodeID, recipient NodeID, aсkedID PacketID) Packet {
	id := GeneratePacketID()
	return Packet{
		id:            id,
		aсkedPacketID: aсkedID,
		packetType:    ACK,
		sender:        sender,
		recipient:     recipient,
		text:          "",
	}
}
