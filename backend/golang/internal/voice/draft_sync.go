package voice

import (
	"math"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"
)

const (
	DraftSyncTTL       = 4 * time.Minute
	MinDraftMatchRatio = 0.80 // >= 80% de similitud (4/5 nicknames exactos; tolera 1 fallo de OCR en nombres largos de 2 líneas)
)

// DraftRosterSlot representa un slot del draft aliado leído por visión local:
// nickname exacto (case-sensitive + símbolos), #tag opcional, rol y campeón (o vacío si aún no elige).
type DraftRosterSlot struct {
	Nickname string `json:"nickname"`
	Tag      string `json:"tag,omitempty"`
	Role     string `json:"role,omitempty"`
	Champion string `json:"champion,omitempty"`
}

// DraftHostCardInfo almacena los datos de la tarjeta al 50% del host que inició la captura.
type DraftHostCardInfo struct {
	UserID      uuid.UUID `json:"user_id"`
	Nickname    string    `json:"wr_nickname"`
	Tag         string    `json:"wr_tag,omitempty"`
	ProfilePic  string    `json:"profile_pic,omitempty"`
	CardColor   string    `json:"card_color"`
	VoicePoints int       `json:"voice_points"`
	Champion    string    `json:"champion,omitempty"`
	Role        string    `json:"role,omitempty"`
}

// PendingDraftPing representa una tarjeta al 50% pendiente para un usuario notificado.
type PendingDraftPing struct {
	RoomID    uuid.UUID         `json:"room_id"`
	Host      DraftHostCardInfo `json:"host"`
	CreatedAt time.Time         `json:"created_at"`
}

// DraftLobbyEntry representa un lobby de draft de Wild Rift activo esperando sincronización mutua.
type DraftLobbyEntry struct {
	RoomID          uuid.UUID
	LiveKitRoomName string
	HostUserID      uuid.UUID
	HostCard        DraftHostCardInfo
	Slots           []DraftRosterSlot
	SlotByNickname  map[string]DraftRosterSlot
	MemberIDs       map[uuid.UUID]struct{}
	NotifiedUserIDs map[uuid.UUID]struct{}
	PairDecisions   map[uuid.UUID]map[uuid.UUID]string // fromUserID -> targetUserID -> "accept" | "reject"
	CreatedAt       time.Time
	ExpiresAt       time.Time
}

// DraftSyncStore coordina la sincronización automática de hasta 5 jugadores que capturan
// el mismo draft de Wild Rift, exigiendo coincidencia exacta de nicknames y >= 90% con roles.
type DraftSyncStore struct {
	mu      sync.Mutex
	lobbies map[uuid.UUID]*DraftLobbyEntry
}

var DraftSync = NewDraftSyncStore()

func NewDraftSyncStore() *DraftSyncStore {
	return &DraftSyncStore{
		lobbies: make(map[uuid.UUID]*DraftLobbyEntry),
	}
}

// BuildExactRosterSlots construye el roster limpio a partir de slots estructurados (o lista de strings legacy),
// preservando EXACTAMENTE mayúsculas, minúsculas, números y símbolos.
func BuildExactRosterSlots(slots []DraftRosterSlot, fallbackPlayers []string) []DraftRosterSlot {
	out := make([]DraftRosterSlot, 0, 5)
	seen := make(map[string]bool, 5)

	add := func(rawNick, rawRole, rawChamp string) {
		nick := ExactWRName(rawNick)
		if len([]rune(nick)) < 2 || seen[nick] {
			return
		}
		seen[nick] = true
		out = append(out, DraftRosterSlot{
			Nickname: nick,
			Role:     NormalizeRoleLabel(rawRole),
			Champion: strings.TrimSpace(rawChamp),
		})
	}

	for _, s := range slots {
		add(s.Nickname, s.Role, s.Champion)
	}
	if len(out) == 0 {
		for _, p := range fallbackPlayers {
			add(p, "", "")
		}
	}
	return out
}

