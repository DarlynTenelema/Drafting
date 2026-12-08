package voice

import (
	"testing"
	"time"

	"github.com/google/uuid"
)

func TestDraftRosterExactCaseSensitiveSyncAnd90PercentRoleSwap(t *testing.T) {
	store := NewDraftSyncStore()
	now := time.Now().UTC()

	// Jugador A captura su draft real con nombres exactos + roles + campeones
	slotsA := BuildExactRosterSlots([]DraftRosterSlot{
		{Nickname: "Sett Zed y Zeri", Role: "Baron", Champion: "K'Sante"},
		{Nickname: "T1 ortega", Role: "Jungle", Champion: "Nocturne"},
		{Nickname: "koko", Role: "Mid", Champion: "Aurora"},
		{Nickname: "IDK MILOOO", Role: "Dragon", Champion: "Jhin"},
		{Nickname: "PoCHo", Role: "Support", Champion: "Braum"},
	}, nil)

	roomID := uuid.New()
	hostID := uuid.New()
	store.RegisterLobby(roomID, "wr_test_room", hostID, slotsA, now)

	// 1. Si difieren 2 nicknames (3/5 = 60% < 80%) -> NO debe coincidir
	slotsTooManyDiffs := BuildExactRosterSlots([]DraftRosterSlot{
		{Nickname: "Sett Zed y Zeri", Role: "Baron"},
		{Nickname: "T1 ortega", Role: "Jungle"},
		{Nickname: "koko", Role: "Mid"},
		{Nickname: "otro_adc", Role: "Dragon"},
		{Nickname: "pocho", Role: "Support"},
	}, nil)
	if matched, _, ratio := store.FindMatchingLobby(slotsTooManyDiffs, now.Add(10*time.Second)); matched != nil {
		t.Fatalf("expected NO match when only 3/5 nicknames match, got ratio=%.3f", ratio)
	}

	// 1b. Si 4/5 nicknames coinciden exactamente y 1 nombre largo perdió 1 letra por OCR -> 80% (>= 80%, SÍ sincroniza)
	slotsOneOcrGlitch := BuildExactRosterSlots([]DraftRosterSlot{
		{Nickname: "Sett Zed y Zer", Role: "Baron"},
		{Nickname: "T1 ortega", Role: "Jungle"},
		{Nickname: "koko", Role: "Mid"},
		{Nickname: "IDK MILOOO", Role: "Dragon"},
		{Nickname: "PoCHo", Role: "Support"},
	}, nil)
	if matched, ov, ratio := store.FindMatchingLobby(slotsOneOcrGlitch, now.Add(12*time.Second)); matched == nil || ov != 4 || ratio < MinDraftMatchRatio {
		t.Fatalf("expected 4/5 OCR-tolerant match (>= 80%%), got matched=%v ov=%d ratio=%.3f", matched, ov, ratio)
	}

	// 2. Mismos 5 nicknames EXACTOS pero 2 jugadores cambiaron de línea (Baron <-> Mid) -> 94% (>= 90%, SÍ sincroniza)
	slotsRoleSwap := BuildExactRosterSlots([]DraftRosterSlot{
		{Nickname: "Sett Zed y Zeri", Role: "Mid", Champion: "K'Sante"},
		{Nickname: "T1 ortega", Role: "Jungle", Champion: "Nocturne"},
		{Nickname: "koko", Role: "Baron", Champion: "Aurora"},
		{Nickname: "IDK MILOOO", Role: "Dragon", Champion: "Jhin"},
		{Nickname: "PoCHo", Role: "Support", Champion: "Braum"},
	}, nil)
	matched, ov, ratio := store.FindMatchingLobby(slotsRoleSwap, now.Add(15*time.Second))
	if matched == nil || matched.RoomID != roomID || ov != 5 || ratio < MinDraftMatchRatio {
		t.Fatalf("expected match >= 90%% with role swap, got matched=%v ov=%d ratio=%.3f", matched, ov, ratio)
	}

	// 3. Escala a 5 jugadores: B, C, D, E se unen todos a la misma sala
	for i := 0; i < 4; i++ {
		members, _ := store.AddMember(roomID, uuid.New(), slotsRoleSwap, now.Add(20*time.Second))
		if len(members) != i+2 {
			t.Fatalf("expected %d members, got %d", i+2, len(members))
		}
	}

	// 4. Un 6to jugador ya no puede entrar porque el lobby alcanzó 5/5
	if fullMatch, _, _ := store.FindMatchingLobby(slotsRoleSwap, now.Add(25*time.Second)); fullMatch != nil {
		t.Fatalf("expected full 5/5 lobby not to match a 6th player")
	}
}

func TestDraftRosterSyncOnlyNamesIgnoresChampionAndRoleChanges(t *testing.T) {
	store := NewDraftSyncStore()
	now := time.Now().UTC()

	// Roster real de la captura de prueba del usuario (incluyendo nombres con mayúsculas/minúsculas y espacios)
	slotsA := BuildExactRosterSlots([]DraftRosterSlot{
		{Nickname: "XxtheyearxX", Champion: "Lee Sin"},
		{Nickname: "MadnessTartaros", Champion: "Galio"},
		{Nickname: "Adrianotwog", Champion: "Senna"},
		{Nickname: "Paladyn", Champion: "Kai'Sa"},
		{Nickname: "Sett Zed y Zeris", Champion: "Renekton"},
	}, nil)

	roomID := uuid.New()
	store.RegisterLobby(roomID, "wr_real_test", uuid.New(), slotsA, now)

	// Jugador B captura en otro momento (cambiaron campeones y roles), pero los 5 nicknames son EXACTOS -> 100% MATCH
	slotsB := BuildExactRosterSlots([]DraftRosterSlot{
		{Nickname: "XxtheyearxX", Champion: "Viego"},
		{Nickname: "MadnessTartaros", Champion: ""},
		{Nickname: "Adrianotwog", Champion: "Thresh"},
		{Nickname: "Paladyn", Champion: "Jinx"},
		{Nickname: "Sett Zed y Zeris", Champion: "Aatrox"},
	}, nil)

	matched, ov, ratio := store.FindMatchingLobby(slotsB, now.Add(20*time.Second))
	if matched == nil || matched.RoomID != roomID || ov != 5 || ratio != 1.0 {
		t.Fatalf("expected exact 5/5 match ignoring champion changes, got matched=%v ov=%d ratio=%.3f", matched, ov, ratio)
	}
}

