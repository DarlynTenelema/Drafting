package models

import (
	"time"

	"github.com/google/uuid"
)

const (
	VoiceCardGreen  = "green"
	VoiceCardBlue   = "blue"
	VoiceCardYellow = "yellow"
	VoiceCardOrange = "orange"
	VoiceCardRed    = "red"

	VoiceRoomStatusPending = "pending"
	VoiceRoomStatusActive  = "active"
	VoiceRoomStatusClosed  = "closed"

	VoiceParticipantInvited  = "invited"
	VoiceParticipantJoined   = "joined"
	VoiceParticipantDeclined = "declined"
	VoiceParticipantLeft     = "left"
)

// VoiceRoom representa una sala efímera de chat de voz (2 a 5 jugadores de Wild Rift).
type VoiceRoom struct {
	ID              uuid.UUID  `gorm:"type:uuid;primary_key;default:gen_random_uuid()" json:"id"`
	LiveKitRoomName string     `gorm:"column:livekit_room_name;type:varchar(96);uniqueIndex:voice_rooms_livekit_room_name_key;not null" json:"livekit_room_name"`
	HostUserID      uuid.UUID  `gorm:"type:uuid;not null;index" json:"host_user_id"`
	Status          string     `gorm:"type:varchar(24);not null;default:'pending';index" json:"status"`
	MaxParticipants int        `gorm:"not null;default:5" json:"max_participants"`
	StartedAt       *time.Time `json:"started_at,omitempty"`
	EndedAt         *time.Time `json:"ended_at,omitempty"`
	CreatedAt       time.Time  `json:"created_at"`
	UpdatedAt       time.Time  `json:"updated_at"`
}

func (VoiceRoom) TableName() string {
	return "voice_rooms"
}

// VoiceRoomParticipant registra cada jugador invitado o conectado a una sala de voz.
type VoiceRoomParticipant struct {
	ID                  uuid.UUID  `gorm:"type:uuid;primary_key;default:gen_random_uuid()" json:"id"`
	RoomID              uuid.UUID  `gorm:"type:uuid;not null;uniqueIndex:uq_voice_participant_room_user" json:"room_id"`
	UserID              uuid.UUID  `gorm:"type:uuid;not null;uniqueIndex:uq_voice_participant_room_user;index" json:"user_id"`
	Status              string     `gorm:"type:varchar(24);not null;default:'invited'" json:"status"`
	JoinedAt            *time.Time `json:"joined_at,omitempty"`
	LeftAt              *time.Time `json:"left_at,omitempty"`
	DurationSeconds     int        `gorm:"not null;default:0" json:"duration_seconds"`
	WasEarlyHangup      bool       `gorm:"not null;default:false" json:"was_early_hangup"`
	HangupReason        string     `gorm:"type:varchar(32);default:''" json:"hangup_reason"`
	HangupTargetUserID  *uuid.UUID `gorm:"type:uuid" json:"hangup_target_user_id,omitempty"`
	CreatedAt           time.Time  `json:"created_at"`
	UpdatedAt           time.Time  `json:"updated_at"`
}

func (VoiceRoomParticipant) TableName() string {
	return "voice_room_participants"
}

// VoiceMatchReputation almacena el resultado de comportamiento de un usuario en una llamada.
// El motor de reputación evalúa la ventana deslizante de las últimas 10 llamadas registradas.
type VoiceMatchReputation struct {
	ID                 uuid.UUID `gorm:"type:uuid;primary_key;default:gen_random_uuid()" json:"id"`
	UserID             uuid.UUID `gorm:"type:uuid;not null;index:idx_voice_rep_user_created" json:"user_id"`
	RoomID             uuid.UUID `gorm:"type:uuid;not null;index" json:"room_id"`
	RoomSize           int       `gorm:"not null;default:2" json:"room_size"`
	DurationSeconds    int       `gorm:"not null;default:0" json:"duration_seconds"`
	WasEarlyHangup     bool      `gorm:"not null;default:false" json:"was_early_hangup"`
	PeersHungUpOnUser  int       `gorm:"not null;default:0" json:"peers_hung_up_on_user"`
	NegativeRatings    int       `gorm:"not null;default:0" json:"negative_ratings"`
	PositiveRatings    int       `gorm:"not null;default:0" json:"positive_ratings"`
	AIModerationStrikes int      `gorm:"column:ai_moderation_strikes;not null;default:0" json:"ai_moderation_strikes"`
	BadScore           float64   `gorm:"type:numeric(5,2);not null;default:0" json:"bad_score"`
	IsBadMatch         bool      `gorm:"not null;default:false" json:"is_bad_match"`
	CreatedAt          time.Time `gorm:"index:idx_voice_rep_user_created" json:"created_at"`
}

func (VoiceMatchReputation) TableName() string {
	return "voice_match_reputations"
}

// VoicePeerRating registra una calificación individual (positiva o negativa) de un jugador a otro en una sala.
type VoicePeerRating struct {
	ID          uuid.UUID `gorm:"type:uuid;primary_key;default:gen_random_uuid()" json:"id"`
	RoomID      uuid.UUID `gorm:"type:uuid;not null;index:uq_voice_rating_pair,unique" json:"room_id"`
	FromUserID  uuid.UUID `gorm:"type:uuid;not null;index:uq_voice_rating_pair,unique" json:"from_user_id"`
	TargetID    uuid.UUID `gorm:"type:uuid;not null;index:uq_voice_rating_pair,unique;index" json:"target_id"`
	Sentiment   string    `gorm:"type:varchar(16);not null" json:"sentiment"` // "positive" | "negative"
	Reason      string    `gorm:"type:varchar(32);default:''" json:"reason"` // "toxic", "afk", "noise", "great_comms", "hangup"
	CreatedAt   time.Time `json:"created_at"`
}

func (VoicePeerRating) TableName() string {
	return "voice_peer_ratings"
}

// VoiceModerationEvent registra strikes silenciosos emitidos por el motor de IA de voz.
type VoiceModerationEvent struct {
	ID                uuid.UUID  `gorm:"type:uuid;primary_key;default:gen_random_uuid()" json:"id"`
	UserID            uuid.UUID  `gorm:"type:uuid;not null;index" json:"user_id"`
	RoomID            *uuid.UUID `gorm:"type:uuid;index" json:"room_id,omitempty"`
	Category          string     `gorm:"type:varchar(48);not null" json:"category"` // "severe_offensive", "hate_discrimination", "harassment"
	Severity          string     `gorm:"type:varchar(16);not null;default:'medium'" json:"severity"` // "low", "medium", "high"
	Confidence        float64    `gorm:"type:numeric(4,3);not null;default:0" json:"confidence"`
	TranscriptSnippet string     `gorm:"type:varchar(240);default:''" json:"transcript_snippet"`
	Source            string     `gorm:"type:varchar(24);not null;default:'local_ai'" json:"source"`
	CreatedAt         time.Time  `json:"created_at"`
}

func (VoiceModerationEvent) TableName() string {
	return "voice_moderation_events"
}

// UserBlock registra usuarios bloqueados por un jugador (usado por matchmaking de voz).
type UserBlock struct {
	ID        uuid.UUID `gorm:"type:uuid;primary_key;default:gen_random_uuid()" json:"id"`
	BlockerID uuid.UUID `gorm:"type:uuid;not null;index;uniqueIndex:uq_user_block_pair" json:"blocker_id"`
	BlockedID uuid.UUID `gorm:"type:uuid;not null;index;uniqueIndex:uq_user_block_pair" json:"blocked_id"`
	CreatedAt time.Time `json:"created_at"`
}
