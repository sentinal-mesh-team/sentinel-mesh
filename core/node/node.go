package node

import "github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"

type Node struct {
	id              protocol.NodeID
	receivedPackets []protocol.Packet
}

func (n *Node) GetReceivedPackets() []protocol.Packet {
	packets := make([]protocol.Packet, len(n.receivedPackets))
	copy(packets, n.receivedPackets)
	return packets
}

func (n *Node) Receive(p protocol.Packet) (bool, *protocol.Packet, error) {
	if p.GetRecipient() != n.id {
		return false, nil, nil
	}
	switch p.GetPacketType() {
	case protocol.DATA:
		for _, v := range n.receivedPackets {
			if v.GetSender() == p.GetSender() && v.GetID() == p.GetID() {
				id, err := protocol.GeneratePacketID()
				if err != nil {
					return
				}
				packet := protocol.NewAckPacket(id, n.id, p.GetSender(), p.GetID())
				return false, &packet, nil
			}
		}

		id, err := protocol.GeneratePacketID()
		if err != nil {
			return false, nil, err
		}
		packet := protocol.NewAckPacket(id, n.id, p.GetSender(), p.GetID())
		n.receivedPackets = append(n.receivedPackets, p)
		return true, &packet, nil
	case protocol.ACK:
		return false, nil, nil
	default:
		return false, nil, nil
	}

}

func NewNode(id protocol.NodeID) *Node {
	return &Node{
		id: id,
	}
}