func TestMutualPairConsentAndPendingPings(t *testing.T) {
	store := NewDraftSyncStore()
	now := time.Now().UTC()
	roomID := uuid.New()
	userA := uuid.New()
	userB := uuid.New()
	userC := uuid.New()

	slots := BuildExactRosterSlots([]DraftRosterSlot{
		{Nickname: "XxtheyearxX"},
		{Nickname: "MadnessTartaros"},
		{Nickname: "Sett Zed y Zeris"},
	}, nil)
	store.RegisterLobby(roomID, "wr_pair_test", userA, slots, now)
	store.SetLobbyPingMeta(roomID, DraftHostCardInfo{
		UserID:      userA,
		Nickname:    "Sett Zed y Zeris",
		CardColor:   "green",
		VoicePoints: 90,
	}, []uuid.UUID{userB, userC})

	// B tiene ping pendiente al 50% dentro de los 90s
	pings := store.PendingPingsForUser(userB, now.Add(30*time.Second))
	if len(pings) != 1 || pings[0].Host.Nickname != "Sett Zed y Zeris" {
		t.Fatalf("expected 1 pending ping for B, got %+v", pings)
	}
	// Expira después de 90s
	if expired := store.PendingPingsForUser(userB, now.Add(95*time.Second)); len(expired) != 0 {
		t.Fatalf("expected pending ping to expire after 90s")
	}

	// A acepta a B -> todavía esperando a B (no conecta aún)
	mutual, rej, _, ok := store.SetPairDecision(roomID, userA, userB, "accept", now.Add(40*time.Second))
	if !ok || mutual || rej {
		t.Fatalf("expected waiting_peer when only A accepted, got mutual=%v rej=%v", mutual, rej)
	}
	// B acepta a A -> ahora SÍ es mutuo
	mutual, rej, _, ok = store.SetPairDecision(roomID, userB, userA, "accept", now.Add(45*time.Second))
	if !ok || !mutual || rej {
		t.Fatalf("expected mutual accept when both A and B accept, got mutual=%v rej=%v", mutual, rej)
	}

	// A acepta a C, pero C rechaza a A -> rechazado en ambos sentidos
	_, _, _, _ = store.SetPairDecision(roomID, userA, userC, "accept", now.Add(50*time.Second))
	mutual, rej, _, ok = store.SetPairDecision(roomID, userC, userA, "reject", now.Add(55*time.Second))
	if !ok || mutual || !rej {
		t.Fatalf("expected rejected when C declines A, got mutual=%v rej=%v", mutual, rej)
	}
}

func TestSoleMemberAndRehydratedPairDecisions(t *testing.T) {
	store := NewDraftSyncStore()
	now := time.Now().UTC()
	roomID := uuid.New()
	userA := uuid.New()
	userB := uuid.New()

	slots := BuildExactRosterSlots([]DraftRosterSlot{
		{Nickname: "Sett Zed y Zeri"},
		{Nickname: "T1 ortega"},
	}, nil)

	store.RegisterLobby(roomID, "wr_sole_test", userA, slots, now)
	if !store.IsSoleMember(roomID, userA) {
		t.Fatalf("expected userA to be sole member before anyone else joins")
	}
	if store.IsSoleMember(roomID, userB) {
		t.Fatalf("expected userB NOT to be sole member")
	}

	store.RefreshWaitingLobby(roomID, slots, now.Add(30*time.Second))
	if !store.IsSoleMember(roomID, userA) {
		t.Fatalf("expected userA to remain sole member after RefreshWaitingLobby")
	}

	// Una vez que B se une, ya no es miembro único
	store.AddMember(roomID, userB, slots, now.Add(40*time.Second))
	if store.IsSoleMember(roomID, userA) {
		t.Fatalf("expected IsSoleMember to be false after userB joined")
	}

	// Simular expiración del lobby (> 4 min) o reinicio de servidor -> rehidratar para pair-decision
	expiredTime := now.Add(10 * time.Minute)
	if _, _, _, ok := store.SetPairDecision(roomID, userA, userB, "accept", expiredTime); ok {
		t.Fatalf("expected lobby to be expired before rehydration")
	}

	store.EnsureLobbyForPairDecisions(roomID, "wr_sole_test", userA, []uuid.UUID{userA, userB}, expiredTime)
	mutual, rej, _, ok := store.SetPairDecision(roomID, userA, userB, "accept", expiredTime)
	if !ok || mutual || rej {
		t.Fatalf("expected waiting_peer after rehydration + A accept, got ok=%v mutual=%v rej=%v", ok, mutual, rej)
	}
	mutual, rej, lkRoom, ok := store.SetPairDecision(roomID, userB, userA, "accept", expiredTime.Add(2*time.Second))
	if !ok || !mutual || rej || lkRoom != "wr_sole_test" {
		t.Fatalf("expected mutual accept after rehydration + B accept, got ok=%v mutual=%v rej=%v room=%q", ok, mutual, rej, lkRoom)
	}
}
