package models

import (
	"time"

	"github.com/google/uuid"
)

// CoachPlayerProfile almacena el perfil de estadísticas extraído por Gemini Vision
// junto con la memoria compacta para Aureon Local y las fechas de bloqueo (7 días) por campo.
type CoachPlayerProfile struct {
	ID                 uint      `gorm:"primaryKey" json:"id"`
	UserID             uuid.UUID `gorm:"type:uuid;uniqueIndex;not null" json:"user_id"`
	VisibleSummary     string    `gorm:"type:text" json:"visible_summary"`
	LocalAiMemory      string    `gorm:"type:text" json:"local_ai_memory"`
	SlotTimestampsJSON string    `gorm:"type:text" json:"slot_timestamps_json"`
	CreatedAt          time.Time `json:"created_at"`
	UpdatedAt          time.Time `json:"updated_at"`
}
