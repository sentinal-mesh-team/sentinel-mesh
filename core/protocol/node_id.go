package protocol

import (
	"encoding/hex"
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
