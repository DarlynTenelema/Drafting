package voice

import (
	"testing"
	"time"

	"backend/internal/models"
)

func TestExactWRNamePreservesCaseAndSymbols(t *testing.T) {
	if got := ExactWRName("  PoCHo  "); got != "PoCHo" {
		t.Fatalf("expected exact 'PoCHo', got %q", got)
	}
	if ExactWRName("PoCHo") == ExactWRName("pocho") {
		t.Fatalf("case sensitivity must distinguish PoCHo and pocho")
	}
	nick, tag := ParseExactNicknameAndTag("XxNickxX#LAN1")
	if nick != "XxNickxX" || tag != "LAN1" {
		t.Fatalf("expected XxNickxX and LAN1, got %q and %q", nick, tag)
	}
	if got := ExactWRName("Clown   P0ss1"); got != "Clown P0ss1" {
		t.Fatalf("expected collapsed spaces preserving numbers/case, got %q", got)
	}
}

func TestPointsToCardColorThresholds(t *testing.T) {
	cases := []struct {
		points int
		want   string
	}{
		{100, models.VoiceCardGreen},
		{81, models.VoiceCardGreen},
		{80, models.VoiceCardBlue},
		{61, models.VoiceCardBlue},
		{60, models.VoiceCardYellow},
		{41, models.VoiceCardYellow},
		{40, models.VoiceCardOrange},
		{21, models.VoiceCardOrange},
		{20, models.VoiceCardRed},
		{0, models.VoiceCardRed},
	}
	for _, tc := range cases {
		if got := CardColorForPoints(tc.points); got != tc.want {
			t.Fatalf("points=%d: expected %s, got %s", tc.points, tc.want, got)
		}
	}
}

func TestDailyRecoveryCapsAtBlue80(t *testing.T) {
	now := time.Now().UTC()
	threeDaysAgo := now.Add(-73 * time.Hour)

	// Usuario en 50 (Amarillo) tras 3 días -> +6 puntos -> 56
	next, rec, upd := ApplyDailyRecovery(50, &threeDaysAgo, now)
	if next != 56 || rec != 6 || !upd {
		t.Fatalf("expected 56 (+6), got next=%d rec=%d upd=%v", next, rec, upd)
	}

	// Usuario en 78 tras 3 días -> tope en 80 (Azul), nunca sube solo a Verde
	next2, rec2, upd2 := ApplyDailyRecovery(78, &threeDaysAgo, now)
	if next2 != 80 || rec2 != 2 || !upd2 {
		t.Fatalf("expected cap at 80 (+2), got next=%d rec=%d upd=%v", next2, rec2, upd2)
	}

	// Usuario ya en 82 (Verde) -> no recibe recuperación diaria
	next3, rec3, upd3 := ApplyDailyRecovery(82, &threeDaysAgo, now)
	if next3 != 82 || rec3 != 0 || upd3 {
		t.Fatalf("expected no recovery above 80, got next=%d rec=%d upd=%v", next3, rec3, upd3)
	}
}

func TestMatchPointsDeltaRules(t *testing.T) {
	// Remake (< 3:30 min) -> 0
	if d := CalculateMatchPointsDelta(180, 0, 0); d != 0 {
		t.Fatalf("remake should be 0, got %d", d)
	}
	// Partida real (>= 15 min) limpia -> +1
	if d := CalculateMatchPointsDelta(1020, 0, 0); d != 1 {
		t.Fatalf("clean 17m match should be +1, got %d", d)
	}
	// 5 compañeros lo desconectaron -> -5 (ej. 83 - 5 = 78)
	if d := CalculateMatchPointsDelta(420, 5, 0); d != -5 {
		t.Fatalf("5 peer disconnects should be -5, got %d", d)
	}
}
