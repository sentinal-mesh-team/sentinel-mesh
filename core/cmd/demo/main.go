package main

import (
	"github.com/sentinal-mesh-team/sentinel-mesh/core/cmd/simulator"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/node"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
)

func main() {
	aID := protocol.GenerateNodeID()
	bID := protocol.GenerateNodeID()
	aTransport := simulator.NewTransport()
	bTransport := simulator.NewTransport()

	a := node.NewNode(aID, aTransport)
	b := node.NewNode(bID, bTransport)

}
