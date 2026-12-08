package identity

// NodeID is the stable logical identity stored in repository.local_node.
// It is unrelated to a Bluetooth address or a transport connection.
type NodeID [32]byte

func (id NodeID) Valid() bool { return id != (NodeID{}) }
