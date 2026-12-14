package models

import (
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// DebatePost representa una publicación de argumento, opinión o polémica estilo X/Facebook.
// Soporta citar/responder a otra publicación mediante QuotedPostID al momento de compartir.
type DebatePost struct {
	ID            uuid.UUID      `gorm:"type:uuid;primary_key;default:gen_random_uuid()" json:"id"`
	AuthorID      uuid.UUID      `gorm:"type:uuid;not null;index" json:"author_id"`
	Content       string         `gorm:"type:text;not null" json:"content"`
	Category      string         `gorm:"type:varchar(32);default:'polemica';index" json:"category"`
	ChampionName  string         `gorm:"type:varchar(64);default:''" json:"champion_name"`
	QuotedPostID  *uuid.UUID     `gorm:"type:uuid;index" json:"quoted_post_id,omitempty"`
	LikesCount    int            `gorm:"default:0" json:"likes_count"`
	CommentsCount int            `gorm:"default:0" json:"comments_count"`
	SharesCount   int            `gorm:"default:0" json:"shares_count"`
	BotSeedKey    string         `gorm:"type:varchar(64);default:'';index" json:"-"`
	Active        bool           `gorm:"default:true;index" json:"active"`
	CreatedAt     time.Time      `json:"created_at"`
	UpdatedAt     time.Time      `json:"updated_at"`
	DeletedAt     gorm.DeletedAt `gorm:"index" json:"-"`
}

// DebatePostLike registra el botón "Me encanta" en una publicación (1 por usuario/post).
type DebatePostLike struct {
	ID        uuid.UUID `gorm:"type:uuid;primary_key;default:gen_random_uuid()" json:"id"`
	PostID    uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_debate_post_like_unique" json:"post_id"`
	UserID    uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_debate_post_like_unique" json:"user_id"`
	CreatedAt time.Time `json:"created_at"`
}

// DebateComment representa un comentario o respuesta a otro comentario en un debate.
type DebateComment struct {
	ID              uuid.UUID      `gorm:"type:uuid;primary_key;default:gen_random_uuid()" json:"id"`
	PostID          uuid.UUID      `gorm:"type:uuid;not null;index" json:"post_id"`
	UserID          uuid.UUID      `gorm:"type:uuid;not null;index" json:"user_id"`
	ParentCommentID *uuid.UUID     `gorm:"type:uuid;index" json:"parent_comment_id,omitempty"`
	ReplyToUsername string         `gorm:"type:varchar(120);default:''" json:"reply_to_username"`
	Content         string         `gorm:"type:text;not null" json:"content"`
	LikesCount      int            `gorm:"default:0" json:"likes_count"`
	RepliesCount    int            `gorm:"default:0" json:"replies_count"`
	CreatedAt       time.Time      `json:"created_at"`
	DeletedAt       gorm.DeletedAt `gorm:"index" json:"-"`
}

// DebateCommentLike registra el "Me encanta" en un comentario o respuesta.
type DebateCommentLike struct {
	ID        uuid.UUID `gorm:"type:uuid;primary_key;default:gen_random_uuid()" json:"id"`
	CommentID uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_debate_comment_like_unique" json:"comment_id"`
	UserID    uuid.UUID `gorm:"type:uuid;not null;uniqueIndex:idx_debate_comment_like_unique" json:"user_id"`
	CreatedAt time.Time `json:"created_at"`
}
