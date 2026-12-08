package protocol

import (
	"fmt"

	"google.golang.org/protobuf/encoding/protowire"
)

func Decode(input []byte) (Packet, error) {
	if len(input) > MaxPacketBytes {
		return Packet{}, ErrPacketTooLarge
	}
	var packet Packet
	var seen uint16
	err := walk(input, func(field protowire.Number, kind protowire.Type, raw []byte) (int, error) {
		if field >= 1 && field <= 10 {
			bit := uint16(1) << uint(field)
			if seen&bit != 0 {
				return 0, fmt.Errorf("%w: duplicate field %d", ErrInvalidPacket, field)
			}
			seen |= bit
		}
		switch field {
		case 1, 5, 6:
			value, n, err := readVarint(kind, raw)
			if err != nil {
				return 0, err
			}
			if value > uint64(^uint32(0)) {
				return 0, fmt.Errorf("%w: field %d overflow", ErrInvalidPacket, field)
			}
			switch field {
			case 1:
				packet.Version = uint32(value)
			case 5:
				packet.Type = Type(value)
			case 6:
				packet.HopLimit = uint32(value)
			}
			return n, nil
		case 2, 3, 4:
			value, n, err := readBytes(kind, raw)
			if err != nil {
				return 0, err
			}
			expected := 32
			if field == 2 {
				expected = 16
			}
			if len(value) != expected {
				return 0, fmt.Errorf("%w: field %d ID length %d", ErrInvalidPacket, field, len(value))
			}
			switch field {
			case 2:
				copy(packet.ID[:], value)
			case 3:
				copy(packet.Origin[:], value)
			case 4:
				copy(packet.Destination[:], value)
			}
			return n, nil
		case 7, 8, 9, 10:
			value, n, err := readBytes(kind, raw)
			if err != nil {
				return 0, err
			}
			switch field {
			case 7:
				packet.Hello, err = decodeHello(value)
			case 8:
				packet.Data, err = decodeData(value)
			case 9:
				packet.Ack, err = decodeAck(value)
			case 10:
				packet.Topology, err = decodeTopology(value)
			}
			return n, err
		default:
			return skip(field, kind, raw)
		}
	})
	if err != nil {
		return Packet{}, err
	}
	if seen&0x7e != 0x7e { // fields 1 through 6 are mandatory, including destination.
		return Packet{}, fmt.Errorf("%w: missing header field", ErrInvalidPacket)
	}
	if err := packet.Validate(); err != nil {
		return Packet{}, err
	}
	return packet, nil
}

func decodeHello(raw []byte) (*Hello, error) {
	value, err := oneBytes(raw)
	if err != nil {
		return nil, err
	}
	return &Hello{Name: string(value)}, nil
}

func decodeAck(raw []byte) (*Ack, error) {
	value, err := oneBytes(raw)
	if err != nil {
		return nil, err
	}
	if len(value) != 16 {
		return nil, fmt.Errorf("%w: ACK message ID length", ErrInvalidPacket)
	}
	ack := &Ack{}
	copy(ack.MessageID[:], value)
	return ack, nil
}

func decodeTopology(raw []byte) (*Topology, error) {
	value, err := oneBytes(raw)
	if err != nil {
		return nil, err
	}
	if len(value) > MaxTopologyBytes {
		return nil, ErrPacketTooLarge
	}
	return &Topology{Announcement: append([]byte(nil), value...)}, nil
}

func oneBytes(raw []byte) ([]byte, error) {
	var value []byte
	seen := false
	err := walk(raw, func(field protowire.Number, kind protowire.Type, rest []byte) (int, error) {
		if field != 1 {
			return skip(field, kind, rest)
		}
		if seen {
			return 0, fmt.Errorf("%w: duplicate payload field", ErrInvalidPacket)
		}
		seen = true
		var n int
		var err error
		value, n, err = readBytes(kind, rest)
		return n, err
	})
	if err != nil {
		return nil, err
	}
	if !seen {
		return nil, fmt.Errorf("%w: missing payload field", ErrInvalidPacket)
	}
	return value, nil
}

func decodeData(raw []byte) (*Data, error) {
	data := &Data{}
	var seen uint8
	err := walk(raw, func(field protowire.Number, kind protowire.Type, rest []byte) (int, error) {
		if field >= 1 && field <= 3 {
			bit := uint8(1) << uint(field)
			if seen&bit != 0 {
				return 0, fmt.Errorf("%w: duplicate DATA field %d", ErrInvalidPacket, field)
			}
			seen |= bit
		}
		switch field {
		case 1, 3:
			value, n, err := readBytes(kind, rest)
			if err != nil {
				return 0, err
			}
			if field == 1 {
				if len(value) != 16 {
					return 0, fmt.Errorf("%w: DATA message ID length", ErrInvalidPacket)
				}
				copy(data.MessageID[:], value)
			} else {
				if len(value) > MaxTextBytes {
					return 0, ErrPacketTooLarge
				}
				data.Text = string(value)
			}
			return n, nil
		case 2:
			value, n, err := readVarint(kind, rest)
			data.CreatedAtUnixMS = int64(value)
			return n, err
		default:
			return skip(field, kind, rest)
		}
	})
	if err != nil {
		return nil, err
	}
	if seen&0x0e != 0x0e {
		return nil, fmt.Errorf("%w: missing DATA field", ErrInvalidPacket)
	}
	return data, nil
}

func walk(raw []byte, visit func(protowire.Number, protowire.Type, []byte) (int, error)) error {
	for len(raw) > 0 {
		field, kind, n := protowire.ConsumeTag(raw)
		if n < 0 {
			return fmt.Errorf("%w: %v", ErrMalformedWire, protowire.ParseError(n))
		}
		raw = raw[n:]
		consumed, err := visit(field, kind, raw)
		if err != nil {
			return err
		}
		if consumed < 0 || consumed > len(raw) {
			return fmt.Errorf("%w: invalid field length", ErrMalformedWire)
		}
		raw = raw[consumed:]
	}
	return nil
}

func readVarint(kind protowire.Type, raw []byte) (uint64, int, error) {
	if kind != protowire.VarintType {
		return 0, 0, fmt.Errorf("%w: wrong wire type", ErrMalformedWire)
	}
	value, n := protowire.ConsumeVarint(raw)
	if n < 0 {
		return 0, 0, fmt.Errorf("%w: %v", ErrMalformedWire, protowire.ParseError(n))
	}
	return value, n, nil
}

func readBytes(kind protowire.Type, raw []byte) ([]byte, int, error) {
	if kind != protowire.BytesType {
		return nil, 0, fmt.Errorf("%w: wrong wire type", ErrMalformedWire)
	}
	value, n := protowire.ConsumeBytes(raw)
	if n < 0 {
		return nil, 0, fmt.Errorf("%w: %v", ErrMalformedWire, protowire.ParseError(n))
	}
	return value, n, nil
}

func skip(field protowire.Number, kind protowire.Type, raw []byte) (int, error) {
	// This schema has no groups. Reject them rather than invoking the recursive
	// group decoder on an attacker-controlled frame.
	if kind == protowire.StartGroupType || kind == protowire.EndGroupType {
		return 0, fmt.Errorf("%w: protobuf groups are unsupported", ErrMalformedWire)
	}
	n := protowire.ConsumeFieldValue(field, kind, raw)
	if n < 0 {
		return 0, fmt.Errorf("%w: %v", ErrMalformedWire, protowire.ParseError(n))
	}
	return n, nil
}
