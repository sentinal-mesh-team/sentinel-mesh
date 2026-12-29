package node

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"sort"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/repository"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/transport"
)

// transitBatchSize ограничивает порцию выгрузки очереди: чтение идёт
// курсором по seq, чтобы обработчик не выбирал первую страницу бесконечно,
// пока ACK и новые события ждут в том же цикле.
const transitBatchSize = 16

// TransitStore — граница очереди транзитных сообщений Engine'а. Реализация
// (repository.TransitQueue) владеет сроком, квотой и часами; Engine только
// ставит подготовленный DATA и выгружает готовые записи адресату.
type TransitStore interface {
	// EnqueueForForwarding сохраняет сообщение и метаданные подготовленного
	// DATA одной транзакцией. Повтор того же сообщения возвращает прежнюю
	// запись с её сроком и сохранённым бюджетом.
	EnqueueForForwarding(
		ctx context.Context, message repository.TransitMessage, meta repository.TransitMeta,
	) (repository.TransitEntry, bool, error)

	// ReadyForForwarding возвращает порцию готовых к отправке записей
	// адресата строго после курсора afterSeq.
	ReadyForForwarding(
		ctx context.Context, destination identity.NodeID, afterSeq int64, limit int,
	) ([]repository.ForwardingEntry, error)

	// ReadyEntry повторно получает одну запись непосредственно перед
	// отправкой: запись возвращается, только если срок ещё не истёк.
	ReadyEntry(
		ctx context.Context, destination identity.NodeID, seq int64,
	) (repository.ForwardingEntry, bool, error)
}

// NewWithTransitQueue включает хранение транзитных DATA: при недоступном
// следующем узле пакет фиксируется в очереди и выгружается после первого
// HELLO соединения. New и NewWithRoutes сохраняют прежнее поведение без
// очереди; на стенде очередь подключается только к транзитному узлу.
func NewWithTransitQueue(
	source ProfileSource, store MessageStore, link transport.Transport,
	routes map[identity.NodeID]Route, transit TransitStore,
) (*Engine, error) {
	engine, err := NewWithRoutes(source, store, link, routes)
	if err != nil {
		return nil, err
	}
	if transit == nil {
		return nil, errors.New("transit store is required")
	}
	engine.transit = transit
	return engine, nil
}

// enqueueTransitData фиксирует транзитный DATA: проверка маршрута, один
// расход бюджета перед сохранением (входящий бюджет 1 пересылку
// прекращает), атомарная постановка с метаданными и затем немедленная
// попытка отправки, если следующий узел доступен. Ошибки очереди и квоты
// остаются наблюдаемыми через LastError.
func (e *Engine) enqueueTransitData(
	ctx context.Context, peer identity.NodeID, packet protocol.Packet,
) {
	route, known := e.routes[packet.Destination]
	if !known {
		e.record(fmt.Errorf("%w: %s", ErrNoRoute, formatID(packet.Destination)))
		return
	}
	if route.NextHop == peer {
		e.record(fmt.Errorf("%w: %s via %s", ErrRoutingLoop, formatID(packet.Destination), formatID(peer)))
		return
	}
	if packet.HopLimit <= 1 {
		e.record(fmt.Errorf("%w: %s", ErrHopLimitExhausted, formatID(packet.Destination)))
		return
	}
	if _, _, err := e.transit.EnqueueForForwarding(ctx, repository.TransitMessage{
		OriginID:        packet.Origin,
		DestinationID:   packet.Destination,
		MessageID:       packet.Data.MessageID,
		Text:            packet.Data.Text,
		CreatedAtUnixMS: packet.Data.CreatedAtUnixMS,
	}, repository.TransitMeta{
		PacketID: packet.ID, HopLimit: packet.HopLimit - 1, PrevNode: peer,
	}); err != nil {
		e.record(fmt.Errorf("enqueue transit DATA: %w", err))
		return
	}
	e.unloadTo(ctx, packet.Destination)
}

// unloadRoutesTo выгружает очереди всех адресатов, маршрут которых идёт
// через только что идентифицированного соседа.
func (e *Engine) unloadRoutesTo(ctx context.Context, peer identity.NodeID) {
	destinations := make([]identity.NodeID, 0, len(e.routes))
	for destination, route := range e.routes {
		if route.NextHop == peer {
			destinations = append(destinations, destination)
		}
	}
	sort.Slice(destinations, func(i, j int) bool {
		return bytes.Compare(destinations[i][:], destinations[j][:]) < 0
	})
	for _, destination := range destinations {
		e.unloadTo(ctx, destination)
	}
}

// unloadTo отправляет готовые записи очереди адресату по курсору seq.
// Отсутствующий сосед ничего не делает: записи остаются в очереди. Ошибка
// отправки прекращает проход, сохраняя неотправленные записи.
func (e *Engine) unloadTo(ctx context.Context, destination identity.NodeID) {
	route, known := e.routes[destination]
	if !known {
		return
	}
	connection, known := e.LinkFor(route.NextHop)
	if !known {
		return
	}
	var cursor int64 = 0
	for {
		batch, err := e.transit.ReadyForForwarding(ctx, destination, cursor, transitBatchSize)
		if err != nil {
			e.record(fmt.Errorf("read transit queue for %s: %w", formatID(destination), err))
			return
		}
		if len(batch) == 0 {
			return
		}
		for _, stale := range batch {
			// Готовность проверяется Repository непосредственно перед
			// каждой отправкой: запись из порции могла истечь, пока
			// отправлялась предыдущая.
			entry, ready, err := e.transit.ReadyEntry(ctx, destination, stale.Seq)
			if err != nil {
				e.record(fmt.Errorf("re-read transit queue for %s: %w", formatID(destination), err))
				return
			}
			if route.NextHop == entry.Meta.PrevNode {
				e.record(fmt.Errorf("%w: %s via %s",
					ErrRoutingLoop, formatID(destination), formatID(entry.Meta.PrevNode)))
			} else if ready {
				if err := sendPreparedTransit(ctx, e.transport, connection, entry); err != nil {
					e.record(fmt.Errorf("send queued DATA on %q: %w", connection, err))
					return
				}
			}
			cursor = stale.Seq
		}
		if len(batch) < transitBatchSize {
			return
		}
	}
}

// sendPreparedTransit отправляет уже подготовленный DATA: пакет собирается с
// сохранённым PacketID и оставшимся бюджетом переходов, без нового расхода
// бюджета и без создания нового пакета.
func sendPreparedTransit(
	ctx context.Context, link transport.Transport, connection transport.ConnectionID,
	entry repository.ForwardingEntry,
) error {
	frame, err := protocol.Encode(protocol.Packet{
		Version: protocol.Version, ID: entry.Meta.PacketID, Origin: entry.OriginID,
		Destination: entry.DestinationID, Type: protocol.DataType,
		HopLimit: entry.Meta.HopLimit,
		Data: &protocol.Data{
			MessageID:       entry.MessageID,
			CreatedAtUnixMS: entry.CreatedAtUnixMS,
			Text:            entry.Text,
		},
	})
	if err != nil {
		return fmt.Errorf("encode queued DATA: %w", err)
	}
	return link.Send(ctx, connection, frame)
}
