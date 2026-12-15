package repository

import (
	"context"
	"crypto/rand"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/sentinal-mesh-team/sentinel-mesh/core/identity"
	"github.com/sentinal-mesh-team/sentinel-mesh/core/protocol"
)

// Chat storage: identity of a message is (origin, messageID); the local
// monotonic seq orders the history. SQLite owns deduplication and conflict
// detection so concurrent callers cannot create duplicate rows.
var (
	ErrChatConflict = errors.New("chat message ID conflict")
	ErrChatInvalid  = errors.New("invalid chat message")
)

const (
	ChatOutgoing = "out"
	ChatIncoming = "in"

	ChatStatusPending     = "pending"
	ChatStatusUnconfirmed = "unconfirmed"
	ChatStatusDelivered   = "delivered"
	ChatStatusReceived    = "received"
)

type ChatMessage struct {
	Seq                 int64
	OriginID            identity.NodeID
	DestinationID       identity.NodeID
	MessageID           [16]byte
	Text                string
	CreatedAtUnixMS     int64
	StoredAtUnixMS      int64
	LastAttemptAtUnixMS int64 // 0 means: no local delivery attempt.
	Direction           string
	Status              string
	LastError           string
}

// ValidChatText mirrors the wire constraints for DATA: non-empty UTF-8
// without NUL up to 4096 bytes; whitespace-only text is rejected.
func ValidChatText(text string) bool {
	return utf8.ValidString(text) && !strings.ContainsRune(text, 0) &&
		len(text) > 0 && len(text) <= MaxChatTextBytes &&
		strings.TrimSpace(text) != ""
}

const MaxChatTextBytes = 4096

// NewChatMessageID generates the random 16-byte identity of one message.
func NewChatMessageID() ([16]byte, error) {
	var id [16]byte
	_, err := rand.Read(id[:])
	return id, err
}

const chatColumns = `seq, origin_id, destination_id, message_id, text,
	created_at, stored_at, last_attempt_at, direction, status, last_error`

func scanChatMessage(row interface {
	Scan(dest ...any) error
}) (ChatMessage, error) {
	var message ChatMessage
	var origin, destination, messageID []byte
	var lastAttempt sql.NullInt64
	var lastError sql.NullString
	err := row.Scan(&message.Seq, &origin, &destination, &messageID, &message.Text,
		&message.CreatedAtUnixMS, &message.StoredAtUnixMS, &lastAttempt,
		&message.Direction, &message.Status, &lastError)
	if err != nil {
		return ChatMessage{}, err
	}
	if len(origin) != len(message.OriginID) || len(destination) != len(message.DestinationID) ||
		len(messageID) != len(message.MessageID) {
		return ChatMessage{}, fmt.Errorf("%w: stored ID length", ErrChatInvalid)
	}
	copy(message.OriginID[:], origin)
	copy(message.DestinationID[:], destination)
	copy(message.MessageID[:], messageID)
	message.LastAttemptAtUnixMS = lastAttempt.Int64
	message.LastError = lastError.String
	return message, nil
}

