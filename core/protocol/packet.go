// Package protocol implements version 1 of the bounded Sentinel Mesh protobuf
// wire format. Transport fragmentation is outside this package.
package protocol

import (
	"crypto/rand"
	"errors"
	"fmt"
	"strings"
	"unicode/utf8"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"google.golang.org/protobuf/encoding/protowire"
)

const (
	Version          uint32 = 1
	MaxPacketBytes          = 64 * 1024
	MaxTextBytes            = 4 * 1024
	MaxTopologyBytes        = 48 * 1024
	MaxHopLimit      uint32 = 16
)

var (
	ErrInvalidPacket      = errors.New("invalid packet")
	ErrUnsupportedVersion = errors.New("unsupported protocol version")
	ErrPacketTooLarge     = errors.New("packet too large")
	ErrMalformedWire      = errors.New("malformed protobuf wire data")
)

type PacketID [16]byte
type MessageID [16]byte

func (id PacketID) Valid() bool  { return id != (PacketID{}) }
func (id MessageID) Valid() bool { return id != (MessageID{}) }

func NewPacketID() (PacketID, error) {
	var id PacketID
	_, err := rand.Read(id[:])
	return id, err
}

func NewMessageID() (MessageID, error) {
	var id MessageID
	_, err := rand.Read(id[:])
	return id, err
}

type Type uint32

const (
	HelloType    Type = 1
	DataType     Type = 2
	AckType      Type = 3
	TopologyType Type = 4
)

type Hello struct{ Name string }
type Data struct {
	MessageID       MessageID
	CreatedAtUnixMS int64
	Text            string
}
type Ack struct{ MessageID MessageID }
type Topology struct{ Announcement []byte }

type Packet struct {
	Version     uint32
	ID          PacketID
	Origin      identity.NodeID
	Destination identity.NodeID
	Type        Type
	HopLimit    uint32
	Hello       *Hello
	Data        *Data
	Ack         *Ack
	Topology    *Topology
}

func ValidName(name string) bool {
	return utf8.ValidString(name) && !strings.ContainsRune(name, 0) &&
		strings.TrimSpace(name) == name &&
		utf8.RuneCountInString(name) >= 1 && utf8.RuneCountInString(name) <= 32 &&
		len(name) <= 128
}

func (p Packet) Validate() error {
	if p.Version != Version {
		return fmt.Errorf("%w: %d", ErrUnsupportedVersion, p.Version)
	}
	if !p.ID.Valid() || !p.Origin.Valid() {
		return fmt.Errorf("%w: zero packet or origin ID", ErrInvalidPacket)
	}
	if p.HopLimit == 0 || p.HopLimit > MaxHopLimit {
		return fmt.Errorf("%w: hop limit %d", ErrInvalidPacket, p.HopLimit)
	}
	bodies := 0
	for _, present := range []bool{p.Hello != nil, p.Data != nil, p.Ack != nil, p.Topology != nil} {
		if present {
			bodies++
		}
	}
	if bodies != 1 {
		return fmt.Errorf("%w: expected exactly one payload", ErrInvalidPacket)
	}
	switch p.Type {
	case HelloType:
		if p.Hello == nil || p.Destination.Valid() || p.HopLimit != 1 || !ValidName(p.Hello.Name) {
			return fmt.Errorf("%w: invalid HELLO", ErrInvalidPacket)
		}
	case DataType:
		if p.Data == nil || !p.Destination.Valid() || !p.Data.MessageID.Valid() ||
			p.Data.CreatedAtUnixMS <= 0 || len(p.Data.Text) == 0 ||
			len(p.Data.Text) > MaxTextBytes || !utf8.ValidString(p.Data.Text) ||
			strings.ContainsRune(p.Data.Text, 0) {
			return fmt.Errorf("%w: invalid DATA", ErrInvalidPacket)
		}
	case AckType:
		if p.Ack == nil || !p.Destination.Valid() || !p.Ack.MessageID.Valid() {
			return fmt.Errorf("%w: invalid ACK", ErrInvalidPacket)
		}
	case TopologyType:
		if p.Topology == nil || p.Destination.Valid() || len(p.Topology.Announcement) == 0 ||
			len(p.Topology.Announcement) > MaxTopologyBytes {
			return fmt.Errorf("%w: invalid TOPOLOGY", ErrInvalidPacket)
		}
	default:
		return fmt.Errorf("%w: unknown type %d", ErrInvalidPacket, p.Type)
	}
	return nil
}

func Encode(p Packet) ([]byte, error) {
	if err := p.Validate(); err != nil {
		return nil, err
	}
	buf := make([]byte, 0, 128)
	buf = appendVarint(buf, 1, uint64(p.Version))
	buf = appendBytes(buf, 2, p.ID[:])
	buf = appendBytes(buf, 3, p.Origin[:])
	buf = appendBytes(buf, 4, p.Destination[:])
	buf = appendVarint(buf, 5, uint64(p.Type))
	buf = appendVarint(buf, 6, uint64(p.HopLimit))
	var body []byte
	var field protowire.Number
	switch p.Type {
	case HelloType:
		field = 7
		body = appendBytes(body, 1, []byte(p.Hello.Name))
	case DataType:
		field = 8
		body = appendBytes(body, 1, p.Data.MessageID[:])
		body = appendVarint(body, 2, uint64(p.Data.CreatedAtUnixMS))
		body = appendBytes(body, 3, []byte(p.Data.Text))
	case AckType:
		field = 9
		body = appendBytes(body, 1, p.Ack.MessageID[:])
	case TopologyType:
		field = 10
		body = appendBytes(body, 1, p.Topology.Announcement)
	}
	buf = appendBytes(buf, field, body)
	if len(buf) > MaxPacketBytes {
		return nil, ErrPacketTooLarge
	}
	return buf, nil
}

func appendVarint(dst []byte, field protowire.Number, value uint64) []byte {
	dst = protowire.AppendTag(dst, field, protowire.VarintType)
	return protowire.AppendVarint(dst, value)
}

func appendBytes(dst []byte, field protowire.Number, value []byte) []byte {
	dst = protowire.AppendTag(dst, field, protowire.BytesType)
	return protowire.AppendBytes(dst, value)
}
