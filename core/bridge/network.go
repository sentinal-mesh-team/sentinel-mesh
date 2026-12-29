package main

/*
#include <stdint.h>
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"unsafe"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/node"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/transport"
	ffitransport "github.com/sentinal-mesh-team/sentinel-mesh/core/transport/ffi"
)

// Network status: 0 OK, 1 empty (poll only), -1 invalid arguments,
// -2 not initialized, -3 invalid state, -4 queue full, -5 stale, -6 internal.
const (
	netOK            = 0
	netEmpty         = 1
	netInvalid       = -1
	netUninitialized = -2
	netState         = -3
	netQueueFull     = -4
	netStale         = -5
	netInternal      = -6
)

func networkCode(err error) C.int32_t {
	switch {
	case err == nil:
		return netOK
	case errors.Is(err, ffitransport.ErrInvalid):
		return netInvalid
	case errors.Is(err, ffitransport.ErrQueueFull):
		return netQueueFull
	case errors.Is(err, ffitransport.ErrStale):
		return netStale
	case errors.Is(err, ffitransport.ErrNotRunning), errors.Is(err, node.ErrStarted):
		return netState
	default:
		return netInternal
	}
}

//export NetworkInitialize
func NetworkInitialize() C.int32_t {
	mu.Lock()
	defer mu.Unlock()
	if database == nil {
		return netUninitialized
	}
	if network != nil {
		return netOK
	}
	adapter := ffitransport.New()
	engine, err := node.New(database, database, adapter)
	if err != nil {
		return netInternal
	}
	network, link = engine, adapter
	return netOK
}

// NetworkInitializeWithRoutes creates the Engine with a static route table.
// The JSON configuration is validated completely first; the Engine and the
// adapter are published only on success, so a rejected configuration leaves
// the bridge state untouched. Reconfiguration requires the regular Shutdown.
//
//export NetworkInitializeWithRoutes
func NetworkInitializeWithRoutes(config *C.uchar, configLen C.int32_t) C.int32_t {
	data, ok := inputBytes(unsafe.Pointer(config), configLen, networkConfigMaxBytes)
	if !ok {
		return netInvalid
	}
	return C.int32_t(initializeNetworkWithRoutes(data))
}

// initializeNetworkWithRoutes is the Go body of the static entry point,
// testable without cgo in the package tests.
func initializeNetworkWithRoutes(data []byte) int32 {
	if len(data) == 0 || len(data) > networkConfigMaxBytes {
		return netInvalid
	}
	mu.Lock()
	defer mu.Unlock()
	if database == nil {
		return netUninitialized
	}
	if network != nil {
		return netState
	}
	routes, err := staticNetworkRoutes(data)
	if err != nil {
		if errors.Is(err, errNetworkProfileRead) {
			return netInternal
		}
		return netInvalid
	}
	adapter := ffitransport.New()
	engine, err := node.NewWithRoutes(database, database, adapter, routes)
	if err != nil {
		return netInternal
	}
	network, link = engine, adapter
	return netOK
}

//export NetworkStart
func NetworkStart(session *C.uint64_t) C.int32_t {
	if session == nil {
		return netInvalid
	}
	*session = 0
	mu.Lock()
	defer mu.Unlock()
	if network == nil {
		return netUninitialized
	}
	if networkStarted {
		return netState
	}
	if err := network.Start(context.Background()); err != nil {
		return networkCode(err)
	}
	networkStarted = true
	*session = C.uint64_t(link.Session())
	return netOK
}

//export NetworkStop
func NetworkStop() C.int32_t {
	mu.Lock()
	defer mu.Unlock()
	if network == nil {
		return netUninitialized
	}
	if !networkStarted {
		return netOK
	}
	err := network.Stop()
	networkStarted = false
	return networkCode(err)
}

func inputBytes(pointer unsafe.Pointer, length C.int32_t, maximum int) ([]byte, bool) {
	if length < 0 || int(length) > maximum || (length > 0 && pointer == nil) || (length == 0 && pointer != nil) {
		return nil, false
	}
	if length == 0 {
		return nil, true
	}
	return C.GoBytes(pointer, C.int(length)), true
}

//export NetworkEmitEvent
func NetworkEmitEvent(session C.uint64_t, kind C.int32_t, connection *C.char, connectionLen C.int32_t,
	data *C.uchar, dataLen C.int32_t, failure *C.char, failureLen C.int32_t) C.int32_t {
	connBytes, ok := inputBytes(unsafe.Pointer(connection), connectionLen, 128)
	if !ok || len(connBytes) == 0 {
		return netInvalid
	}
	packet, ok := inputBytes(unsafe.Pointer(data), dataLen, protocol.MaxPacketBytes)
	if !ok {
		return netInvalid
	}
	failureBytes, ok := inputBytes(unsafe.Pointer(failure), failureLen, 512)
	if !ok {
		return netInvalid
	}
	if kind < 1 || kind > 4 || (kind == 3 && len(packet) == 0) ||
		(kind != 3 && len(packet) != 0) || (kind == 4 && len(failureBytes) == 0) ||
		(kind != 4 && len(failureBytes) != 0) {
		return netInvalid
	}
	event := transport.Event{Type: transport.EventType(kind), Connection: transport.ConnectionID(connBytes), Data: packet}
	if kind == 4 {
		event.Err = errors.New(string(failureBytes))
	}
	mu.Lock()
	defer mu.Unlock()
	if link == nil {
		return netUninitialized
	}
	return networkCode(link.Emit(uint64(session), event))
}

// NetworkPollCommand outputs are zeroed on empty/error. Caller owns non-null
// connection/data pointers and releases both through NetworkFree.
//
//export NetworkPollCommand
func NetworkPollCommand(session, id *C.uint64_t, kind *C.int32_t,
	connection **C.char, connectionLen *C.int32_t, data **C.uchar, dataLen *C.int32_t) C.int32_t {
	if session == nil || id == nil || kind == nil || connection == nil || connectionLen == nil || data == nil || dataLen == nil {
		return netInvalid
	}
	outputs := []unsafe.Pointer{unsafe.Pointer(session), unsafe.Pointer(id), unsafe.Pointer(kind),
		unsafe.Pointer(connection), unsafe.Pointer(connectionLen), unsafe.Pointer(data), unsafe.Pointer(dataLen)}
	for i := range outputs {
		for j := 0; j < i; j++ {
			if outputs[i] == outputs[j] {
				return netInvalid
			}
		}
	}
	*session, *id, *kind = 0, 0, 0
	*connection, *connectionLen, *data, *dataLen = nil, 0, nil, 0
	mu.Lock()
	defer mu.Unlock()
	if link == nil {
		return netUninitialized
	}
	command, ok := link.Poll()
	if !ok {
		return netEmpty
	}
	var allocatedConnection *C.char
	var allocatedData *C.uchar
	if command.Connection != "" {
		allocatedConnection = C.CString(string(command.Connection))
		if allocatedConnection == nil {
			_ = link.Complete(command.Session, command.ID, "out of memory")
			return netInternal
		}
	}
	if len(command.Data) > 0 {
		allocatedData = (*C.uchar)(C.CBytes(command.Data))
		if allocatedData == nil {
			C.free(unsafe.Pointer(allocatedConnection))
			_ = link.Complete(command.Session, command.ID, "out of memory")
			return netInternal
		}
	}
	*session, *id, *kind = C.uint64_t(command.Session), C.uint64_t(command.ID), C.int32_t(command.Type)
	*connection, *connectionLen = allocatedConnection, C.int32_t(len(command.Connection))
	*data, *dataLen = allocatedData, C.int32_t(len(command.Data))
	return netOK
}

//export NetworkCommandResult
func NetworkCommandResult(session, id C.uint64_t, failure *C.char, failureLen C.int32_t) C.int32_t {
	message, ok := inputBytes(unsafe.Pointer(failure), failureLen, 512)
	if !ok {
		return netInvalid
	}
	mu.Lock()
	defer mu.Unlock()
	if link == nil {
		return netUninitialized
	}
	return networkCode(link.Complete(uint64(session), uint64(id), string(message)))
}

type neighborSnapshot struct {
	NodeID         string `json:"nodeId"`
	Name           string `json:"name"`
	Connection     string `json:"connectionId"`
	LastSeenUnixMS int64  `json:"lastSeenUnixMs"`
}

//export NetworkNeighbors
func NetworkNeighbors(out **C.char) C.int32_t {
	if out == nil {
		return netInvalid
	}
	*out = nil
	mu.Lock()
	defer mu.Unlock()
	if network == nil {
		return netUninitialized
	}
	neighbors := network.Neighbors()
	items := make([]neighborSnapshot, 0, len(neighbors))
	for _, value := range neighbors {
		items = append(items, neighborSnapshot{
			NodeID: hex.EncodeToString(value.NodeID[:]), Name: value.Name,
			Connection: string(value.Connection), LastSeenUnixMS: value.LastSeen.UnixMilli(),
		})
	}
	encoded, err := json.Marshal(items)
	if err != nil {
		return netInternal
	}
	*out = C.CString(string(encoded))
	if *out == nil {
		return netInternal
	}
	return netOK
}

//export NetworkLastError
func NetworkLastError(out **C.char) C.int32_t {
	if out == nil {
		return netInvalid
	}
	*out = nil
	mu.Lock()
	defer mu.Unlock()
	if network == nil {
		return netUninitialized
	}
	var message string
	if err := network.LastError(); err != nil {
		message = err.Error()
	}
	if err := link.LastError(); err != nil {
		if message != "" {
			message += "; "
		}
		message += err.Error()
	}
	if message != "" {
		*out = C.CString(message)
		if *out == nil {
			return netInternal
		}
	}
	return netOK
}

//export NetworkFree
func NetworkFree(pointer unsafe.Pointer) { C.free(pointer) }
