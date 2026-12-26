package main

import (
	"context"
	"log"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"backend/internal/config"
	"backend/internal/database"
	"backend/internal/gemini"
	"backend/internal/handlers"
	"backend/internal/middleware"
	"backend/internal/tts"

	"github.com/go-chi/chi/v5"
	chimiddleware "github.com/go-chi/chi/v5/middleware"
)

func main() {
	// Initialize JSON Logger for production readiness
	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	slog.SetDefault(logger)

	// 1. Load configuration
	config.Load()

	// In production, ensure critical environment variables are present
	config.ValidateRequired("DATABASE_URL", "GOOGLE_CLIENT_ID", "JWT_SECRET")

	// 2. Connect to database
	database.Connect()

	// Background maintenance worker (purga de telemetría >45 días + refresco de churn_risk)
	workerCtx, workerCancel := context.WithCancel(context.Background())
	defer workerCancel()
	database.StartTelemetryMaintenanceWorker(workerCtx)

	// Initialize Vertex AI (Agent Platform) Client
	if err := gemini.InitVertexClient(); err != nil {
		log.Fatalf("Failed to initialize Vertex AI client: %v", err)
	}
	defer gemini.CleanupTempCredentials()

	// Initialize Google Cloud Text-to-Speech (WaveNet) for Aureon 1.0 (non-fatal fallback)
	_ = tts.InitWaveNetClient()

	// 3. Setup Router
	r := chi.NewRouter()

	// CORS, Request Logger y Recoverer
	allowedOrigins := config.GetEnv("ALLOWED_ORIGINS", "*")
	r.Use(middleware.CORS(allowedOrigins))
	r.Use(middleware.RequestLogger)
	r.Use(chimiddleware.Recoverer)

	// Health endpoint
	r.Get("/healthz", func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("ok"))
	})

	// Landing / Root endpoint para calentamiento de servidor y verificación de dominio
	r.Get("/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("<!DOCTYPE html><html lang=\"es\"><head><meta charset=\"UTF-8\"><title>Drafting</title></head><body><h1>Drafting</h1><p>Asistente inteligente para Wild Rift.</p></body></html>"))
	})

	// Routes Definition
	authRateLimit := middleware.RateLimitByIP(30, time.Minute)
	publicWriteRateLimit := middleware.RateLimitByIP(20, time.Minute)

	registerAppRoutes := func(r chi.Router) {
		// Public Routes (con rate limiting en autenticación y formularios públicos)
		r.Group(func(r chi.Router) {
			r.Use(authRateLimit)
			r.Post("/auth/google", handlers.GoogleLogin)
		})
		r.Get("/app/version", handlers.GetAppVersion)
		r.Post("/app/version", handlers.SetAppVersion)

		// Árbol OTA V4.1 servido directo desde el backend (sin requerir web aparte)
		r.Get("/data/v4/*", handlers.ServeV4KnowledgeFile)

		// Libro de conocimiento / Laboratorio OTA (solo lectura pública + publicación protegida por secreto)
		r.Get("/wr-data/meta", handlers.GetWrKnowledgeMeta)
		r.Get("/wr-data/vectors", handlers.GetWrKnowledgeVectors)
		r.Get("/wr-data/icon-manifest", handlers.GetWrKnowledgeIconManifest)
		r.Get("/wr-data/icons/{category}/{slug}", handlers.GetWrKnowledgeIcon)
		r.Group(func(r chi.Router) {
			r.Use(authRateLimit)
			r.Post("/wr-data/publish", handlers.PublishWrKnowledgeBundle)
			r.Post("/wr-data/icons", handlers.UploadWrKnowledgeIcon)
		})

		// Events, Live Stream Alerts & Official Social Networks Hub
		r.Get("/events", handlers.GetEventsHub)

		// Salas gratuitas de práctica Wombo Combo (5 jugadores + Maniquí en tiempo real)
		r.Group(func(r chi.Router) {
			r.Use(publicWriteRateLimit)
			r.Post("/wombo/rooms", handlers.CreateWomboRoom)
		})
		r.Get("/ws/wombo/{code}", handlers.HandleWomboRoomWS)

		// WebSocket autenticado de señalización y presencia para Chat de Voz (Wild Rift)
		r.Get("/ws/voice", handlers.HandleVoiceSignalWS)

		// Authenticated Routes
		r.Group(func(r chi.Router) {
			r.Use(middleware.Auth)
			r.Use(handlers.PassiveEngagementMiddleware)
			r.Get("/auth/me", handlers.Me)
			r.Put("/auth/me", handlers.UpdateProfile)
			r.Post("/draft/analyze", handlers.AnalyzeDraft)
			r.Post("/draft/reconsult", handlers.ReconsultDraft)
			r.Post("/draft/chat", handlers.ChatDraft)
			r.Post("/draft/extract-vision", handlers.ExtractDraftVision)
			r.Post("/draft/strategy", handlers.DraftStrategyGuide)

			// Aureon Coach: Perfil de Estadísticas (5 campos con cooldown de 30 días) y Chat con Gemini 2.5 Flash (tope $1.50/mes)
			r.Get("/coach/profile", handlers.GetCoachProfile)
			r.Post("/coach/analyze-profile", handlers.AnalyzeCoachProfile)
			r.Post("/coach/chat", handlers.CoachChat)

			// Store, Packs, Subscriptions & Drafting Pass
			r.Get("/store/catalog", handlers.GetStoreCatalog)
			r.Post("/store/purchase-pack", handlers.PurchasePack)
			r.Post("/store/subscribe", handlers.Subscribe)
			r.Get("/pass/status", handlers.GetPassStatus)
			r.Post("/pass/start-trial", handlers.StartFreeTrial)

			// Donations & iOS Launch Campaign Rewards
			r.Get("/donations/ranking", handlers.GetDonationsRanking)
			r.Post("/donations/contribute", handlers.ContributeDonation)
			r.Put("/donations/profile", handlers.UpdateDonorProfile)
			r.Post("/donations/ios-launch/push", handlers.SendIosLaunchPushCampaign)

			// Exclusive Admin Control Panel for Events & Live Alerts
			r.Post("/events/manage", handlers.ManageEventsHub)

			// Minijuego Trivia: Preguntas Aleatorias, Respuestas y Vidas (recarga 24h gratis / 3h con Drafting Pass)
			r.Get("/trivia/status", handlers.GetTriviaStatus)
			r.Get("/trivia/question", handlers.GetTriviaQuestion)
			r.Post("/trivia/answer", handlers.SubmitTriviaAnswer)
			r.Delete("/trivia/progress/reset", handlers.ResetCategoryProgress)

			// Panel de Administración de Trivia (Carga mensual por lote y edición)
			r.Post("/trivia/admin/batch", handlers.AdminBatchUpsertQuestions)
			r.Get("/trivia/admin/questions", handlers.AdminListQuestions)
			r.Put("/trivia/admin/questions/{id}", handlers.AdminUpdateQuestion)

			// Chat de Voz para Wild Rift (Match desde Draft, Salas LiveKit, Reputación de Tarjetas y Moderación IA)
			r.Get("/voice/profile", handlers.GetVoiceProfile)
			r.Put("/voice/profile", handlers.UpdateVoiceProfile)
			r.Post("/voice/match-players", handlers.MatchDraftPlayers)
			r.Post("/voice/sync-draft", handlers.SyncDraftVoiceLobby)
			r.Get("/voice/pending-pings", handlers.GetPendingVoicePings)
			r.Post("/voice/rooms", handlers.CreateVoiceRoom)
			r.Post("/voice/rooms/{room_id}/respond", handlers.RespondVoiceInvite)
			r.Post("/voice/rooms/{room_id}/pair-decision", handlers.SubmitVoicePairDecision)
			r.Post("/voice/rooms/{room_id}/leave", handlers.LeaveVoiceRoom)
			r.Post("/voice/rooms/{room_id}/disconnect-peer", handlers.DisconnectVoicePeer)
			r.Post("/voice/rooms/{room_id}/rate", handlers.RateVoicePeer)
			r.Post("/voice/moderation/strike", handlers.ReportVoiceModerationStrike)

			// Reportes de errores del sistema con capturas de pantalla (usuarios + buzón admin)
			r.Post("/reports/bug", handlers.SubmitSystemBugReport)
			r.Get("/reports/admin", handlers.AdminListBugReports)
			r.Get("/reports/admin/{id}", handlers.AdminGetBugReportDetail)
			r.Put("/reports/admin/{id}/status", handlers.AdminUpdateBugReportStatus)
			r.Delete("/reports/admin/{id}", handlers.AdminDeleteBugReport)

			// Fase 2 — Telemetría ligera en lote y resumen de retención admin
			r.Post("/telemetry/batch", handlers.IngestTelemetryBatch)
			r.Get("/admin/analytics/summary", handlers.AdminGetAnalyticsSummary)

			// Analizador de Partidas (1 captura -> tarjeta compartible, 3/día Free) y Reto Diario con votaciones
			r.Get("/match-card/quota", handlers.GetMatchCardQuota)
			r.Post("/match-card/analyze", handlers.AnalyzeMatchCard)
			r.Get("/daily-challenge", handlers.GetDailyChallenge)
			r.Post("/daily-challenge/vote", handlers.VoteDailyChallenge)
		})
	}

	// Mount on /api/v1, /api, and root /
	r.Route("/api/v1", registerAppRoutes)
	r.Route("/api", registerAppRoutes)
	r.Group(registerAppRoutes)

	port := config.GetEnv("PORT", "8080")
	srv := &http.Server{
		Addr:              ":" + port,
		Handler:           r,
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       60 * time.Second,
		WriteTimeout:      90 * time.Second,
		IdleTimeout:       120 * time.Second,
	}

	// Start server in background
	go func() {
		log.Printf("Starting server on port %s...\n", port)
		if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Fatalf("Server failed to start: %v", err)
		}
	}()

	// Graceful shutdown
	quit := make(chan os.Signal, 1)
	signal.Notify(quit, os.Interrupt, syscall.SIGTERM)
	<-quit
	log.Println("Shutting down server...")
	workerCancel()

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := srv.Shutdown(ctx); err != nil {
		log.Fatalf("Server forced to shutdown: %v", err)
	}
	log.Println("Server exiting")
}
