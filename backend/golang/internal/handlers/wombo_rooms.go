package handlers

import (
	"crypto/rand"
	"encoding/json"
	"math"
	"math/big"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"github.com/gorilla/websocket"
)

const (
	womboMaxPlayersPerRoom = 5
	womboMaxActiveRooms    = 2000
	womboEmptyRoomTTL      = 5 * time.Minute
	womboCodeCharset       = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	womboWriteWait         = 10 * time.Second
	womboPongWait          = 60 * time.Second
	womboPingPeriod        = 25 * time.Second
	womboMaxMessageBytes   = 2048
	womboMaxMsgsPerSec     = 40
	womboWorldLimitX       = 1250.0
	womboWorldLimitY       = 800.0
)

var womboUpgrader = websocket.Upgrader{
	ReadBufferSize:  1024,
	WriteBufferSize: 1024,
	CheckOrigin: func(r *http.Request) bool {
		return true
	},
}

// WomboPlayerState representa el estado sincronizado de un jugador dentro de una sala.
type WomboPlayerState struct {
	SlotID     string  `json:"slotId"`
	Name       string  `json:"name"`
	ChampionID string  `json:"championId"`
	X          float64 `json:"x"`
	Y          float64 `json:"y"`
	FX         float64 `json:"fx"`
	FY         float64 `json:"fy"`
	IsHost     bool    `json:"isHost"`
}

// WomboClientMessage es el formato compacto de mensajes enviados por cada jugador.
type WomboClientMessage struct {
	Type         string  `json:"type"`
	X            float64 `json:"x,omitempty"`
	Y            float64 `json:"y,omitempty"`
	FX           float64 `json:"fx,omitempty"`
	FY           float64 `json:"fy,omitempty"`
	AbilityIndex int     `json:"abilityIndex,omitempty"`
	IsUltimate   bool    `json:"isUltimate,omitempty"`
	ChampionID   string  `json:"championId,omitempty"`
	Enabled      bool    `json:"enabled,omitempty"`
}

// WomboServerMessage es el formato compacto de difusión desde el servidor a la sala.
type WomboServerMessage struct {
	Type         string             `json:"type"`
	RoomCode     string             `json:"roomCode,omitempty"`
	SelfSlotID   string             `json:"selfSlotId,omitempty"`
	SlotID       string             `json:"slotId,omitempty"`
	Players      []WomboPlayerState `json:"players,omitempty"`
	X            float64            `json:"x,omitempty"`
	Y            float64            `json:"y,omitempty"`
	FX           float64            `json:"fx,omitempty"`
	FY           float64            `json:"fy,omitempty"`
	AbilityIndex int                `json:"abilityIndex,omitempty"`
	IsUltimate   bool               `json:"isUltimate,omitempty"`
	ChampionID   string             `json:"championId,omitempty"`
	ZeroCooldown bool               `json:"zeroCooldown,omitempty"`
	Locked       bool               `json:"locked,omitempty"`
	Error        string             `json:"error,omitempty"`
}

type womboClient struct {
	conn      *websocket.Conn
	send      chan []byte
	room      *womboRoom
	state     WomboPlayerState
	closed    bool
	msgWindow time.Time
	msgCount  int
}

type womboRoom struct {
	code         string
	mu           sync.RWMutex
	clients      map[string]*womboClient
	order        []string
	zeroCooldown bool
	locked       bool
	createdAt    time.Time
}

type womboHub struct {
	mu    sync.RWMutex
	rooms map[string]*womboRoom
}

var defaultWomboHub = &womboHub{
	rooms: make(map[string]*womboRoom),
}

func generateWomboRoomCode() string {
	b := make([]byte, 6)
	max := big.NewInt(int64(len(womboCodeCharset)))
	for i := range b {
		n, err := rand.Int(rand.Reader, max)
		if err != nil {
			b[i] = womboCodeCharset[i%len(womboCodeCharset)]
			continue
		}
		b[i] = womboCodeCharset[n.Int64()]
	}
	return string(b)
}

func (h *womboHub) cleanupStaleEmptyRoomsLocked() {
	now := time.Now()
	for code, room := range h.rooms {
		room.mu.RLock()
		isEmpty := len(room.clients) == 0
		created := room.createdAt
		room.mu.RUnlock()
		if isEmpty && now.Sub(created) > womboEmptyRoomTTL {
			delete(h.rooms, code)
		}
	}
}

