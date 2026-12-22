package repository

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"math"
	"time"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
)

// Ошибки очереди различимы через errors.Is: явная валидация входов и
// настроек, конфликт содержимого под занятым ключом и заполненная квота.
var (
	ErrTransitInvalid       = errors.New("недопустимое обращение к очереди транзитных сообщений")
	ErrTransitConflict      = errors.New("конфликт содержимого транзитного сообщения")
	ErrTransitQuotaExceeded = errors.New("очередь транзитных сообщений заполнена")
)

// TransitQueueOptions задаёт срок хранения, квоту и источник времени.
// Рабочих значений по умолчанию нет: их выбор — отдельное решение этапа
// подключения к Engine; часы подменяются в тестах.
type TransitQueueOptions struct {
	TTL         time.Duration
	MaxMessages int
	Now         func() time.Time
}

// TransitMessage — принятое сообщение: узел хранит его для адресата, пока
// тот недоступен. Постановка в очередь не означает доставку и не создаёт ACK.
type TransitMessage struct {
	OriginID        identity.NodeID
	DestinationID   identity.NodeID
	MessageID       protocol.MessageID
	Text            string
	CreatedAtUnixMS int64
}

// TransitEntry — сохранённая запись с её постоянными временами постановки
// и истечения; seq задаёт порядок в порядке постановки.
type TransitEntry struct {
	TransitMessage
	Seq              int64
	EnqueuedAtUnixMS int64
	ExpiresAtUnixMS  int64
}

// TransitMeta — постоянные метаданные пересылки подготовленного исходящего
// DATA: исходный PacketID, оставшийся бюджет переходов (уже уменьшенный на
// транзитном узле) и NodeID предыдущего узла для проверки возврата назад.
type TransitMeta struct {
	PacketID protocol.PacketID
	HopLimit uint32
	PrevNode identity.NodeID
}

// ForwardingEntry — запись очереди с метаданными пересылки, готовая к
// отправке адресату.
type ForwardingEntry struct {
	TransitEntry
	Meta TransitMeta
}

// TransitQueue хранит транзитные сообщения в таблице transit_messages той же
// базы, отдельной от истории чата. Очередь не владеет соединением: закрывает
// базу её первоначальный владелец, фоновые горутины не нужны — существующий
// SetMaxOpenConns(1) сериализует операции через один Database.
type TransitQueue struct {
	db          *Database
	ttlMillis   int64
	maxMessages int
	now         func() time.Time
}

// NewTransitQueue проверяет настройки и возвращает очередь поверх базы.
func NewTransitQueue(db *Database, options TransitQueueOptions) (*TransitQueue, error) {
	if db == nil {
		return nil, fmt.Errorf("%w: база не передана", ErrTransitInvalid)
	}
	if options.TTL < time.Millisecond {
		return nil, fmt.Errorf("%w: срок хранения %v меньше миллисекунды",
			ErrTransitInvalid, options.TTL)
	}
	if options.MaxMessages <= 0 {
		return nil, fmt.Errorf("%w: квота %d не положительна",
			ErrTransitInvalid, options.MaxMessages)
	}
	now := options.Now
	if now == nil {
		now = time.Now
	}
	return &TransitQueue{
		db:          db,
		ttlMillis:   int64(options.TTL / time.Millisecond),
		maxMessages: options.MaxMessages,
		now:         now,
	}, nil
}

func (m TransitMessage) validate() error {
	if !m.OriginID.Valid() || !m.DestinationID.Valid() {
		return fmt.Errorf("%w: нулевой идентификатор участника", ErrTransitInvalid)
	}
	if !m.MessageID.Valid() {
		return fmt.Errorf("%w: нулевой идентификатор сообщения", ErrTransitInvalid)
	}
	if !ValidChatText(m.Text) {
		return fmt.Errorf("%w: недопустимый текст сообщения", ErrTransitInvalid)
	}
	if m.CreatedAtUnixMS <= 0 {
		return fmt.Errorf("%w: время создания %d не положительно",
			ErrTransitInvalid, m.CreatedAtUnixMS)
	}
	return nil
}

const transitColumns = `seq, origin_id, destination_id, message_id, text,
	created_at, enqueued_at, expires_at`

