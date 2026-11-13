package main

import (
	"crypto/rand"
	"log"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol/pb"
)

func main() {
	id := make([]byte, 16)
	if _, err := rand.Read(id); err != nil {
		log.Fatal(err)
	}

	packetSrc := &pb.Packet{
		Id:          id,
		Source:      "A",
		Destination: "B",
		Ttl:         5,
		Type:        pb.MessageType_MESSAGE_TYPE_TEXT,
		Payload:     []byte("Привет от узла A!"),
	}

	data, err := protocol.Encode(packetSrc)
	if err != nil {
		log.Fatal(err)
	}

	packetDest, err := protocol.Decode(data)

	if packetDest == packetSrc {

	}

}