func (h *womboHub) createRoom() (*womboRoom, bool) {
	h.mu.Lock()
	defer h.mu.Unlock()

	h.cleanupStaleEmptyRoomsLocked()
	if len(h.rooms) >= womboMaxActiveRooms {
		return nil, false
	}

	var code string
	for i := 0; i < 10; i++ {
		candidate := generateWomboRoomCode()
		if _, exists := h.rooms[candidate]; !exists {
			code = candidate
			break
		}
	}
	if code == "" {
		code = strings.ToUpper(uuid.New().String()[:6])
	}

	room := &womboRoom{
		code:      code,
		clients:   make(map[string]*womboClient),
		createdAt: time.Now(),
	}
	h.rooms[code] = room
	return room, true
}

func (h *womboHub) getExistingRoom(code string) (*womboRoom, bool) {
	code = strings.ToUpper(strings.TrimSpace(code))
	h.mu.RLock()
	defer h.mu.RUnlock()
	room, ok := h.rooms[code]
	return room, ok
}

func (h *womboHub) deleteRoomIfEmpty(code string) {
	h.mu.Lock()
	defer h.mu.Unlock()

	room, ok := h.rooms[code]
	if !ok {
		return
	}
	room.mu.RLock()
	empty := len(room.clients) == 0
	room.mu.RUnlock()
	if empty {
		delete(h.rooms, code)
	}
}

func (r *womboRoom) snapshotPlayersLocked() []WomboPlayerState {
	players := make([]WomboPlayerState, 0, len(r.order))
	for _, id := range r.order {
		if c, ok := r.clients[id]; ok {
			players = append(players, c.state)
		}
	}
	return players
}

func (r *womboRoom) broadcastLocked(payload []byte, excludeSlotID string) {
	for id, c := range r.clients {
		if id == excludeSlotID || c.closed {
			continue
		}
		select {
		case c.send <- payload:
		default:
		}
	}
}

func (r *womboRoom) broadcastRoomStateLocked() {
	msg := WomboServerMessage{
		Type:         "room_state",
		RoomCode:     r.code,
		Players:      r.snapshotPlayersLocked(),
		ZeroCooldown: r.zeroCooldown,
		Locked:       r.locked,
	}
	if data, err := json.Marshal(msg); err == nil {
		r.broadcastLocked(data, "")
	}
}

func spawnPositionForSlot(index int) (float64, float64) {
	const radius = 340.0
	angle := math.Pi*0.55 + (float64(index)/4.0)*(math.Pi*0.90)
	return math.Cos(angle) * radius, math.Sin(angle) * radius
}

func sanitizeCoord(v, limit float64) float64 {
	if math.IsNaN(v) || math.IsInf(v, 0) {
		return 0
	}
	if v > limit {
		return limit
	}
	if v < -limit {
		return -limit
	}
	return v
}

// CreateWomboRoom crea una sala en memoria para hasta 5 jugadores y devuelve su código corto.
func CreateWomboRoom(w http.ResponseWriter, r *http.Request) {
	room, ok := defaultWomboHub.createRoom()
	if !ok {
		writeJSON(w, http.StatusServiceUnavailable, map[string]string{
			"error": "Demasiadas salas activas en este momento. Intenta en unos segundos.",
		})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"roomCode":   room.code,
		"maxPlayers": womboMaxPlayersPerRoom,
	})
}