func scanTransitEntry(row interface {
	Scan(dest ...any) error
}) (TransitEntry, error) {
	var entry TransitEntry
	var origin, destination, messageID []byte
	if err := row.Scan(&entry.Seq, &origin, &destination, &messageID, &entry.Text,
		&entry.CreatedAtUnixMS, &entry.EnqueuedAtUnixMS, &entry.ExpiresAtUnixMS); err != nil {
		return TransitEntry{}, err
	}
	if len(origin) != len(entry.OriginID) || len(destination) != len(entry.DestinationID) ||
		len(messageID) != len(entry.MessageID) {
		return TransitEntry{}, fmt.Errorf("%w: длина идентификаторов в базе", ErrTransitInvalid)
	}
	copy(entry.OriginID[:], origin)
	copy(entry.DestinationID[:], destination)
	copy(entry.MessageID[:], messageID)
	return entry, nil
}

// Enqueue сохраняет сообщение для недоступного адресата. Повтор того же
// (origin, messageID) с тем же содержимым возвращает прежнюю запись с её
// исходными временами — в том числе после перезапуска, смены TTL или истечения
// срока; несовпадающее содержимое отклоняется без перезаписи. Для новой записи
// квота проверяется атомарно по всем строкам таблицы, включая просроченные;
// существующие записи не вытесняются, а дубликат принимается и при заполненной
// очереди.
func (q *TransitQueue) Enqueue(
	ctx context.Context, message TransitMessage,
) (TransitEntry, bool, error) {
	return q.enqueue(ctx, message, nil)
}

// EnqueueForForwarding сохраняет сообщение и метаданные подготовленного
// DATA одной транзакцией, переиспользуя проверки содержимого, дедупликацию
// и квоту обычной постановки. Дубликат сохраняет первоначальные времена и
// исходный PacketID; бюджет только уменьшается до меньшего значения,
// узел-отправитель обновляется. Метаданные версии 3 не придумываются:
// без них запись автоматически не отправляется.
func (q *TransitQueue) EnqueueForForwarding(
	ctx context.Context, message TransitMessage, meta TransitMeta,
) (TransitEntry, bool, error) {
	if meta.HopLimit == 0 {
		return TransitEntry{}, false, fmt.Errorf("%w: бюджет переходов 0", ErrTransitInvalid)
	}
	if !meta.PrevNode.Valid() {
		return TransitEntry{}, false, fmt.Errorf("%w: нулевой предыдущий узел", ErrTransitInvalid)
	}
	return q.enqueue(ctx, message, &meta)
}

func (q *TransitQueue) enqueue(
	ctx context.Context, message TransitMessage, meta *TransitMeta,
) (TransitEntry, bool, error) {
	if err := message.validate(); err != nil {
		return TransitEntry{}, false, err
	}
	enqueued := q.now().UnixMilli()
	if enqueued <= 0 {
		return TransitEntry{}, false, fmt.Errorf("%w: время постановки %d не положительно",
			ErrTransitInvalid, enqueued)
	}
	if enqueued > math.MaxInt64-q.ttlMillis {
		return TransitEntry{}, false, fmt.Errorf("%w: срок истечения не помещается в 64 бита",
			ErrTransitInvalid)
	}
	expires := enqueued + q.ttlMillis
	tx, err := q.db.db.BeginTx(ctx, nil)
	if err != nil {
		return TransitEntry{}, false, fmt.Errorf("открыть транзакцию очереди: %w", err)
	}
	defer tx.Rollback()
	existing, err := scanTransitEntry(tx.QueryRowContext(ctx,
		"SELECT "+transitColumns+" FROM transit_messages WHERE origin_id = ? AND message_id = ?",
		message.OriginID[:], message.MessageID[:]))
	if err == nil {
		same := existing.DestinationID == message.DestinationID &&
			existing.Text == message.Text &&
			existing.CreatedAtUnixMS == message.CreatedAtUnixMS
		if !same {
			return TransitEntry{}, false, fmt.Errorf(
				"%w: запись %d хранит другое содержимое под тем же ключом",
				ErrTransitConflict, existing.Seq)
		}
		if err := q.updateForwardingMeta(ctx, tx, existing.Seq, meta); err != nil {
			return TransitEntry{}, false, err
		}
		if err := tx.Commit(); err != nil {
			return TransitEntry{}, false, fmt.Errorf("завершить транзакцию очереди: %w", err)
		}
		// Срок не продлевается: запись возвращается как сохранена.
		return existing, true, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return TransitEntry{}, false, fmt.Errorf("поиск дубликата в очереди: %w", err)
	}
	var stored int
	if err := tx.QueryRowContext(ctx, "SELECT COUNT(*) FROM transit_messages").Scan(&stored); err != nil {
		return TransitEntry{}, false, fmt.Errorf("подсчёт квоты очереди: %w", err)
	}
	if stored >= q.maxMessages {
		return TransitEntry{}, false, fmt.Errorf("%w: хранится %d из %d",
			ErrTransitQuotaExceeded, stored, q.maxMessages)
	}
	result, err := tx.ExecContext(ctx, `INSERT INTO transit_messages(
		origin_id, destination_id, message_id, text, created_at, enqueued_at, expires_at
	) VALUES(?, ?, ?, ?, ?, ?, ?)`,
		message.OriginID[:], message.DestinationID[:], message.MessageID[:],
		message.Text, message.CreatedAtUnixMS, enqueued, expires)
	if err != nil {
		return TransitEntry{}, false, fmt.Errorf("вставка транзитного сообщения: %w", err)
	}
	seq, err := result.LastInsertId()
	if err != nil {
		return TransitEntry{}, false, fmt.Errorf("порядковый номер транзитного сообщения: %w", err)
	}
	if err := q.updateForwardingMeta(ctx, tx, seq, meta); err != nil {
		return TransitEntry{}, false, err
	}
	entry, err := scanTransitEntry(tx.QueryRowContext(ctx,
		"SELECT "+transitColumns+" FROM transit_messages WHERE seq = ?", seq))
	if err != nil {
		return TransitEntry{}, false, fmt.Errorf("чтение сохранённой записи очереди: %w", err)
	}
	if err := tx.Commit(); err != nil {
		return TransitEntry{}, false, fmt.Errorf("завершить транзакцию очереди: %w", err)
	}
	return entry, false, nil
}

