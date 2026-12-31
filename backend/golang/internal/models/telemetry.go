package models

import (
	"encoding/json"
	"strings"
	"time"

	"github.com/google/uuid"
)

const (
	ChurnRiskActive  = "active"
	ChurnRiskCooling = "cooling"
	ChurnRiskAtRisk  = "at_risk"
	ChurnRiskDormant = "dormant"

	DefaultTelemetryRetentionDays = 45
)

// TelemetryEvent almacena eventos ligeros de uso de pantallas/acciones.
// Se purga automáticamente tras 45 días para mantener la BD compacta en Supabase Free.
type TelemetryEvent struct {
	ID          uint64    `gorm:"primaryKey;autoIncrement" json:"id"`
	UserID      uuid.UUID `gorm:"type:uuid;not null;index:idx_telemetry_events_user_created" json:"user_id"`
	EventName   string    `gorm:"type:varchar(48);not null;index:idx_telemetry_events_name_created" json:"event_name"`
	ScreenName  string    `gorm:"type:varchar(48);not null;default:'';index:idx_telemetry_events_screen_created" json:"screen_name"`
	DurationSec int       `gorm:"not null;default:0" json:"duration_sec"`
	Metadata    string    `gorm:"type:jsonb;not null;default:'{}'" json:"metadata"`
	CreatedAt   time.Time `gorm:"not null;default:now();index:idx_telemetry_events_created_at;index:idx_telemetry_events_user_created;index:idx_telemetry_events_name_created;index:idx_telemetry_events_screen_created" json:"created_at"`
}

func (TelemetryEvent) TableName() string {
	return "telemetry_events"
}

// UserEngagementStats mantiene exactamente 1 fila por usuario con su resumen de retención,
// rachas diarias, pantalla favorita y nivel de riesgo de abandono (churn).
type UserEngagementStats struct {
	UserID            uuid.UUID `gorm:"type:uuid;primaryKey" json:"user_id"`
	FirstSeenAt       time.Time `gorm:"not null;default:now()" json:"first_seen_at"`
	LastSeenAt        time.Time `gorm:"not null;default:now();index:idx_user_engagement_last_seen" json:"last_seen_at"`
	LastActiveDate    string    `gorm:"type:varchar(10);not null;default:''" json:"last_active_date"`
	CurrentStreakDays int       `gorm:"not null;default:1;index:idx_user_engagement_streak" json:"current_streak_days"`
	MaxStreakDays     int       `gorm:"not null;default:1" json:"max_streak_days"`
	ActiveDays30d     int       `gorm:"column:active_days_30d;not null;default:1" json:"active_days_30d"`
	TotalSessions     int       `gorm:"not null;default:1" json:"total_sessions"`
	TotalEvents       int       `gorm:"not null;default:0" json:"total_events"`
	FavoriteScreen    string    `gorm:"type:varchar(48);not null;default:''" json:"favorite_screen"`
	ScreenCountsJSON  string    `gorm:"type:jsonb;not null;default:'{}'" json:"screen_counts_json"`
	ChurnRisk         string    `gorm:"type:varchar(16);not null;default:'active';index:idx_user_engagement_churn_risk" json:"churn_risk"`
	UpdatedAt         time.Time `gorm:"not null;default:now()" json:"updated_at"`
}

func (UserEngagementStats) TableName() string {
	return "user_engagement_stats"
}

// NormalizeTelemetrySlug limpia nombres de pantallas/eventos a un formato compacto y consistente.
func NormalizeTelemetrySlug(raw string) string {
	s := strings.ToLower(strings.TrimSpace(raw))
	if s == "" {
		return ""
	}
	var b strings.Builder
	b.Grow(len(s))
	lastUnderscore := false
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
			lastUnderscore = false
		} else if r == '_' || r == '-' || r == ' ' || r == '/' {
			if !lastUnderscore && b.Len() > 0 {
				b.WriteByte('_')
				lastUnderscore = true
			}
		}
		if b.Len() >= 48 {
			break
		}
	}
	return strings.Trim(b.String(), "_")
}

// ComputeChurnRisk clasifica el estado de retención según días desde la última actividad.
func ComputeChurnRisk(lastSeenAt, now time.Time) string {
	if lastSeenAt.IsZero() {
		return ChurnRiskDormant
	}
	days := now.UTC().Sub(lastSeenAt.UTC()).Hours() / 24.0
	switch {
	case days <= 2.0:
		return ChurnRiskActive
	case days <= 4.0:
		return ChurnRiskCooling
	case days <= 14.0:
		return ChurnRiskAtRisk
	default:
		return ChurnRiskDormant
	}
}

// ApplyDailyActivity actualiza racha diaria, último acceso y riesgo de abandono para un usuario.
func (s *UserEngagementStats) ApplyDailyActivity(now time.Time) {
	utcNow := now.UTC()
	today := utcNow.Format("2006-01-02")

	if s.FirstSeenAt.IsZero() {
		s.FirstSeenAt = utcNow
	}

	if s.LastActiveDate == "" {
		s.CurrentStreakDays = 1
		if s.MaxStreakDays < 1 {
			s.MaxStreakDays = 1
		}
		s.TotalSessions = maxInt(s.TotalSessions, 1)
	} else if s.LastActiveDate != today {
		prevDate, err := time.Parse("2006-01-02", s.LastActiveDate)
		todayDate, _ := time.Parse("2006-01-02", today)
		if err == nil && todayDate.Sub(prevDate) == 24*time.Hour {
			s.CurrentStreakDays++
		} else if err != nil || todayDate.After(prevDate) {
			s.CurrentStreakDays = 1
		}
		if s.CurrentStreakDays > s.MaxStreakDays {
			s.MaxStreakDays = s.CurrentStreakDays
		}
		s.TotalSessions++
	}

	s.LastActiveDate = today
	s.LastSeenAt = utcNow
	s.ChurnRisk = ChurnRiskActive
	s.UpdatedAt = utcNow
}

// IncrementScreenCount suma uso a una pantalla y recalcula favorite_screen.
func (s *UserEngagementStats) IncrementScreenCount(screen string, delta int) {
	norm := NormalizeTelemetrySlug(screen)
	if norm == "" || delta <= 0 {
		return
	}
	counts := make(map[string]int)
	if strings.TrimSpace(s.ScreenCountsJSON) != "" {
		_ = json.Unmarshal([]byte(s.ScreenCountsJSON), &counts)
	}
	counts[norm] += delta

	bestScreen := s.FavoriteScreen
	bestCount := -1
	for k, v := range counts {
		if v > bestCount || (v == bestCount && k < bestScreen) {
			bestScreen = k
			bestCount = v
		}
	}
	s.FavoriteScreen = bestScreen
	if raw, err := json.Marshal(counts); err == nil {
		s.ScreenCountsJSON = string(raw)
	}
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}