// HandleWomboRoomWS maneja la conexión WebSocket en tiempo real de una sala existente.
func HandleWomboRoomWS(w http.ResponseWriter, r *http.Request) {
	code := strings.ToUpper(strings.TrimSpace(chi.URLParam(r, "code")))
	if len(code) < 4 || len(code) > 10 {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "Código de sala inválido"})
		return
	}

	room, exists := defaultWomboHub.getExistingRoom(code)
	if !exists {
		writeJSON(w, http.StatusNotFound, map[string]string{"error": "Sala no encontrada o expirada"})
		return
	}

	room.mu.RLock()
	full := len(room.clients) >= womboMaxPlayersPerRoom
	locked := room.locked && len(room.clients) > 0
	room.mu.RUnlock()

	if full {
		writeJSON(w, http.StatusConflict, map[string]string{"error": "La sala ya está llena (5/5)"})
		return
	}
	if locked {
		writeJSON(w, http.StatusForbidden, map[string]string{"error": "El anfitrión cerró el ingreso a esta sala"})
		return
	}

	playerName := strings.TrimSpace(r.URL.Query().Get("name"))
	if playerName == "" {
		playerName = "Invocador"
	}
	if len(playerName) > 20 {
		playerName = playerName[:20]
	}

	champID := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("champ")))
	if champID == "" || len(champID) > 24 {
		champID = "malphite"
	}

	conn, err := womboUpgrader.Upgrade(w, r, nil)
	if err != nil {
		return
	}

	slotID := uuid.New().String()[:8]

	room.mu.Lock()
	if len(room.clients) >= womboMaxPlayersPerRoom {
		room.mu.Unlock()
		_ = conn.WriteJSON(WomboServerMessage{
			Type:  "error",
			Error: "La sala ya está llena (5/5)",
		})
		_ = conn.Close()
		return
	}
	if room.locked && len(room.clients) > 0 {
		room.mu.Unlock()
		_ = conn.WriteJSON(WomboServerMessage{
			Type:  "error",
			Error: "El anfitrión cerró el ingreso a esta sala",
		})
		_ = conn.Close()
		return
	}

	slotIdx := len(room.order)
	x, y := spawnPositionForSlot(slotIdx)
	isHost := len(room.clients) == 0

	client := &womboClient{
		conn:      conn,
		send:      make(chan []byte, 64),
		room:      room,
		msgWindow: time.Now(),
		state: WomboPlayerState{
			SlotID:     slotID,
			Name:       playerName,
			ChampionID: champID,
			X:          x,
			Y:          y,
			FX:         -x / 340.0,
			FY:         -y / 340.0,
			IsHost:     isHost,
		},
	}

	room.clients[slotID] = client
	room.order = append(room.order, slotID)

	welcome := WomboServerMessage{
		Type:         "welcome",
		RoomCode:     room.code,
		SelfSlotID:   slotID,
		Players:      room.snapshotPlayersLocked(),
		ZeroCooldown: room.zeroCooldown,
		Locked:       room.locked,
	}
	if data, err := json.Marshal(welcome); err == nil {
		client.send <- data
	}

	room.broadcastRoomStateLocked()
	room.mu.Unlock()

	go client.writePump()
	client.readPump()
}

func (c *womboClient) allowMessage() bool {
	now := time.Now()
	if now.Sub(c.msgWindow) >= time.Second {
		c.msgWindow = now
		c.msgCount = 0
	}
	c.msgCount++
	return c.msgCount <= womboMaxMsgsPerSec
}

func (c *womboClient) readPump() {
	defer func() {
		c.room.mu.Lock()
		delete(c.room.clients, c.state.SlotID)
		newOrder := make([]string, 0, len(c.room.order))
		for _, id := range c.room.order {
			if id != c.state.SlotID {
				newOrder = append(newOrder, id)
			}
		}
		c.room.order = newOrder
		if len(c.room.order) > 0 {
			if nextHost, ok := c.room.clients[c.room.order[0]]; ok {
				nextHost.state.IsHost = true
			}
			c.room.broadcastRoomStateLocked()
		}
		c.closed = true
		close(c.send)
		c.room.mu.Unlock()

		_ = c.conn.Close()
		defaultWomboHub.deleteRoomIfEmpty(c.room.code)
	}()

	c.conn.SetReadLimit(womboMaxMessageBytes)
	_ = c.conn.SetReadDeadline(time.Now().Add(womboPongWait))
	c.conn.SetPongHandler(func(string) error {
		_ = c.conn.SetReadDeadline(time.Now().Add(womboPongWait))
		return nil
	})

	for {
		_, raw, err := c.conn.ReadMessage()
		if err != nil {
			break
		}
		if !c.allowMessage() {
			continue
		}

		var msg WomboClientMessage
		if err := json.Unmarshal(raw, &msg); err != nil {
			continue
		}

		c.handleIncoming(msg)
	}
}

