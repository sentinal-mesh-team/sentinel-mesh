package protocol

import (
	"google.golang.org/protobuf/proto"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol/pb"
)

func Encode(packet *pb.Packet) ([]byte, error) {
	return proto.Marshal(packet)
}

func Decode(data []byte) (*pb.Packet, error) {
	packet := new(pb.Packet)

	err := proto.Unmarshal(data, packet)
	if err != nil {
		return nil, err
	}

	return packet, nil
}