// ListForDestination возвращает неистёкшие сообщения одного адресата в
// порядке постановки, не более limit. Чтение ничего не удаляет; на границе
// now == expires_at запись уже считается просроченной.
func (q *TransitQueue) ListForDestination(
	ctx context.Context, destination identity.NodeID, limit int,
) ([]TransitEntry, error) {
	if !destination.Valid() {
		return nil, fmt.Errorf("%w: нулевой адресат выборки", ErrTransitInvalid)
	}
	if limit <= 0 {
		return nil, fmt.Errorf("%w: размер выборки %d не положителен",
			ErrTransitInvalid, limit)
	}
	now := q.now().UnixMilli()
	rows, err := q.db.db.QueryContext(ctx, `SELECT `+transitColumns+` FROM transit_messages
		WHERE destination_id = ? AND expires_at > ?
		ORDER BY seq ASC LIMIT ?`, destination[:], now, limit)
	if err != nil {
		return nil, fmt.Errorf("выборка транзитных сообщений: %w", err)
	}
	defer rows.Close()
	var entries []TransitEntry
	for rows.Next() {
		entry, err := scanTransitEntry(rows)
		if err != nil {
			return nil, fmt.Errorf("чтение транзитных сообщений: %w", err)
		}
		entries = append(entries, entry)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("обход транзитных сообщений: %w", err)
	}
	return entries, nil
}

// forwardingColumns — поля записи, готовой к отправке: очередь и метаданные.
// Имена квалифицированы, потому что seq есть в обеих таблицах.
const forwardingColumns = `t.seq, t.origin_id, t.destination_id, t.message_id, t.text,
	t.created_at, t.enqueued_at, t.expires_at, f.packet_id, f.hop_limit, f.prev_node`

func scanForwardingEntry(row interface {
	Scan(dest ...any) error
}) (ForwardingEntry, error) {
	var entry ForwardingEntry
	var origin, destination, messageID, packetID, prevNode []byte
	if err := row.Scan(&entry.Seq, &origin, &destination, &messageID, &entry.Text,
		&entry.CreatedAtUnixMS, &entry.EnqueuedAtUnixMS, &entry.ExpiresAtUnixMS,
		&packetID, &entry.Meta.HopLimit, &prevNode); err != nil {
		return ForwardingEntry{}, err
	}
	if len(origin) != len(entry.OriginID) || len(destination) != len(entry.DestinationID) ||
		len(messageID) != len(entry.MessageID) || len(packetID) != len(entry.Meta.PacketID) ||
		len(prevNode) != len(entry.Meta.PrevNode) {
		return ForwardingEntry{}, fmt.Errorf("%w: длина идентификаторов в базе", ErrTransitInvalid)
	}
	copy(entry.OriginID[:], origin)
	copy(entry.DestinationID[:], destination)
	copy(entry.MessageID[:], messageID)
	copy(entry.Meta.PacketID[:], packetID)
	copy(entry.Meta.PrevNode[:], prevNode)
	return entry, nil
}

