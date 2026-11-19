package shared

import "crypto/rand"

func GenerateID(length int) ([]byte, error) {
	if length <= 0 {
		return nil, ErrInvalidLength
	}
	id := make([]byte, length)
	_, err := rand.Read(id)
	if err != nil {
		return nil, err
	}
	return id, nil
}
