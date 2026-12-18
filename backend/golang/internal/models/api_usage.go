package models

import (
	"time"

	"github.com/google/uuid"
)

type ApiUsage struct {
	BaseUUIDModel
	UserID     uuid.UUID `gorm:"type:uuid;not null;index:idx_api_usages_user_created"`
	TokensUsed int       `gorm:"default:0"` // Tracks Gemini token usage for cost deduction
	CreatedAt  time.Time `gorm:"index:idx_api_usages_user_created"`
}
