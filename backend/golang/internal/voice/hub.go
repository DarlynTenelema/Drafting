package voice

import (
	"encoding/json"
	"sync"

	"github.com/google/uuid"
)

// SignalEvent es el sobre JSON enviado por WebSocket a los usuarios conectados.
type SignalEvent struct {
	Type    string `json:"type"`
	Payload any    `json:"payload,omitempty"`
}

// SignalHub gestiona conexiones WebSocket activas por UserID para presencia online
// y entrega instantánea (< 50 ms) de invitaciones y cambios de sala de voz.
type SignalHub struct {
	mu      sync.RWMutex
	clients map[uuid.UUID]map[chan []byte]struct{}
}

var Hub = NewSignalHub()

func NewSignalHub() *SignalHub {
	return &SignalHub{
		clients: make(map[uuid.UUID]map[chan []byte]struct{}),
	}
}

func (h *SignalHub) Register(userID uuid.UUID) chan []byte {
	ch := make(chan []byte, 32)
	h.mu.Lock()
	if h.clients[userID] == nil {
		h.clients[userID] = make(map[chan []byte]struct{})
	}
	h.clients[userID][ch] = struct{}{}
	h.mu.Unlock()
	return ch
}

func (h *SignalHub) Unregister(userID uuid.UUID, ch chan []byte) {
	h.mu.Lock()
	if set, ok := h.clients[userID]; ok {
		delete(set, ch)
		if len(set) == 0 {
			delete(h.clients, userID)
		}
	}
	h.mu.Unlock()
	close(ch)
}

func (h *SignalHub) IsOnline(userID uuid.UUID) bool {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return len(h.clients[userID]) > 0
}

// SendToUser entrega un evento JSON a todas las sesiones activas de un usuario.
// Devuelve true si al menos una conexión activa recibió el evento.
func (h *SignalHub) SendToUser(userID uuid.UUID, eventType string, payload any) bool {
	data, err := json.Marshal(SignalEvent{Type: eventType, Payload: payload})
	if err != nil {
		return false
	}

	h.mu.RLock()
	set := h.clients[userID]
	if len(set) == 0 {
		h.mu.RUnlock()
		return false
	}
	delivered := false
	for ch := range set {
		select {
		case ch <- data:
			delivered = true
		default:
			// Buffer lleno: evitar bloquear el hub
		}
	}
	h.mu.RUnlock()
	return delivered
}

// BroadcastToUsers envía un evento a múltiples usuarios (ej. todos los participantes de una sala).
func (h *SignalHub) BroadcastToUsers(userIDs []uuid.UUID, eventType string, payload any) {
	for _, id := range userIDs {
		h.SendToUser(id, eventType, payload)
	}
}
