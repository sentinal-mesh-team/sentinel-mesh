package simulator

import (
	"github.com/sentinal-mesh-team/sentinel-mesh/core/node"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
)

type SimTransport struct {
	nodes map[protocol.NodeID]*node.Node
	links map[protocol.NodeID]map[protocol.NodeID]bool
}

func NewTransport() *SimTransport {
	return &SimTransport{
		nodes: make(map[protocol.NodeID]*node.Node),
		links: make(map[protocol.NodeID]map[protocol.NodeID]bool),
	}
}

func (t *SimTransport) Send(neighbor protocol.NodeID, packet []byte) error {
	return nil
}