// updateForwardingMeta вставляет или обновляет метаданные пересылки в рамках
// транзакции постановки. nil означает обычную постановку без пересылки.
// Бюджет существующей записи только уменьшается, PacketID сохраняется
// исходный, узел-отправитель обновляется.
func (q *TransitQueue) updateForwardingMeta(
	ctx context.Context, tx *sql.Tx, seq int64, meta *TransitMeta,
) error {
	if meta == nil {
		return nil
	}
	var existingHop int
	err := tx.QueryRowContext(ctx,
		"SELECT hop_limit FROM transit_forwarding WHERE seq = ?", seq).Scan(&existingHop)
	switch {
	case err == nil:
		// Повтор: бюджет только вниз до меньшего значения, PacketID и
		// времена сохраняются, узел-отправитель обновляется.
		if existingHop > int(meta.HopLimit) {
			if _, err := tx.ExecContext(ctx,
				"UPDATE transit_forwarding SET hop_limit = ?, prev_node = ? WHERE seq = ?",
				meta.HopLimit, meta.PrevNode[:], seq); err != nil {
				return fmt.Errorf("обновление метаданных пересылки: %w", err)
			}
		} else {
			if _, err := tx.ExecContext(ctx,
				"UPDATE transit_forwarding SET prev_node = ? WHERE seq = ?",
				meta.PrevNode[:], seq); err != nil {
				return fmt.Errorf("обновление узла-отправителя: %w", err)
			}
		}
	case errors.Is(err, sql.ErrNoRows):
		if _, err := tx.ExecContext(ctx, `INSERT INTO transit_forwarding(
			seq, packet_id, hop_limit, prev_node
		) VALUES(?, ?, ?, ?)`,
			seq, meta.PacketID[:], meta.HopLimit, meta.PrevNode[:]); err != nil {
			return fmt.Errorf("вставка метаданных пересылки: %w", err)
		}
	default:
		return fmt.Errorf("поиск метаданных пересылки: %w", err)
	}
	return nil
}

// ReadyForForwarding возвращает порцию готовых к отправке записей адресата:
// с метаданными пересылки и неистёкшим сроком, в порядке постановки, строго
// после курсора afterSeq. Готовность проверяется часами очереди; чтение
// ничего не удаляет и не помечает, поэтому каждая запись отправляется один
// раз за проход выгрузки.
func (q *TransitQueue) ReadyForForwarding(
	ctx context.Context, destination identity.NodeID, afterSeq int64, limit int,
) ([]ForwardingEntry, error) {
	if !destination.Valid() {
		return nil, fmt.Errorf("%w: нулевой адресат выборки", ErrTransitInvalid)
	}
	if limit <= 0 {
		return nil, fmt.Errorf("%w: размер выборки %d не положителен",
			ErrTransitInvalid, limit)
	}
	now := q.now().UnixMilli()
	rows, err := q.db.db.QueryContext(ctx, `SELECT `+forwardingColumns+`
		FROM transit_messages t
		JOIN transit_forwarding f ON f.seq = t.seq
		WHERE t.destination_id = ? AND t.seq > ? AND t.expires_at > ?
		ORDER BY t.seq ASC LIMIT ?`, destination[:], afterSeq, now, limit)
	if err != nil {
		return nil, fmt.Errorf("выборка готовых к пересылке записей: %w", err)
	}
	defer rows.Close()
	var entries []ForwardingEntry
	for rows.Next() {
		entry, err := scanForwardingEntry(rows)
		if err != nil {
			return nil, fmt.Errorf("чтение готовых к пересылке записей: %w", err)
		}
		entries = append(entries, entry)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("обход готовых к пересылке записей: %w", err)
	}
	return entries, nil
}

// ReadyEntry повторно получает одну запись непосредственно перед отправкой:
// запись возвращается, только если у неё есть метаданные пересылки и срок
// ещё не истёк (готовность — по часам очереди).
func (q *TransitQueue) ReadyEntry(
	ctx context.Context, destination identity.NodeID, seq int64,
) (ForwardingEntry, bool, error) {
	if !destination.Valid() {
		return ForwardingEntry{}, false, fmt.Errorf("%w: нулевой адресат выборки", ErrTransitInvalid)
	}
	now := q.now().UnixMilli()
	entry, err := scanForwardingEntry(q.db.db.QueryRowContext(ctx,
		`SELECT `+forwardingColumns+`
		FROM transit_messages t
		JOIN transit_forwarding f ON f.seq = t.seq
		WHERE t.destination_id = ? AND t.seq = ? AND t.expires_at > ?`,
		destination[:], seq, now))
	if errors.Is(err, sql.ErrNoRows) {
		return ForwardingEntry{}, false, nil
	}
	if err != nil {
		return ForwardingEntry{}, false, fmt.Errorf("повторное чтение записи очереди: %w", err)
	}
	return entry, true, nil
}
