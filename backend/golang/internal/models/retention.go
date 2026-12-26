package models

import (
	"time"

	"github.com/google/uuid"
)

// MatchAnalysisUsage controla el límite diario (3 análisis válidos/día para Free)
// de capturas de partida/perfil de Wild Rift.
type MatchAnalysisUsage struct {
	ID        uuid.UUID `gorm:"type:uuid;default:gen_random_uuid();primaryKey" json:"id"`
	UserID    uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_match_usage_user_date" json:"user_id"`
	UsageDate string    `gorm:"type:varchar(10);not null;uniqueIndex:idx_match_usage_user_date" json:"usage_date"`
	UsedCount int       `gorm:"not null;default:0" json:"used_count"`
	UpdatedAt time.Time `json:"updated_at"`
}

// DailyDraftVote registra el voto diario único de cada usuario en el Reto Diario de Draft.
type DailyDraftVote struct {
	ID             uuid.UUID `gorm:"type:uuid;default:gen_random_uuid();primaryKey" json:"id"`
	ChallengeDate  string    `gorm:"type:varchar(10);not null;uniqueIndex:idx_daily_vote_date_user" json:"challenge_date"`
	UserID         uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_daily_vote_date_user" json:"user_id"`
	SelectedOption string    `gorm:"type:varchar(80);not null" json:"selected_option"`
	IsCorrect      bool      `gorm:"not null;default:false" json:"is_correct"`
	CreatedAt      time.Time `json:"created_at"`
}

// DailyDraftStreak lleva la racha de días consecutivos completando el Reto Diario.
type DailyDraftStreak struct {
	UserID            uuid.UUID `gorm:"type:uuid;primaryKey" json:"user_id"`
	CurrentStreak     int       `gorm:"not null;default:0" json:"current_streak"`
	BestStreak        int       `gorm:"not null;default:0" json:"best_streak"`
	LastCompletedDate string    `gorm:"type:varchar(10);not null;default:''" json:"last_completed_date"`
	UpdatedAt         time.Time `json:"updated_at"`
}
