// Package ffi provides bounded, polling-based transport queues for the C ABI.
package ffi

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"sync"
	"unicode/utf8"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/transport"
)

const QueueCapacity = 128

var (
	ErrNotRunning = errors.New("FFI transport is not running")
	ErrQueueFull  = errors.New("FFI transport queue full")
	ErrStale      = errors.New("stale session or command")
	ErrInvalid    = errors.New("invalid transport argument")
)

type CommandType uint8

const (
	StartCommand CommandType = iota + 1
	StopCommand
	SendCommand
)

type Command struct {
	Type       CommandType
	Session    uint64
	ID         uint64
	Connection transport.ConnectionID
	Data       []byte
}

// Adapter is shared by the Engine and the FFI bridge. Calls never wait for
// platform work; a successful Send only means that a command was queued.
type Adapter struct {
	mu       sync.Mutex
	running  bool
	session  uint64
	nextID   uint64
	events   chan transport.Event
	commands []Command
	pending  map[uint64]Command
	lastErr  error
}

func New() *Adapter { return &Adapter{pending: make(map[uint64]Command)} }

func (a *Adapter) Start(context.Context) (<-chan transport.Event, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.running {
		return nil, ErrNotRunning
	}
	// Retain earlier STOP commands so a rapid restart cannot start the radio
	// before the platform has seen the preceding stop. Unpolled old work is stale.
	kept := a.commands[:0]
	for _, command := range a.commands {
		if command.Type == StopCommand {
			kept = append(kept, command)
		} else {
			delete(a.pending, command.ID)
		}
	}
	a.commands = kept
	for id, command := range a.pending {
		if command.Type == SendCommand {
			delete(a.pending, id)
		}
	}
	if len(a.pending) >= QueueCapacity || len(a.commands) >= QueueCapacity {
		a.lastErr = ErrQueueFull
		return nil, ErrQueueFull
	}
	a.session++
	a.running = true
	a.events = make(chan transport.Event, QueueCapacity)
	a.lastErr = nil
	a.enqueue(Command{Type: StartCommand, Session: a.session})
	return a.events, nil
}

func (a *Adapter) Send(_ context.Context, connection transport.ConnectionID, data []byte) error {
	if !validConnection(connection) || len(data) == 0 || len(data) > protocol.MaxPacketBytes {
		return ErrInvalid
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	if !a.running {
		return ErrNotRunning
	}
	if len(a.pending) >= QueueCapacity || len(a.commands) >= QueueCapacity {
		a.lastErr = ErrQueueFull
		return ErrQueueFull
	}
	a.enqueue(Command{Type: SendCommand, Session: a.session, Connection: connection, Data: append([]byte(nil), data...)})
	return nil
}

func (a *Adapter) Stop() error {
	a.mu.Lock()
	defer a.mu.Unlock()
	if !a.running {
		return nil
	}
	a.running = false
	// An unpolled SEND is no longer useful. Reserve room for STOP even if the
	// platform has not polled the bounded queue yet.
	kept := a.commands[:0]
	for _, command := range a.commands {
		if command.Session == a.session && command.Type != StopCommand {
			delete(a.pending, command.ID)
			continue
		}
		kept = append(kept, command)
	}
	a.commands = kept
	for id, command := range a.pending {
		if command.Session == a.session && command.Type == SendCommand {
			delete(a.pending, id)
		}
	}
	if len(a.commands) >= QueueCapacity || len(a.pending) >= QueueCapacity {
		a.lastErr = ErrQueueFull
		return ErrQueueFull
	}
	a.enqueue(Command{Type: StopCommand, Session: a.session})
	return nil
}

func (a *Adapter) enqueue(command Command) {
	a.nextID++
	command.ID = a.nextID
	a.commands = append(a.commands, command)
	a.pending[command.ID] = command
}

// Poll distinguishes an empty queue from an error without blocking.
func (a *Adapter) Poll() (Command, bool) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if len(a.commands) == 0 {
		return Command{}, false
	}
	command := a.commands[0]
	a.commands[0] = Command{}
	a.commands = a.commands[1:]
	return command, true
}

// Complete records physical command completion. A successful SEND is not a
// delivery receipt; a failed SEND becomes the Engine's SendFailed event.
func (a *Adapter) Complete(session, id uint64, failure string) error {
	a.mu.Lock()
	defer a.mu.Unlock()
	command, ok := a.pending[id]
	if !ok || command.Session != session ||
		(command.Type == SendCommand && (!a.running || session != a.session)) {
		return ErrStale
	}
	for _, queued := range a.commands {
		if queued.ID == id {
			return ErrStale // A result is valid only after the platform polls it.
		}
	}
	if failure != "" && !validError(failure) {
		return ErrInvalid
	}
	delete(a.pending, id)
	if failure == "" {
		return nil
	}
	a.lastErr = fmt.Errorf("transport command %d failed: %s", id, failure)
	if command.Type == SendCommand {
		select {
		case a.events <- transport.Event{Type: transport.SendFailed, Connection: command.Connection, Err: errors.New(failure)}:
		default:
			a.lastErr = ErrQueueFull
			return ErrQueueFull
		}
	}
	return nil
}

// Emit transfers ownership of a copied packet to the Engine event channel.
func (a *Adapter) Emit(session uint64, event transport.Event) error {
	if !validConnection(event.Connection) || event.Type < transport.Connected || event.Type > transport.SendFailed ||
		(event.Type == transport.Received && (len(event.Data) == 0 || len(event.Data) > protocol.MaxPacketBytes)) ||
		(event.Type == transport.SendFailed && (event.Err == nil || !validError(event.Err.Error()))) {
		return ErrInvalid
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	if !a.running || session != a.session {
		return ErrStale
	}
	event.Data = append([]byte(nil), event.Data...)
	select {
	case a.events <- event:
		return nil
	default:
		a.lastErr = ErrQueueFull
		return ErrQueueFull
	}
}

func (a *Adapter) LastError() error {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.lastErr
}

func (a *Adapter) Session() uint64 {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.session
}

func validConnection(id transport.ConnectionID) bool {
	value := string(id)
	return len(value) > 0 && len(value) <= 128 && utf8.ValidString(value) && !strings.ContainsRune(value, 0)
}

func validError(value string) bool {
	return len(value) > 0 && len(value) <= 512 && utf8.ValidString(value) && !strings.ContainsRune(value, 0)
}