func insertChat(ctx context.Context, exec interface {
	ExecContext(context.Context, string, ...any) (sql.Result, error)
}, message ChatMessage) (int64, error) {
	var lastAttempt any
	if message.LastAttemptAtUnixMS != 0 {
		lastAttempt = message.LastAttemptAtUnixMS
	}
	var lastError any
	if message.LastError != "" {
		lastError = message.LastError
	}
	result, err := exec.ExecContext(ctx, `INSERT INTO messages(
		origin_id, destination_id, message_id, text, created_at, stored_at,
		last_attempt_at, direction, status, last_error
	) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		message.OriginID[:], message.DestinationID[:], message.MessageID[:],
		message.Text, message.CreatedAtUnixMS, message.StoredAtUnixMS,
		lastAttempt, message.Direction, message.Status, lastError)
	if err != nil {
		return 0, fmt.Errorf("store chat message: %w", err)
	}
	seq, err := result.LastInsertId()
	if err != nil {
		return 0, fmt.Errorf("chat message seq: %w", err)
	}
	return seq, nil
}

// StoreOutgoingChat stores an outgoing message before any transport work.
// The row starts as pending with the first attempt already recorded; the
// caller downgrades it to unconfirmed when the enqueue fails.
func (d *Database) StoreOutgoingChat(
	ctx context.Context, message ChatMessage,
) (ChatMessage, error) {
	if message.Direction != ChatOutgoing || message.Status != ChatStatusPending ||
		!message.OriginID.Valid() || !message.DestinationID.Valid() ||
		message.MessageID == ([16]byte{}) || !ValidChatText(message.Text) {
		return ChatMessage{}, fmt.Errorf("%w: outgoing message", ErrChatInvalid)
	}
	tx, err := d.db.BeginTx(ctx, nil)
	if err != nil {
		return ChatMessage{}, err
	}
	defer tx.Rollback()
	seq, err := insertChat(ctx, tx, message)
	if err != nil {
		return ChatMessage{}, err
	}
	stored, err := scanChatMessage(tx.QueryRowContext(ctx,
		"SELECT "+chatColumns+" FROM messages WHERE seq = ?", seq))
	if err != nil {
		return ChatMessage{}, err
	}
	if err = tx.Commit(); err != nil {
		return ChatMessage{}, err
	}
	return stored, nil
}

// SaveIncomingChat stores one incoming DATA transactionally. A duplicate of
// an already stored message returns the stored row without a new one; a
// conflicting payload under the same identity is rejected without overwrite.
func (d *Database) SaveIncomingChat(
	ctx context.Context, message ChatMessage,
) (ChatMessage, bool, error) {
	if message.Direction != ChatIncoming || message.Status != ChatStatusReceived ||
		!message.OriginID.Valid() || !message.DestinationID.Valid() ||
		message.MessageID == ([16]byte{}) || !ValidChatText(message.Text) {
		return ChatMessage{}, false, fmt.Errorf("%w: incoming message", ErrChatInvalid)
	}
	tx, err := d.db.BeginTx(ctx, nil)
	if err != nil {
		return ChatMessage{}, false, err
	}
	defer tx.Rollback()
	existing, err := scanChatMessage(tx.QueryRowContext(ctx,
		"SELECT "+chatColumns+" FROM messages WHERE origin_id = ? AND message_id = ?",
		message.OriginID[:], message.MessageID[:]))
	if err == nil {
		same := existing.DestinationID == message.DestinationID &&
			existing.Text == message.Text &&
			existing.CreatedAtUnixMS == message.CreatedAtUnixMS
		if !same {
			return ChatMessage{}, false, fmt.Errorf(
				"%w: %d differs from the stored payload", ErrChatConflict, existing.Seq)
		}
		if err = tx.Commit(); err != nil {
			return ChatMessage{}, false, err
		}
		return existing, true, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return ChatMessage{}, false, err
	}
	seq, err := insertChat(ctx, tx, message)
	if err != nil {
		return ChatMessage{}, false, err
	}
	stored, err := scanChatMessage(tx.QueryRowContext(ctx,
		"SELECT "+chatColumns+" FROM messages WHERE seq = ?", seq))
	if err != nil {
		return ChatMessage{}, false, err
	}
	if err = tx.Commit(); err != nil {
		return ChatMessage{}, false, err
	}
	return stored, false, nil
}

// MarkChatDelivered confirms one outgoing message by a validated ACK from
// the destination peer. Repeated ACKs are idempotent; an unknown message
// reports false without touching the history.
func (d *Database) MarkChatDelivered(
	ctx context.Context, peer identity.NodeID, messageID protocol.MessageID,
) (bool, error) {
	result, err := d.db.ExecContext(ctx, `UPDATE messages
		SET status = 'delivered', last_error = NULL
		WHERE direction = 'out' AND destination_id = ? AND message_id = ?`,
		peer[:], messageID[:])
	if err != nil {
		return false, fmt.Errorf("confirm chat delivery: %w", err)
	}
	rows, err := result.RowsAffected()
	if err != nil {
		return false, err
	}
	return rows > 0, nil
}

// MarkChatAttempt records the outcome of one local delivery attempt of an
// outgoing message. A delivered message is never downgraded.
func (d *Database) MarkChatAttempt(
	ctx context.Context, seq, at int64, status, reason string,
) error {
	if status != ChatStatusPending && status != ChatStatusUnconfirmed {
		return fmt.Errorf("%w: attempt status %q", ErrChatInvalid, status)
	}
	result, err := d.db.ExecContext(ctx, `UPDATE messages
		SET status = ?, last_attempt_at = ?, last_error = NULLIF(?, '')
		WHERE seq = ? AND direction = 'out' AND status != 'delivered'`,
		status, at, reason, seq)
	if err != nil {
		return fmt.Errorf("record chat attempt: %w", err)
	}
	rows, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if rows == 0 {
		return sql.ErrNoRows
	}
	return nil
}

// OutgoingChat returns one message addressed to or from the peer by its
// message ID for the manual retry path; an incoming or unknown message is
// reported distinctly so retry returns -3 instead of -7.
func (d *Database) OutgoingChat(
	peer identity.NodeID, messageID protocol.MessageID,
) (ChatMessage, error) {
	message, err := scanChatMessage(d.db.QueryRow(
		"SELECT "+chatColumns+" FROM messages WHERE message_id = ? AND (origin_id = ? OR destination_id = ?)",
		messageID[:], peer[:], peer[:]))
	if err != nil {
		return ChatMessage{}, err
	}
	if message.Direction != ChatOutgoing {
		return ChatMessage{}, fmt.Errorf("%w: not an outgoing message", ErrChatInvalid)
	}
	return message, nil
}

func (d *Database) ChatMessageBySeq(seq int64) (ChatMessage, error) {
	return scanChatMessage(d.db.QueryRow(
		"SELECT "+chatColumns+" FROM messages WHERE seq = ?", seq))
}

// PageChatMessages returns one history page of the local↔peer dialogue in
// ascending seq order. When older messages exist, nextBeforeSeq carries the
// smallest seq of the returned page, so the next page with seq < cursor
// continues exactly where this one stopped; otherwise it is 0.
func (d *Database) PageChatMessages(
	ctx context.Context, peer identity.NodeID, beforeSeq int64, limit int,
) (page []ChatMessage, nextBeforeSeq int64, err error) {
	rows, err := d.db.QueryContext(ctx, `SELECT `+chatColumns+` FROM messages
		WHERE ((direction = 'out' AND destination_id = ?1)
			OR (direction = 'in' AND origin_id = ?1))
		AND (?2 = 0 OR seq < ?2)
		ORDER BY seq DESC LIMIT ?3`, peer[:], beforeSeq, limit+1)
	if err != nil {
		return nil, 0, fmt.Errorf("chat history page: %w", err)
	}
	defer rows.Close()
	for rows.Next() {
		message, err := scanChatMessage(rows)
		if err != nil {
			return nil, 0, err
		}
		page = append(page, message)
	}
	if err := rows.Err(); err != nil {
		return nil, 0, err
	}
	more := len(page) > limit
	if more {
		page = page[:limit]
	}
	// The stored order is newest-first for paging; history reads ascending.
	for i, j := 0, len(page)-1; i < j; i, j = i+1, j-1 {
		page[i], page[j] = page[j], page[i]
	}
	if len(page) > 0 {
		nextBeforeSeq = page[0].Seq // ascending order: the smallest seq
	}
	if !more {
		nextBeforeSeq = 0
	}
	return page, nextBeforeSeq, nil
}

// ChatConversation is one dialogue reference: the peer and its newest seq.
type ChatConversation struct {
	PeerID  identity.NodeID
	LastSeq int64
}

// ChatConversations lists dialogues by their newest message, newest first.
// When older dialogues exist, nextBeforeSeq carries the lastSeq of the last
// returned dialogue (strictly-less cursor, no skipped rows); else 0.
func (d *Database) ChatConversations(
	ctx context.Context, beforeSeq int64, limit int,
) (conversations []ChatConversation, nextBeforeSeq int64, err error) {
	rows, err := d.db.QueryContext(ctx, `SELECT peer, MAX(seq) FROM (
			SELECT CASE WHEN direction = 'out' THEN destination_id
				ELSE origin_id END AS peer, seq FROM messages
		) GROUP BY peer HAVING (?1 = 0 OR MAX(seq) < ?1)
		ORDER BY MAX(seq) DESC LIMIT ?2`, beforeSeq, limit+1)
	if err != nil {
		return nil, 0, fmt.Errorf("chat conversations: %w", err)
	}
	defer rows.Close()
	for rows.Next() {
		var conversation ChatConversation
		var peer []byte
		if err := rows.Scan(&peer, &conversation.LastSeq); err != nil {
			return nil, 0, err
		}
		if len(peer) != len(conversation.PeerID) {
			return nil, 0, fmt.Errorf("%w: conversation peer", ErrChatInvalid)
		}
		copy(conversation.PeerID[:], peer)
		conversations = append(conversations, conversation)
	}
	if err := rows.Err(); err != nil {
		return nil, 0, err
	}
	fetched := len(conversations)
	if fetched > limit {
		conversations = conversations[:limit]
	}
	if fetched > limit && len(conversations) > 0 {
		// The page was full: the strictly-less cursor resumes at the
		// smallest lastSeq of this page, hiding no dialogues.
		nextBeforeSeq = conversations[len(conversations)-1].LastSeq
	}
	return conversations, nextBeforeSeq, nil
}

// NowUnixMS is the single wall-clock source of stored chat timestamps.
func NowUnixMS() int64 { return time.Now().UnixMilli() }
