package models

import (
	"time"

	"github.com/google/uuid"
)

// SystemBugReport almacena los reportes enviados por los usuarios cuando el sistema
// de detección o recomendación se equivocó o mostró algo inesperado, incluyendo
// hasta 3 capturas de pantalla en base64 comprimidas.
type SystemBugReport struct {
	ID          uuid.UUID `gorm:"type:uuid;default:gen_random_uuid();primaryKey" json:"id"`
	UserID      uuid.UUID `gorm:"type:uuid;index;not null" json:"user_id"`
	UserEmail   string    `gorm:"size:160;default:''" json:"user_email"`
	UserName    string    `gorm:"size:120;default:''" json:"user_name"`
	Phase       string    `gorm:"size:80;default:'Otro'" json:"phase"`
	Description string    `gorm:"type:text;default:''" json:"description"`
	ImagesJSON  string    `gorm:"type:text;not null" json:"-"`
	ImageCount  int       `gorm:"default:0" json:"image_count"`
	AppVersion  string    `gorm:"size:40;default:''" json:"app_version"`
	Status      string    `gorm:"size:24;index;default:'pending'" json:"status"`
	CreatedAt   time.Time `gorm:"index" json:"created_at"`
	UpdatedAt   time.Time `json:"updated_at"`
}
