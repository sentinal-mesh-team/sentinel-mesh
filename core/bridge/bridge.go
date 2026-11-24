package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"sync"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/repository"
)

var (
	mu       sync.Mutex
	database *repository.Database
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
	if err := database.Close(); err != nil {
		return 1
	}
	database = nil
	return 0
}

func main() {}
