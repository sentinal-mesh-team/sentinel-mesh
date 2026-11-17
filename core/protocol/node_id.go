package protocol

import (
	"encoding/hex"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/shared"
)

type NodeID [32]byte

func ParseNodeID(id string) (NodeID, error) {
	if len(id) != 64 {
		return NodeID{}, ErrInvalidLen
	}
	byteID, err := hex.DecodeString(id)
	if err != nil {
		return NodeID{}, err
	}
	nodeID := NodeID{}
	copy(nodeID[:], byteID)
	return nodeID, nil
}

func GenerateNodeID() NodeID {
	id := NodeID{}

	data, _ := shared.GenerateID(len(id))
	copy(id[:], data)
	return id
}
