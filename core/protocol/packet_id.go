package protocol

import "github.com/sentinal-mesh-team/sentinel-mesh/core/shared"

type PacketID [16]byte

func GeneratePacketID() PacketID {
	id := PacketID{}

	data, _ := shared.GenerateID(len(id))
	copy(id[:], data)
	return id
}
