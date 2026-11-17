package simulator

import "errors"

var (
	ErrNodeAlreadyExists           = errors.New("Узел уже существует в сети")
	ErrInvalidNode                 = errors.New("Некорректный узел")
	ErrNodeNotFound                = errors.New("Узел не зарегистрирован")
	ErrSelfConnection              = errors.New("Соединение с самим собой")
	ErrConnectAlreadyExists        = errors.New("Соединение уже существует")
	ErrDisconnectWithoutConnection = errors.New("Разъединение без соединения")
)