func (c *womboClient) handleIncoming(msg WomboClientMessage) {
	c.room.mu.Lock()
	defer c.room.mu.Unlock()

	switch msg.Type {
	case "move":
		c.state.X = sanitizeCoord(msg.X, womboWorldLimitX)
		c.state.Y = sanitizeCoord(msg.Y, womboWorldLimitY)
		c.state.FX = sanitizeCoord(msg.FX, 1.0)
		c.state.FY = sanitizeCoord(msg.FY, 1.0)
		out := WomboServerMessage{
			Type:   "move",
			SlotID: c.state.SlotID,
			X:      c.state.X,
			Y:      c.state.Y,
			FX:     c.state.FX,
			FY:     c.state.FY,
		}
		if data, err := json.Marshal(out); err == nil {
			c.room.broadcastLocked(data, c.state.SlotID)
		}

	case "cast":
		idx := msg.AbilityIndex
		if idx < 0 || idx > 5 {
			if msg.IsUltimate {
				idx = 3
			} else {
				idx = 0
			}
		}
		if msg.FX != 0 || msg.FY != 0 {
			c.state.X = sanitizeCoord(msg.X, womboWorldLimitX)
			c.state.Y = sanitizeCoord(msg.Y, womboWorldLimitY)
			c.state.FX = sanitizeCoord(msg.FX, 1.0)
			c.state.FY = sanitizeCoord(msg.FY, 1.0)
		}
		out := WomboServerMessage{
			Type:         "cast",
			SlotID:       c.state.SlotID,
			AbilityIndex: idx,
			IsUltimate:   idx == 3,
			X:            c.state.X,
			Y:            c.state.Y,
			FX:           c.state.FX,
			FY:           c.state.FY,
		}
		if data, err := json.Marshal(out); err == nil {
			c.room.broadcastLocked(data, c.state.SlotID)
		}

	case "flash":
		c.state.X = sanitizeCoord(msg.X, womboWorldLimitX)
		c.state.Y = sanitizeCoord(msg.Y, womboWorldLimitY)
		out := WomboServerMessage{
			Type:   "flash",
			SlotID: c.state.SlotID,
			X:      c.state.X,
			Y:      c.state.Y,
		}
		if data, err := json.Marshal(out); err == nil {
			c.room.broadcastLocked(data, c.state.SlotID)
		}

	case "change_champ":
		champ := strings.ToLower(strings.TrimSpace(msg.ChampionID))
		if champ != "" && len(champ) <= 24 {
			c.state.ChampionID = champ
			c.room.broadcastRoomStateLocked()
		}

	case "reset_dummy":
		out := WomboServerMessage{
			Type:   "reset_dummy",
			SlotID: c.state.SlotID,
		}
		if data, err := json.Marshal(out); err == nil {
			c.room.broadcastLocked(data, c.state.SlotID)
		}

	case "toggle_zero_cd":
		c.room.zeroCooldown = msg.Enabled
		out := WomboServerMessage{
			Type:         "toggle_zero_cd",
			SlotID:       c.state.SlotID,
			ZeroCooldown: msg.Enabled,
		}
		if data, err := json.Marshal(out); err == nil {
			c.room.broadcastLocked(data, c.state.SlotID)
		}

	case "toggle_lock":
		// Solo el Anfitrión puede bloquear/desbloquear el ingreso a la sala
		if !c.state.IsHost {
			return
		}
		c.room.locked = msg.Enabled
		c.room.broadcastRoomStateLocked()
	}
}

func (c *womboClient) writePump() {
	ticker := time.NewTicker(womboPingPeriod)
	defer func() {
		ticker.Stop()
		_ = c.conn.Close()
	}()

	for {
		select {
		case msg, ok := <-c.send:
			_ = c.conn.SetWriteDeadline(time.Now().Add(womboWriteWait))
			if !ok {
				_ = c.conn.WriteMessage(websocket.CloseMessage, []byte{})
				return
			}
			if err := c.conn.WriteMessage(websocket.TextMessage, msg); err != nil {
				return
			}

		case <-ticker.C:
			_ = c.conn.SetWriteDeadline(time.Now().Add(womboWriteWait))
			if err := c.conn.WriteMessage(websocket.PingMessage, nil); err != nil {
				return
			}
		}
	}
}
