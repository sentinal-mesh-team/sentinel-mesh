package protocol

import (
	"crypto/rand"
	"encoding/hex"
)

type PacketID [16]byte

func GeneratePacketID() (PacketID, error) {
	packetID := PacketID{}
	_, err := rand.Read(packetID[:])
	if err != nil {
		return PacketID{}, err
	}
	return packetID, err
}
func ParsePacketID(id string) (PacketID, error) {
	if len(id) != 32 {
		return PacketID{}, ErrInvalidLen
	}

	byteID, err := hex.DecodeString(id)
	if err != nil {
		return PacketID{}, err
	}
	packetID := PacketID{}
	copy(packetID[:], byteID)
	return packetID, nil
}