// ComputeRosterSimilarity calcula la similitud [0.0..1.0] entre dos capturas del draft
// basándose EXCLUSIVAMENTE en los nicknames exactos (sin depender de roles ni campeones,
// ya que los jugadores pueden cambiar de línea o campeón durante el draft):
// - Cada nickname debe coincidir de forma ESTRICTA (mayúsculas, minúsculas, números, espacios y símbolos).
// - Si 5/5 nicknames coinciden exactamente -> 1.00 (>= 0.80, MATCH).
// - Si 4/5 nicknames coinciden exactamente -> 0.80 (>= 0.80, MATCH; tolera 1 nombre largo partido en 2 líneas).
// - Si difieren 2 o más nicknames (<= 3/5) -> <= 0.60 (< 0.80, NO MATCH).
func ComputeRosterSimilarity(a, b []DraftRosterSlot) (ratio float64, matchedNicknames int) {
	if len(a) < 2 || len(b) < 2 {
		return 0, 0
	}

	mapB := make(map[string]DraftRosterSlot, len(b))
	for _, sb := range b {
		mapB[sb.Nickname] = sb
	}

	exactNicks := 0
	for _, sa := range a {
		if _, ok := mapB[sa.Nickname]; !ok {
			continue
		}
		exactNicks++
	}

	denom := len(a)
	if len(b) > denom {
		denom = len(b)
	}
	nickRatio := float64(exactNicks) / float64(denom)
	return math.Round(nickRatio*1000) / 1000, exactNicks
}

func (s *DraftSyncStore) pruneLocked(now time.Time) {
	for id, entry := range s.lobbies {
		if now.After(entry.ExpiresAt) {
			delete(s.lobbies, id)
		}
	}
}

func cloneLobbyEntry(e *DraftLobbyEntry) *DraftLobbyEntry {
	if e == nil {
		return nil
	}
	cp := *e
	cp.Slots = append([]DraftRosterSlot(nil), e.Slots...)
	cp.SlotByNickname = make(map[string]DraftRosterSlot, len(e.SlotByNickname))
	for k, v := range e.SlotByNickname {
		cp.SlotByNickname[k] = v
	}
	cp.MemberIDs = make(map[uuid.UUID]struct{}, len(e.MemberIDs))
	for k := range e.MemberIDs {
		cp.MemberIDs[k] = struct{}{}
	}
	cp.NotifiedUserIDs = make(map[uuid.UUID]struct{}, len(e.NotifiedUserIDs))
	for k := range e.NotifiedUserIDs {
		cp.NotifiedUserIDs[k] = struct{}{}
	}
	cp.PairDecisions = make(map[uuid.UUID]map[uuid.UUID]string, len(e.PairDecisions))
	for k, inner := range e.PairDecisions {
		innerCopy := make(map[uuid.UUID]string, len(inner))
		for tk, tv := range inner {
			innerCopy[tk] = tv
		}
		cp.PairDecisions[k] = innerCopy
	}
	return &cp
}

// FindMatchingLobby busca un lobby activo cuya similitud con la captura actual sea >= 80%.
// Devuelve un snapshot clonado para evitar data races tras liberar el mutex.
func (s *DraftSyncStore) FindMatchingLobby(slots []DraftRosterSlot, now time.Time) (*DraftLobbyEntry, int, float64) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.pruneLocked(now)

	var best *DraftLobbyEntry
	bestRatio := 0.0
	bestOverlap := 0

	for _, entry := range s.lobbies {
		if len(entry.MemberIDs) >= 5 {
			continue
		}
		ratio, ov := ComputeRosterSimilarity(slots, entry.Slots)
		if ratio >= MinDraftMatchRatio && ratio > bestRatio {
			bestRatio = ratio
			bestOverlap = ov
			best = entry
		}
	}
	return cloneLobbyEntry(best), bestOverlap, bestRatio
}

