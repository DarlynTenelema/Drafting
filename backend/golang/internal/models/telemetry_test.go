package models

import (
	"testing"
	"time"
)

func TestNormalizeTelemetrySlug(t *testing.T) {
	cases := map[string]string{
		"  Coach Chat ":  "coach_chat",
		"manual-draft":   "manual_draft",
		"index/home":     "index_home",
		"Wombo 5v5!!":    "wombo_5v5",
		"   ":            "",
	}
	for in, want := range cases {
		if got := NormalizeTelemetrySlug(in); got != want {
			t.Fatalf("NormalizeTelemetrySlug(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestComputeChurnRisk(t *testing.T) {
	now := time.Date(2026, 12, 19, 12, 0, 0, 0, time.UTC)
	if got := ComputeChurnRisk(now.Add(-12*time.Hour), now); got != ChurnRiskActive {
		t.Fatalf("expected active, got %s", got)
	}
	if got := ComputeChurnRisk(now.Add(-72*time.Hour), now); got != ChurnRiskCooling {
		t.Fatalf("expected cooling, got %s", got)
	}
	if got := ComputeChurnRisk(now.Add(-7*24*time.Hour), now); got != ChurnRiskAtRisk {
		t.Fatalf("expected at_risk, got %s", got)
	}
	if got := ComputeChurnRisk(now.Add(-20*24*time.Hour), now); got != ChurnRiskDormant {
		t.Fatalf("expected dormant, got %s", got)
	}
}

func TestUserEngagementStatsStreakAndFavoriteScreen(t *testing.T) {
	var stats UserEngagementStats
	day1 := time.Date(2026, 12, 17, 10, 0, 0, 0, time.UTC)
	day2 := time.Date(2026, 12, 18, 15, 0, 0, 0, time.UTC)
	day2Later := time.Date(2026, 12, 18, 22, 0, 0, 0, time.UTC)
	day5 := time.Date(2026, 12, 21, 9, 0, 0, 0, time.UTC)

	stats.ApplyDailyActivity(day1)
	if stats.CurrentStreakDays != 1 || stats.MaxStreakDays != 1 {
		t.Fatalf("day1 streak unexpected: cur=%d max=%d", stats.CurrentStreakDays, stats.MaxStreakDays)
	}

	stats.ApplyDailyActivity(day2)
	if stats.CurrentStreakDays != 2 || stats.MaxStreakDays != 2 {
		t.Fatalf("day2 streak unexpected: cur=%d max=%d", stats.CurrentStreakDays, stats.MaxStreakDays)
	}

	// Mismo día no debe duplicar racha ni sesión
	stats.ApplyDailyActivity(day2Later)
	if stats.CurrentStreakDays != 2 || stats.TotalSessions != 2 {
		t.Fatalf("same-day activity should not increment streak/sessions: cur=%d sessions=%d", stats.CurrentStreakDays, stats.TotalSessions)
	}

	// Salto de días resetea racha actual pero conserva max_streak_days
	stats.ApplyDailyActivity(day5)
	if stats.CurrentStreakDays != 1 || stats.MaxStreakDays != 2 {
		t.Fatalf("gap should reset current streak and keep max: cur=%d max=%d", stats.CurrentStreakDays, stats.MaxStreakDays)
	}

	stats.IncrementScreenCount("index", 2)
	stats.IncrementScreenCount("coach_chat", 5)
	stats.IncrementScreenCount("trivia", 1)
	if stats.FavoriteScreen != "coach_chat" {
		t.Fatalf("expected favorite_screen=coach_chat, got %s", stats.FavoriteScreen)
	}
}
