package main

import (
	"bytes"
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/node"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
)

// Статическая конфигурация стенда локальна для процесса: она разбирается
// один раз при создании Engine, не сохраняется в SQLite и не меняется во
// время работы. Другая таблица требует штатного Shutdown и нового открытия.
const (
	networkConfigVersion   = 1
	networkConfigMaxBytes  = 16_384
	networkConfigMaxRoutes = 64
)

// errNetworkProfileRead отделяет недостижимую с корректной БД ошибку чтения
// открытого профиля (код -6) от неверных значений конфигурации (код -1).
var errNetworkProfileRead = errors.New("read local profile")

type networkRouteJSON struct {
	Destination *string `json:"destination"`
	NextHop     *string `json:"nextHop"`
	HopLimit    *uint32 `json:"hopLimit"`
}

type networkConfigJSON struct {
	Version     *int                `json:"version"`
	LocalNodeID *string             `json:"localNodeId"`
	Routes      *[]networkRouteJSON `json:"routes"`
}

// parseNetworkConfig разбирает и проверяет всю таблицу до любых изменений
// состояния Engine. Каждая ошибка возвращается одним значением; код ABI
// выбирает вызывающий.
func parseNetworkConfig(data []byte) (identity.NodeID, map[identity.NodeID]node.Route, error) {
	if len(data) == 0 {
		return identity.NodeID{}, nil, errors.New("empty configuration")
	}
	decoder := json.NewDecoder(bytes.NewReader(data))
	decoder.DisallowUnknownFields()
	var config networkConfigJSON
	if err := decoder.Decode(&config); err != nil {
		return identity.NodeID{}, nil, fmt.Errorf("decode configuration: %w", err)
	}
	var trailing any
	if err := decoder.Decode(&trailing); err == nil {
		return identity.NodeID{}, nil, errors.New("unexpected data after the configuration object")
	} else if !errors.Is(err, io.EOF) {
		return identity.NodeID{}, nil, fmt.Errorf("unexpected data after the configuration object: %w", err)
	}
	if config.Version == nil || *config.Version != networkConfigVersion {
		return identity.NodeID{}, nil, fmt.Errorf("unsupported version, exactly %d is required", networkConfigVersion)
	}
	if config.LocalNodeID == nil {
		return identity.NodeID{}, nil, errors.New("localNodeId is required")
	}
	if config.Routes == nil || len(*config.Routes) < 1 || len(*config.Routes) > networkConfigMaxRoutes {
		return identity.NodeID{}, nil, fmt.Errorf("routes must contain 1 to %d entries", networkConfigMaxRoutes)
	}
	localID, err := parseNodeIDString(*config.LocalNodeID)
	if err != nil {
		return identity.NodeID{}, nil, fmt.Errorf("localNodeId: %w", err)
	}
	routes := make(map[identity.NodeID]node.Route, len(*config.Routes))
	for index, entry := range *config.Routes {
		if entry.Destination == nil || entry.NextHop == nil {
			return identity.NodeID{}, nil, fmt.Errorf("route %d: destination and nextHop are required", index)
		}
		destination, err := parseNodeIDString(*entry.Destination)
		if err != nil {
			return identity.NodeID{}, nil, fmt.Errorf("route %d destination: %w", index, err)
		}
		nextHop, err := parseNodeIDString(*entry.NextHop)
		if err != nil {
			return identity.NodeID{}, nil, fmt.Errorf("route %d nextHop: %w", index, err)
		}
		if entry.HopLimit == nil || *entry.HopLimit < 1 || *entry.HopLimit > protocol.MaxHopLimit {
			return identity.NodeID{}, nil, fmt.Errorf(
				"route %d hopLimit: integer 1 to %d is required", index, protocol.MaxHopLimit)
		}
		if destination == localID {
			return identity.NodeID{}, nil, fmt.Errorf("route %d destination is the local node", index)
		}
		if nextHop == localID {
			return identity.NodeID{}, nil, fmt.Errorf("route %d nextHop is the local node", index)
		}
		if _, duplicate := routes[destination]; duplicate {
			return identity.NodeID{}, nil, fmt.Errorf("route %d repeats destination %s", index, destination)
		}
		routes[destination] = node.Route{NextHop: nextHop, HopLimit: *entry.HopLimit}
	}
	return localID, routes, nil
}

// parseNodeIDString принимает ровно 64 hex-символа любого регистра,
// образующие ненулевой NodeID.
func parseNodeIDString(value string) (identity.NodeID, error) {
	var id identity.NodeID
	if len(value) != 2*len(id) {
		return id, errors.New("must be exactly 64 hex characters")
	}
	raw, err := hex.DecodeString(value)
	if err != nil {
		return id, errors.New("must be exactly 64 hex characters")
	}
	copy(id[:], raw)
	if !id.Valid() {
		return id, errors.New("must not be all zero bytes")
	}
	return id, nil
}

// staticNetworkRoutes сверяет конфигурацию с открытым профилем и собирает
// таблицу Engine. Чтение профиля — единственное обращение к базе.
func staticNetworkRoutes(data []byte) (map[identity.NodeID]node.Route, error) {
	localID, routes, err := parseNetworkConfig(data)
	if err != nil {
		return nil, err
	}
	profile, err := database.LocalProfile(context.Background())
	if err != nil {
		return nil, fmt.Errorf("%w: %w", errNetworkProfileRead, err)
	}
	if profile.ID != localID {
		return nil, fmt.Errorf(
			"localNodeId %s does not match the open profile %s", localID, profile.ID)
	}
	return routes, nil
}