// RegisterLobby registra un nuevo lobby en espera cuando el Jugador A captura primero.
func (s *DraftSyncStore) RegisterLobby(roomID uuid.UUID, lkRoomName string, hostID uuid.UUID, slots []DraftRosterSlot, now time.Time) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.pruneLocked(now)

	byNick := make(map[string]DraftRosterSlot, len(slots))
	for _, sl := range slots {
		byNick[sl.Nickname] = sl
	}

	s.lobbies[roomID] = &DraftLobbyEntry{
		RoomID:          roomID,
		LiveKitRoomName: lkRoomName,
		HostUserID:      hostID,
		Slots:           slots,
		SlotByNickname:  byNick,
		MemberIDs:       map[uuid.UUID]struct{}{hostID: {}},
		NotifiedUserIDs: make(map[uuid.UUID]struct{}),
		PairDecisions:   make(map[uuid.UUID]map[uuid.UUID]string),
		CreatedAt:       now,
		ExpiresAt:       now.Add(DraftSyncTTL),
	}
}

// SetLobbyPingMeta guarda la tarjeta del host y los candidatos notificados para consultar pings pendientes (50% opacidad).
func (s *DraftSyncStore) SetLobbyPingMeta(roomID uuid.UUID, hostCard DraftHostCardInfo, notifiedIDs []uuid.UUID) {
	s.mu.Lock()
	defer s.mu.Unlock()
	entry, ok := s.lobbies[roomID]
	if !ok {
		return
	}
	entry.HostCard = hostCard
	if entry.NotifiedUserIDs == nil {
		entry.NotifiedUserIDs = make(map[uuid.UUID]struct{}, len(notifiedIDs))
	}
	for _, id := range notifiedIDs {
		entry.NotifiedUserIDs[id] = struct{}{}
	}
}

// PendingPingsForUser devuelve los lobbies activos recientes (<= 90s) donde este usuario fue notificado
// pero todavía no ha tomado su captura de confirmación.
func (s *DraftSyncStore) PendingPingsForUser(userID uuid.UUID, now time.Time) []PendingDraftPing {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.pruneLocked(now)

	out := make([]PendingDraftPing, 0, 2)
	for _, entry := range s.lobbies {
		if entry.HostUserID == userID {
			continue
		}
		if _, alreadyMember := entry.MemberIDs[userID]; alreadyMember {
			continue
		}
		if _, wasNotified := entry.NotifiedUserIDs[userID]; !wasNotified {
			continue
		}
		if now.Sub(entry.CreatedAt) > 90*time.Second {
			continue
		}
		out = append(out, PendingDraftPing{
			RoomID:    entry.RoomID,
			Host:      entry.HostCard,
			CreatedAt: entry.CreatedAt,
		})
	}
	return out
}

// SetPairDecision registra la decisión manual de `fromUserID` sobre `targetUserID` ("accept" | "reject").
// Solo cuando AMBOS hacen "accept" devuelve mutualAccepted=true; si cualquiera hace "reject" devuelve rejected=true.
func (s *DraftSyncStore) SetPairDecision(roomID, fromUserID, targetUserID uuid.UUID, action string, now time.Time) (mutualAccepted bool, rejected bool, lkRoomName string, ok bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.pruneLocked(now)

	entry, exists := s.lobbies[roomID]
	if !exists {
		return false, false, "", false
	}
	if entry.PairDecisions == nil {
		entry.PairDecisions = make(map[uuid.UUID]map[uuid.UUID]string)
	}
	if entry.PairDecisions[fromUserID] == nil {
		entry.PairDecisions[fromUserID] = make(map[uuid.UUID]string)
	}
	entry.PairDecisions[fromUserID][targetUserID] = action
	entry.ExpiresAt = now.Add(DraftSyncTTL)

	otherDecision := ""
	if m := entry.PairDecisions[targetUserID]; m != nil {
		otherDecision = m[fromUserID]
	}

	if action == "reject" || otherDecision == "reject" {
		return false, true, entry.LiveKitRoomName, true
	}
	if action == "accept" && otherDecision == "accept" {
		return true, false, entry.LiveKitRoomName, true
	}
	return false, false, entry.LiveKitRoomName, true
}

