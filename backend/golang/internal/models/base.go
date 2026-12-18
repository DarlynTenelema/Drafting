package models

import (
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// BaseUUIDModel encapsula la clave primaria UUID y el hook BeforeCreate reutilizable
// para evitar duplicar la inicialización de UUID en cada modelo de persistencia.
type BaseUUIDModel struct {
	ID uuid.UUID `gorm:"type:uuid;primary_key;default:gen_random_uuid()" json:"id"`
}

func (b *BaseUUIDModel) BeforeCreate(tx *gorm.DB) error {
	if b.ID == uuid.Nil {
		b.ID = uuid.New()
	}
	return nil
}
