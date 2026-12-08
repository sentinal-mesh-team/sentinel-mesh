package ffi

import (
	"context"
	"errors"
	"strings"
	"sync"
	"testing"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/transport"
)

func startAdapter(t *testing.T) (*Adapter, <-chan transport.Event, uint64) {
	t.Helper()
	a := New()
	events, err := a.Start(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	session := a.Session()
	command, ok := a.Poll()
	if !ok || command.Type != StartCommand || command.Session != session {
		t.Fatalf("start command: %+v, %v", command, ok)
	}
	if err := a.Complete(session, command.ID, ""); err != nil {
		t.Fatal(err)
	}
	return a, events, session
}

func TestBoundedCommandsAndCopy(t *testing.T) {
	a, _, session := startAdapter(t)
	packet := []byte{1, 2, 3}
	for i := 0; i < QueueCapacity; i++ {
		if err := a.Send(context.Background(), "link", packet); err != nil {
			t.Fatal(err)
		}
	}
	packet[0] = 9
	if err := a.Send(context.Background(), "link", packet); !errors.Is(err, ErrQueueFull) {
		t.Fatalf("overflow: %v", err)
	}
	command, ok := a.Poll()
	if !ok || command.Type != SendCommand || command.Data[0] != 1 {
		t.Fatalf("copied command: %+v", command)
	}
	if err := a.Complete(session, command.ID, ""); err != nil {
		t.Fatal(err)
	}
	if err := a.Stop(); err != nil {
		t.Fatal(err)
	}
	command, ok = a.Poll()
	if !ok || command.Type != StopCommand {
		t.Fatalf("stop should displace unpolled sends: %+v", command)
	}
	if err := a.Complete(session, command.ID, ""); err != nil {
		t.Fatal(err)
	}
	if _, ok := a.Poll(); ok {
		t.Fatal("commands survived Stop")
	}
}

func TestEventsResultsAndSessions(t *testing.T) {
	a, events, session := startAdapter(t)
	data := []byte{4, 5}
	if err := a.Emit(session, transport.Event{Type: transport.Received, Connection: "link", Data: data}); err != nil {
		t.Fatal(err)
	}
	data[0] = 8
	if got := <-events; got.Data[0] != 4 {
		t.Fatalf("event data was reused: %v", got.Data)
	}
	if err := a.Send(context.Background(), "link", []byte{1}); err != nil {
		t.Fatal(err)
	}
	command, _ := a.Poll()
	if err := a.Complete(session, command.ID, "radio failed"); err != nil {
		t.Fatal(err)
	}
	if got := <-events; got.Type != transport.SendFailed || got.Err == nil || got.Err.Error() != "radio failed" {
		t.Fatalf("send result: %+v", got)
	}
	if a.LastError() == nil {
		t.Fatal("send failure not recorded")
	}
	if err := a.Stop(); err != nil {
		t.Fatal(err)
	}
	stop, _ := a.Poll()
	if err := a.Complete(session, stop.ID, ""); err != nil {
		t.Fatal(err)
	}
	if err := a.Emit(session, transport.Event{Type: transport.Connected, Connection: "link"}); !errors.Is(err, ErrStale) {
		t.Fatalf("late event: %v", err)
	}
	if _, err := a.Start(context.Background()); err != nil {
		t.Fatal(err)
	}
	if a.Session() == session {
		t.Fatal("session reused")
	}
	if err := a.Emit(session, transport.Event{Type: transport.Connected, Connection: "link"}); !errors.Is(err, ErrStale) {
		t.Fatalf("previous session event: %v", err)
	}
}

func TestInvalidAndEventOverflow(t *testing.T) {
	a, _, session := startAdapter(t)
	if err := a.Send(context.Background(), "", []byte{1}); !errors.Is(err, ErrInvalid) {
		t.Fatal(err)
	}
	if err := a.Emit(session, transport.Event{Type: transport.Received, Connection: "link"}); !errors.Is(err, ErrInvalid) {
		t.Fatal(err)
	}
	if err := a.Emit(session, transport.Event{Type: transport.Connected, Connection: transport.ConnectionID(strings.Repeat("a", 129))}); !errors.Is(err, ErrInvalid) {
		t.Fatal(err)
	}
	for i := 0; i < QueueCapacity; i++ {
		if err := a.Emit(session, transport.Event{Type: transport.Connected, Connection: "link"}); err != nil {
			t.Fatal(err)
		}
	}
	if err := a.Emit(session, transport.Event{Type: transport.Connected, Connection: "link"}); !errors.Is(err, ErrQueueFull) {
		t.Fatalf("event overflow: %v", err)
	}
	if a.LastError() == nil {
		t.Fatal("overflow not recorded")
	}
}

func TestConcurrentQueueAccess(t *testing.T) {
	a, _, session := startAdapter(t)
	var workers sync.WaitGroup
	for i := 0; i < 8; i++ {
		workers.Add(1)
		go func() {
			defer workers.Done()
			for j := 0; j < 100; j++ {
				_ = a.Send(context.Background(), "link", []byte{1})
				if command, ok := a.Poll(); ok {
					_ = a.Complete(command.Session, command.ID, "")
				}
			}
		}()
	}
	workers.Wait()
	if a.Session() != session {
		t.Fatal("session changed under contention")
	}
	if err := a.Stop(); err != nil {
		t.Fatal(err)
	}
}

func TestRapidRestartOrdersStopAndRejectsUnpolledResult(t *testing.T) {
	a := New()
	if _, err := a.Start(context.Background()); err != nil {
		t.Fatal(err)
	}
	if err := a.Stop(); err != nil {
		t.Fatal(err)
	}
	if _, err := a.Start(context.Background()); err != nil {
		t.Fatal(err)
	}
	stop, ok := a.Poll()
	if !ok || stop.Type != StopCommand || stop.Session != 1 {
		t.Fatalf("old STOP must precede new START: %+v", stop)
	}
	start, ok := a.Poll()
	if !ok || start.Type != StartCommand || start.Session != 2 {
		t.Fatalf("new START: %+v", start)
	}
	if err := a.Complete(start.Session, start.ID, ""); err != nil {
		t.Fatal(err)
	}
	if err := a.Complete(stop.Session, stop.ID, ""); err != nil {
		t.Fatal(err)
	}
	if err := a.Send(context.Background(), "link", []byte{1}); err != nil {
		t.Fatal(err)
	}
	// The transport must not acknowledge a command it has not polled.
	if err := a.Complete(2, a.nextID, ""); !errors.Is(err, ErrStale) {
		t.Fatalf("unpolled result: %v", err)
	}
}