// IsSoleMember devuelve true si `userID` es actualmente el único miembro registrado en el lobby.
// Evita que el Jugador A haga self-match si vuelve a tocar el botón de llamada antes de que B capture.
func (s *DraftSyncStore) IsSoleMember(roomID, userID uuid.UUID) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	entry, ok := s.lobbies[roomID]
	if !ok {
		return false
	}
	if len(entry.MemberIDs) != 1 {
		return false
	}
	_, exists := entry.MemberIDs[userID]
	return exists
}

// RefreshWaitingLobby actualiza los slots (campeones/roles más recientes) y renueva el TTL/CreatedAt
// de un lobby donde el host volvió a capturar mientras esperaba a sus aliados.
func (s *DraftSyncStore) RefreshWaitingLobby(roomID uuid.UUID, latestSlots []DraftRosterSlot, now time.Time) {
	s.mu.Lock()
	defer s.mu.Unlock()
	entry, ok := s.lobbies[roomID]
	if !ok {
		return
	}
	byNick := make(map[string]DraftRosterSlot, len(latestSlots))
	for _, sl := range latestSlots {
		byNick[sl.Nickname] = sl
	}
	entry.Slots = latestSlots
	entry.SlotByNickname = byNick
	entry.CreatedAt = now
	entry.ExpiresAt = now.Add(DraftSyncTTL)
}

// EnsureLobbyForPairDecisions rehidrata en memoria un lobby existente en BD cuyo TTL expiró
// (o tras reinicio del servidor) para que el consentimiento mutuo A <-> B nunca quede atascado.
func (s *DraftSyncStore) EnsureLobbyForPairDecisions(roomID uuid.UUID, lkRoomName string, hostID uuid.UUID, memberIDs []uuid.UUID, now time.Time) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if entry, ok := s.lobbies[roomID]; ok {
		entry.ExpiresAt = now.Add(DraftSyncTTL)
		return
	}
	members := make(map[uuid.UUID]struct{}, len(memberIDs)+1)
	if hostID != uuid.Nil {
		members[hostID] = struct{}{}
	}
	for _, id := range memberIDs {
		if id != uuid.Nil {
			members[id] = struct{}{}
		}
	}
	s.lobbies[roomID] = &DraftLobbyEntry{
		RoomID:          roomID,
		LiveKitRoomName: lkRoomName,
		HostUserID:      hostID,
		SlotByNickname:  make(map[string]DraftRosterSlot),
		MemberIDs:       members,
		NotifiedUserIDs: make(map[uuid.UUID]struct{}),
		PairDecisions:   make(map[uuid.UUID]map[uuid.UUID]string),
		CreatedAt:       now,
		ExpiresAt:       now.Add(DraftSyncTTL),
	}
}

// AddMember añade un jugador sincronizado (B, C, D o E), actualiza campeones/roles más recientes
// y renueva el TTL del lobby.
func (s *DraftSyncStore) AddMember(roomID, userID uuid.UUID, latestSlots []DraftRosterSlot, now time.Time) ([]uuid.UUID, map[string]DraftRosterSlot) {
	s.mu.Lock()
	defer s.mu.Unlock()

	entry, ok := s.lobbies[roomID]
	if !ok {
		return nil, nil
	}
	entry.MemberIDs[userID] = struct{}{}
	entry.ExpiresAt = now.Add(DraftSyncTTL)

	// Enriquecer campeones o roles que hayan aparecido en la captura más reciente
	for _, sl := range latestSlots {
		if prev, exists := entry.SlotByNickname[sl.Nickname]; exists {
			if sl.Champion != "" {
				prev.Champion = sl.Champion
			}
			if sl.Role != "" && prev.Role == "" {
				prev.Role = sl.Role
			}
			entry.SlotByNickname[sl.Nickname] = prev
		}
	}

	members := make([]uuid.UUID, 0, len(entry.MemberIDs))
	for id := range entry.MemberIDs {
		members = append(members, id)
	}
	snapshot := make(map[string]DraftRosterSlot, len(entry.SlotByNickname))
	for k, v := range entry.SlotByNickname {
		snapshot[k] = v
	}
	return members, snapshot
}
