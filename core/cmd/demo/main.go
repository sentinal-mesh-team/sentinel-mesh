package main

import (
	"fmt"
	"log"
	"strings"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/node"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
)

func main() {
	aID, err := protocol.ParseNodeID(strings.Repeat("a", 64))
	if err != nil {
		log.Fatalf("Ошибка, не удалось создать NodeID узла A: %v", err)
	}
	bID, err := protocol.ParseNodeID(strings.Repeat("b", 64))
	if err != nil {
		log.Fatalf("Ошибка, не удалось создать NodeID узла B: %v", err)
	}
	a := node.NewNode(aID)
	b := node.NewNode(bID)

	idPacketFromAtoB, err := protocol.ParsePacketID(strings.Repeat("ab", 16))
	if err != nil {
		log.Fatalf("Ошибка, не удалось создать PacketID: %v", err)
	}
	packetFromAToB := protocol.NewDataPacket(idPacketFromAtoB, aID, bID, "Привет от А")

	idPacketFromAtoBTwo, err := protocol.ParsePacketID(strings.Repeat("ba", 16))
	if err != nil {
		log.Fatalf("Ошибка, не удалось создать PacketID: %v", err)
	}
	idPacketACK, err := protocol.ParsePacketID(strings.Repeat("c", 32))
	if err != nil {
		log.Fatalf("Ошибка, не удалось создать PacketID: %v", err)
	}
	packetFromAToBTwo := protocol.NewDataPacket(idPacketFromAtoBTwo, aID, bID, "Привет от А")
	packetACK := protocol.NewAckPacket(idPacketACK, bID, aID, idPacketFromAtoB)
	fmt.Println(b.Receive(packetFromAToB))
	fmt.Println(b.Receive(packetFromAToB))
	fmt.Println(b.Receive(packetFromAToBTwo))
	fmt.Println(b.Receive(packetFromAToBTwo))
	fmt.Println(a.Receive(packetACK))

	fmt.Println(a.GetReceivedPackets())
	fmt.Println(b.GetReceivedPackets())

}
