package models

import (
	"time"

	"github.com/google/uuid"
)

// CoachPlayerProfile almacena el perfil de estadísticas extraído por Gemini Vision,
// la memoria compacta para Aureon, las fechas de bloqueo (30 días) por campo
// y el control de gasto mensual en USD (tope de $1.50/mes).
type CoachPlayerProfile struct {
	ID                 uint      `gorm:"primaryKey" json:"id"`
	UserID             uuid.UUID `gorm:"type:uuid;uniqueIndex:coach_player_profiles_user_id_key;not null" json:"user_id"`
	VisibleSummary     string    `gorm:"type:text" json:"visible_summary"`
	LocalAiMemory      string    `gorm:"type:text" json:"local_ai_memory"`
	SlotTimestampsJSON string    `gorm:"type:text" json:"slot_timestamps_json"`
	MonthlySpendUSD    float64   `gorm:"default:0" json:"monthly_spend_usd"`
	SpendPeriod        string    `gorm:"size:7;default:''" json:"spend_period"`
	CreatedAt          time.Time `json:"created_at"`
	UpdatedAt          time.Time `json:"updated_at"`
}
