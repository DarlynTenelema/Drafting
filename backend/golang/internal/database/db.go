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
	ensureSupabaseRLS(db)
	seedInitialData(db)

	DB = db
}

// ensureSupabaseRLS activa Row Level Security y revoca acceso a anon/authenticated
// en cualquier tabla del esquema public que aún no lo tenga activado (compatible con Postgres local).
func ensureSupabaseRLS(db *gorm.DB) {
	db.Exec(`DO $$
	DECLARE
		tbl RECORD;
		has_supabase_roles BOOLEAN;
	BEGIN
		SELECT EXISTS (
			SELECT 1 FROM pg_roles WHERE rolname IN ('anon', 'authenticated')
		) INTO has_supabase_roles;

		FOR tbl IN
			SELECT tablename
			FROM pg_tables
			WHERE schemaname = 'public'
			  AND NOT rowsecurity
		LOOP
			EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY;', tbl.tablename);
			IF has_supabase_roles THEN
				EXECUTE format('REVOKE ALL ON TABLE public.%I FROM anon, authenticated;', tbl.tablename);
			END IF;
		END LOOP;
	END $$;`)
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
