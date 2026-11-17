package node

import "errors"

var (
	ErrInvalidPacketType = errors.New("Неправильный тип пакета")
	ErrInvalidSender     = errors.New("Неправильный отправитель")
	ErrAlreadyRegistered = errors.New("Сообщение уже зарегистрировано")
	ErrPacketConflict    = errors.New("Конфликт пакетов")
)
