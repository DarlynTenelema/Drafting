package database

import (
	"log"
	"strconv"
	"strings"
	"time"

	"backend/internal/config"
	"backend/internal/models"

	"gorm.io/driver/postgres"
	"gorm.io/gorm"
)

var DB *gorm.DB

func GetDB() *gorm.DB {
	return DB
}

func Connect() {
	dsn := config.GetEnv("DATABASE_URL", "host=localhost user=postgres password=postgres dbname=draft port=5432 sslmode=disable")

	db, err := gorm.Open(postgres.New(postgres.Config{
		DSN:                  dsn,
		PreferSimpleProtocol: true, // disable implicit prepared statement usage
	}), &gorm.Config{})
	if err != nil {
		log.Fatalf("Failed to connect to database: %v", err)
	}

	sqlDB, err := db.DB()
	if err != nil {
		log.Fatalf("Failed to get sql.DB: %v", err)
	}

	// Configuración para Producción (Connection Pooling configurable para Supabase Free/Pro y VPS)
	maxIdle := 10
	if v, err := strconv.Atoi(strings.TrimSpace(config.GetEnv("DB_MAX_IDLE_CONNS", ""))); err == nil && v >= 2 && v <= 50 {
		maxIdle = v
	}
	maxOpen := 40
	if v, err := strconv.Atoi(strings.TrimSpace(config.GetEnv("DB_MAX_OPEN_CONNS", ""))); err == nil && v >= maxIdle && v <= 200 {
		maxOpen = v
	}
	sqlDB.SetMaxIdleConns(maxIdle)
	sqlDB.SetMaxOpenConns(maxOpen)
	sqlDB.SetConnMaxIdleTime(5 * time.Minute)
	sqlDB.SetConnMaxLifetime(time.Hour)

	log.Println("Connected to the database successfully.")

	runLegacySchemaMigrations(db)
	autoMigrateModels(db)
	seedInitialData(db)

	DB = db
}

func autoMigrateModels(db *gorm.DB) {
	err := db.AutoMigrate(
		&models.User{},
		&models.ApiUsage{},
		&models.Transaction{},
		&models.QueryTransfer{},
		&models.StreamerApplication{},
		&models.StreamerCommission{},
		&models.SponsorInquiry{},
		&models.TournamentRegistration{},
		&models.CommunityVote{},
		&models.NewsletterSubscriber{},
		&models.FeaturedPromotion{},
		&models.AppEvent{},
		&models.SocialLinkConfig{},
		&models.AppVersionConfig{},
		&models.DonorProfile{},
		&models.TriviaQuestion{},
		&models.TriviaUserProgress{},
		&models.Reel{},
		&models.ReelLike{},
		&models.ReelSave{},
		&models.ReelComment{},
		&models.ReelCommentReport{},
		&models.ReelView{},
		&models.ReelReport{},
		&models.BannedContentHash{},
		&models.UserBlock{},
		&models.UserFollow{},
		&models.CreatorPayoutRequest{},
		&models.VoiceRoom{},
		&models.VoiceRoomParticipant{},
		&models.VoiceMatchReputation{},
		&models.VoicePeerRating{},
		&models.VoiceModerationEvent{},
		&models.DebatePost{},
		&models.DebatePostLike{},
		&models.DebateComment{},
		&models.DebateCommentLike{},
		&models.CoachPlayerProfile{},
	)
	if err != nil {
		log.Printf("Warning: Non-fatal AutoMigrate notice: %v", err)
	}
}
