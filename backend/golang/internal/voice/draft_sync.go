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
	MinDraftMatchRatio = 0.90 // >= 90% de similitud (tolera intercambio de rol/línea, exige nombres exactos)
)

// DraftRosterSlot representa un slot del draft aliado leído por visión local:
// nickname exacto (case-sensitive + símbolos), #tag opcional, rol y campeón (o vacío si aún no elige).
type DraftRosterSlot struct {
	Nickname string `json:"nickname"`
	Tag      string `json:"tag,omitempty"`
	Role     string `json:"role,omitempty"`
	Champion string `json:"champion,omitempty"`
}

// DraftLobbyEntry representa un lobby de draft de Wild Rift activo esperando sincronización mutua.
type DraftLobbyEntry struct {
	RoomID          uuid.UUID
	LiveKitRoomName string
	HostUserID      uuid.UUID
	Slots           []DraftRosterSlot
	SlotByNickname  map[string]DraftRosterSlot
	MemberIDs       map[uuid.UUID]struct{}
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

	add := func(rawNick, rawTag, rawRole, rawChamp string) {
		nick, parsedTag := ParseExactNicknameAndTag(rawNick)
		if len([]rune(nick)) < 2 || seen[nick] {
			return
		}
		tag := NormalizeWRTag(rawTag)
		if tag == "" {
			tag = parsedTag
		}
		seen[nick] = true
		out = append(out, DraftRosterSlot{
			Nickname: nick,
			Tag:      tag,
			Role:     NormalizeRoleLabel(rawRole),
			Champion: strings.TrimSpace(rawChamp),
		})
	}

	for _, s := range slots {
		add(s.Nickname, s.Tag, s.Role, s.Champion)
	}
	if len(out) == 0 {
		for _, p := range fallbackPlayers {
			add(p, "", "", "")
		}
	}
	return out
}

// ComputeRosterSimilarity calcula la similitud [0.0..1.0] entre dos capturas del draft:
// - Los nicknames deben coincidir de forma ESTRICTA (mayúsculas, minúsculas, números y símbolos).
// - El peso es 85% nicknames exactos + 15% roles:
//   * Si los 5 nicknames coinciden exactamente y 1-2 jugadores cambiaron de línea/rol -> ~94% (>= 90%, MATCH).
//   * Si falta o difiere incluso 1 nickname (ej. "PoCHo" vs "pocho") -> <= 80% (< 90%, NO MATCH).
// - Si ninguno trae roles (fallback manual), evalúa 100% sobre nicknames exactos (>= 90%).
func ComputeRosterSimilarity(a, b []DraftRosterSlot) (ratio float64, matchedNicknames int) {
	if len(a) < 2 || len(b) < 2 {
		return 0, 0
	}

	mapB := make(map[string]DraftRosterSlot, len(b))
	hasRolesB := false
	for _, sb := range b {
		mapB[sb.Nickname] = sb
		if sb.Role != "" {
			hasRolesB = true
		}
	}

	hasRolesA := false
	exactNicks := 0
	exactRoles := 0
	for _, sa := range a {
		if sa.Role != "" {
			hasRolesA = true
		}
		sb, ok := mapB[sa.Nickname]
		if !ok {
			continue
		}
		// Si ambos incluyen #TAG, también deben coincidir
		if sa.Tag != "" && sb.Tag != "" && sa.Tag != sb.Tag {
			continue
		}
		exactNicks++
		if sa.Role != "" && sb.Role != "" && sa.Role == sb.Role {
			exactRoles++
		}
	}

	denom := len(a)
	if len(b) > denom {
		denom = len(b)
	}
	nickRatio := float64(exactNicks) / float64(denom)

	if hasRolesA && hasRolesB {
		roleRatio := float64(exactRoles) / float64(denom)
		score := 0.85*nickRatio + 0.15*roleRatio
		return math.Round(score*1000) / 1000, exactNicks
	}

	return math.Round(nickRatio*1000) / 1000, exactNicks
}

func (s *DraftSyncStore) pruneLocked(now time.Time) {
	for id, entry := range s.lobbies {
		if now.After(entry.ExpiresAt) {
			delete(s.lobbies, id)
		}
	}
}

// FindMatchingLobby busca un lobby activo cuya similitud con la captura actual sea >= 90%.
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
	return best, bestOverlap, bestRatio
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
