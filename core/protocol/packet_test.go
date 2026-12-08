package protocol

import (
	"bytes"
	"errors"
	"reflect"
	"strings"
	"testing"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"google.golang.org/protobuf/encoding/protowire"
)

func samplePacket(kind Type) Packet {
	p := Packet{
		Version: Version,
		ID:      PacketID{1}, Origin: identity.NodeID{2},
		Destination: identity.NodeID{3}, Type: kind, HopLimit: 4,
	}
	switch kind {
	case HelloType:
		p.Destination = identity.NodeID{}
		p.HopLimit = 1
		p.Hello = &Hello{Name: "Узел Б"}
	case DataType:
		p.Data = &Data{MessageID: MessageID{4}, CreatedAtUnixMS: 1760000000000, Text: "Привет, сосед!"}
	case AckType:
		p.Ack = &Ack{MessageID: MessageID{4}}
	case TopologyType:
		p.Destination = identity.NodeID{}
		p.Topology = &Topology{Announcement: []byte{1, 2, 3}}
	}
	return p
}

func TestPacketRoundTrip(t *testing.T) {
	for _, kind := range []Type{HelloType, DataType, AckType, TopologyType} {
		t.Run(string(rune('0'+kind)), func(t *testing.T) {
			want := samplePacket(kind)
			wire, err := Encode(want)
			if err != nil {
				t.Fatal(err)
			}
			got, err := Decode(wire)
			if err != nil {
				t.Fatal(err)
			}
			if !reflect.DeepEqual(got, want) {
				t.Fatalf("round-trip changed packet: got %+v, want %+v", got, want)
			}
			field, kind, n := protowire.ConsumeTag(wire)
			if n < 0 || field != 1 || kind != protowire.VarintType {
				t.Fatalf("not protobuf field 1: %x", wire)
			}
		})
	}
}

func TestPacketValidation(t *testing.T) {
	valid := samplePacket(HelloType)
	for name, mutate := range map[string]func(*Packet){
		"version":       func(p *Packet) { p.Version = 99 },
		"packet ID":     func(p *Packet) { p.ID = PacketID{} },
		"origin ID":     func(p *Packet) { p.Origin = identity.NodeID{} },
		"destination":   func(p *Packet) { p.Destination = identity.NodeID{9} },
		"hop limit":     func(p *Packet) { p.HopLimit = MaxHopLimit + 1 },
		"unknown type":  func(p *Packet) { p.Type = 99 },
		"wrong payload": func(p *Packet) { p.Type = DataType },
		"two payloads":  func(p *Packet) { p.Ack = &Ack{MessageID: MessageID{1}} },
		"bad name":      func(p *Packet) { p.Hello.Name = " " },
	} {
		t.Run(name, func(t *testing.T) {
			p := valid
			p.Hello = &Hello{Name: valid.Hello.Name}
			mutate(&p)
			if _, err := Encode(p); err == nil {
				t.Fatal("accepted invalid packet")
			}
		})
	}
	data := samplePacket(DataType)
	data.Data.Text = strings.Repeat("x", MaxTextBytes+1)
	if _, err := Encode(data); !errors.Is(err, ErrInvalidPacket) {
		t.Fatalf("oversized text: %v", err)
	}
}

func TestDecodeRejectsInvalidInput(t *testing.T) {
	wire, err := Encode(samplePacket(HelloType))
	if err != nil {
		t.Fatal(err)
	}
	copyWire := func() []byte { return append([]byte(nil), wire...) }
	for name, test := range map[string]struct {
		data []byte
		want error
	}{
		"oversized": {make([]byte, MaxPacketBytes+1), ErrPacketTooLarge},
		"truncated": {[]byte{0x0a, 0xff}, ErrMalformedWire},
		"group":     {[]byte{0x5b, 0x5c}, ErrMalformedWire},
		"empty":     {nil, ErrInvalidPacket},
	} {
		t.Run(name, func(t *testing.T) {
			if _, err := Decode(test.data); !errors.Is(err, test.want) {
				t.Fatalf("got %v, want %v", err, test.want)
			}
		})
	}
	version := copyWire()
	version[1] = 2
	if _, err := Decode(version); !errors.Is(err, ErrUnsupportedVersion) {
		t.Fatalf("unknown version: %v", err)
	}
	packetID := copyWire()
	clear(packetID[4:20])
	if _, err := Decode(packetID); !errors.Is(err, ErrInvalidPacket) {
		t.Fatalf("zero packet ID: %v", err)
	}
	originID := copyWire()
	clear(originID[22:54])
	if _, err := Decode(originID); !errors.Is(err, ErrInvalidPacket) {
		t.Fatalf("zero origin ID: %v", err)
	}
	unknownType := copyWire()
	index := bytes.Index(unknownType, []byte{0x28, 0x01})
	if index < 0 {
		t.Fatal("type field not found")
	}
	unknownType[index+1] = 99
	if _, err := Decode(unknownType); !errors.Is(err, ErrInvalidPacket) {
		t.Fatalf("unknown type: %v", err)
	}
	wrongPayload := copyWire()
	wrongPayload[index+1] = byte(DataType)
	if _, err := Decode(wrongPayload); !errors.Is(err, ErrInvalidPacket) {
		t.Fatalf("wrong payload: %v", err)
	}
	duplicate := append(copyWire(), 0x08, 0x01)
	if _, err := Decode(duplicate); !errors.Is(err, ErrInvalidPacket) {
		t.Fatalf("duplicate field: %v", err)
	}
}

func TestRandomIDs(t *testing.T) {
	first, err := NewPacketID()
	if err != nil || !first.Valid() {
		t.Fatalf("packet ID: %v", err)
	}
	second, err := NewPacketID()
	if err != nil || first == second {
		t.Fatalf("repeated packet ID: %v", err)
	}
	message, err := NewMessageID()
	if err != nil || !message.Valid() {
		t.Fatalf("message ID: %v", err)
	}
}

func FuzzDecodeDoesNotPanic(f *testing.F) {
	valid, err := Encode(samplePacket(HelloType))
	if err != nil {
		f.Fatal(err)
	}
	f.Add(valid)
	f.Add([]byte{})
	f.Add([]byte{0xff, 0x80, 0x00})
	f.Fuzz(func(t *testing.T, data []byte) {
		_, _ = Decode(data)
	})
}
