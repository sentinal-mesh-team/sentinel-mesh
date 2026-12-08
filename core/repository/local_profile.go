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
)

// NodeID remains an alias for callers of the existing profile API.
type NodeID = identity.NodeID

var ErrInvalidName = errors.New("invalid profile name")

type LocalProfile struct {
	ID        NodeID
	Name      string
	CreatedAt int64
	UpdatedAt int64
}

const defaultName = "Моё устройство"

func validateName(name string) (string, error) {
	name = strings.TrimSpace(name)
	if !utf8.ValidString(name) || strings.ContainsRune(name, 0) || utf8.RuneCountInString(name) == 0 || utf8.RuneCountInString(name) > 32 {
		return "", fmt.Errorf("%w: must contain 1 to 32 valid characters", ErrInvalidName)
	}
	return name, nil
}

func readProfile(ctx context.Context, q interface {
	QueryRowContext(context.Context, string, ...any) *sql.Row
}) (LocalProfile, error) {
	var profile LocalProfile
	var id []byte
	err := q.QueryRowContext(ctx, "SELECT id, name, created_at, updated_at FROM local_node WHERE singleton = 1").Scan(&id, &profile.Name, &profile.CreatedAt, &profile.UpdatedAt)
	if err != nil {
		return LocalProfile{}, err
	}
	if len(id) != len(profile.ID) {
		return LocalProfile{}, fmt.Errorf("invalid NodeID length: %d", len(id))
	}
	if _, err := validateName(profile.Name); err != nil {
		return LocalProfile{}, fmt.Errorf("invalid stored profile name: %w", err)
	}
	copy(profile.ID[:], id)
	return profile, nil
}

// EnsureLocalProfile creates the only local identity in the same transaction
// that checks whether it already exists.
func (d *Database) EnsureLocalProfile(ctx context.Context) (LocalProfile, error) {
	tx, err := d.db.BeginTx(ctx, nil)
	if err != nil {
		return LocalProfile{}, err
	}
	defer tx.Rollback()
	profile, err := readProfile(ctx, tx)
	if err == nil {
		if err = tx.Commit(); err != nil {
			return LocalProfile{}, err
		}
		return profile, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return LocalProfile{}, err
	}
	if _, err = rand.Read(profile.ID[:]); err != nil {
		return LocalProfile{}, fmt.Errorf("generate NodeID: %w", err)
	}
	profile.Name = defaultName
	profile.CreatedAt = time.Now().Unix()
	profile.UpdatedAt = profile.CreatedAt
	_, err = tx.ExecContext(ctx, "INSERT INTO local_node(singleton, id, name, created_at, updated_at) VALUES(1, ?, ?, ?, ?)", profile.ID[:], profile.Name, profile.CreatedAt, profile.UpdatedAt)
	if err != nil {
		return LocalProfile{}, fmt.Errorf("create local profile: %w", err)
	}
	if err = tx.Commit(); err != nil {
		return LocalProfile{}, err
	}
	return profile, nil
}

func (d *Database) LocalProfile(ctx context.Context) (LocalProfile, error) {
	return readProfile(ctx, d.db)
}

func (d *Database) UpdateLocalName(ctx context.Context, name string) (LocalProfile, error) {
	name, err := validateName(name)
	if err != nil {
		return LocalProfile{}, err
	}
	tx, err := d.db.BeginTx(ctx, nil)
	if err != nil {
		return LocalProfile{}, err
	}
	defer tx.Rollback()
	result, err := tx.ExecContext(ctx, "UPDATE local_node SET name = ?, updated_at = ? WHERE singleton = 1", name, time.Now().Unix())
	if err != nil {
		return LocalProfile{}, err
	}
	rows, err := result.RowsAffected()
	if err != nil {
		return LocalProfile{}, err
	}
	if rows != 1 {
		return LocalProfile{}, sql.ErrNoRows
	}
	profile, err := readProfile(ctx, tx)
	if err != nil {
		return LocalProfile{}, err
	}
	if err = tx.Commit(); err != nil {
		return LocalProfile{}, err
	}
	return profile, nil
}
