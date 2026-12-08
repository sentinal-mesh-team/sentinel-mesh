package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"encoding/hex"
	"errors"
	"sync"
	"unsafe"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/node"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/repository"
	ffitransport "github.com/sentinal-mesh-team/sentinel-mesh/core/transport/ffi"
)

var (
	mu             sync.Mutex
	database       *repository.Database
	network        *node.Engine
	link           *ffitransport.Adapter
	networkStarted bool
)

//export Initialize
func Initialize(path *C.char) C.int {
	if path == nil {
		return 1
	}
	return C.int(initialize(C.GoString(path)))
}

func initialize(path string) int {
	mu.Lock()
	defer mu.Unlock()

	if database != nil {
		return 2
	}

	db, err := repository.Open(path)

	if err != nil {
		return 3
	}
	if _, err := db.EnsureLocalProfile(context.Background()); err != nil {
		db.Close()
		return 3
	}

	database = db
	return 0
}

//export Shutdown
func Shutdown() C.int {
	return C.int(shutdown())
}

func shutdown() int {
	mu.Lock()
	defer mu.Unlock()
	if database == nil {
		return 0
	}
	if network != nil {
		if err := network.Stop(); err != nil {
			return 1
		}
		network = nil
		link = nil
		networkStarted = false
	}
	if err := database.Close(); err != nil {
		return 1
	}
	database = nil
	return 0
}

// GetLocalProfile returns allocated UTF-8 strings. The caller owns both and
// must release them with FreeCString. Outputs are nil on every failure.
//
//export GetLocalProfile
func GetLocalProfile(id, name **C.char) C.int {
	if id == nil || name == nil {
		return 1
	}
	*id, *name = nil, nil
	if id == name {
		return 1
	}
	mu.Lock()
	defer mu.Unlock()
	if database == nil {
		return 2
	}
	profile, err := database.LocalProfile(context.Background())
	if err != nil {
		return 4
	}
	*id = C.CString(hex.EncodeToString(profile.ID[:]))
	if *id == nil {
		return 5
	}
	*name = C.CString(profile.Name)
	if *name == nil {
		C.free(unsafe.Pointer(*id))
		*id = nil
		return 5
	}
	return 0
}

//export UpdateLocalName
func UpdateLocalName(name *C.char) C.int {
	if name == nil {
		return 1
	}
	mu.Lock()
	defer mu.Unlock()
	if database == nil {
		return 2
	}
	_, err := database.UpdateLocalName(context.Background(), C.GoString(name))
	if errors.Is(err, repository.ErrInvalidName) {
		return 3
	}
	if err != nil {
		return 4
	}
	return 0
}

//export FreeCString
func FreeCString(value *C.char) {
	C.free(unsafe.Pointer(value))
}

func main() {}
