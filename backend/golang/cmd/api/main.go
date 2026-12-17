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
	"backend/internal/storage"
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

	// Initialize Storage (S3-compatible / Cloudflare R2 con fallback local para videos y thumbnails)
	storage.InitStorage()

	// Iniciar worker periódico en lote para trend_score de Reels (evita sobrecarga por vista)
	handlers.StartReelsTrendWorker()

	// Iniciar worker orgánico de publicaciones para el feed de Debates
	handlers.StartDebatesBotWorker()

	// Initialize Vertex AI (Agent Platform) Client
	if err := gemini.InitVertexClient(); err != nil {
		log.Fatalf("Failed to initialize Vertex AI client: %v", err)
	}

	// Initialize Google Cloud Text-to-Speech (WaveNet) for Aureon 1.0 (non-fatal fallback)
	_ = tts.InitWaveNetClient()

	// 3. Setup Router
	r := chi.NewRouter()

	// CORS, Request Logger y Recoverer
	allowedOrigins := config.GetEnv("ALLOWED_ORIGINS", "*")
	r.Use(middleware.CORS(allowedOrigins))
	r.Use(middleware.RequestLogger)
	r.Use(chimiddleware.Recoverer)

	// Servidor de archivos multimedia locales (fallback cuando no se usa Cloudflare R2)
	r.Handle("/uploads/*", http.StripPrefix("/uploads/", http.FileServer(http.Dir("./uploads"))))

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
	reelsViewRateLimit := middleware.RateLimitByIP(120, time.Minute)
	reelsWriteRateLimit := middleware.RateLimitByIP(40, time.Minute)

	registerAppRoutes := func(r chi.Router) {
		// Public Routes (con rate limiting en autenticación y formularios públicos)
		r.Group(func(r chi.Router) {
			r.Use(authRateLimit)
			r.Post("/auth/google", handlers.GoogleLogin)
			r.Post("/auth/register", handlers.ManualRegister)
			r.Post("/auth/login", handlers.ManualLogin)
		})
		r.Get("/app/version", handlers.GetAppVersion)
		r.Post("/app/version", handlers.SetAppVersion)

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

		// Public Ecosystem Routes (Web & App Phase 2: Streamers, Sponsors, Tournament C.L.A & Community)
		r.Get("/ecosystem/overview", handlers.GetEcosystemOverview)
		r.Get("/ecosystem/streamers/stats", handlers.GetStreamerStats)
		r.Get("/ecosystem/streamers/leaderboard", handlers.GetStreamersLeaderboard)
		r.Get("/ecosystem/tournament/info", handlers.GetTournamentInfo)
		r.Get("/ecosystem/community/polls", handlers.GetCommunityPolls)
		r.Group(func(r chi.Router) {
			r.Use(publicWriteRateLimit)
			r.Post("/ecosystem/streamers/apply", handlers.ApplyAsStreamer)
			r.Post("/ecosystem/sponsors/inquire", handlers.CreateSponsorInquiry)
			r.Post("/ecosystem/tournament/register", handlers.RegisterForTournament)
			r.Post("/ecosystem/community/vote", handlers.CastCommunityVote)
			r.Post("/ecosystem/community/subscribe", handlers.SubscribeNewsletter)
		})

		// Reels Tácticos: Feed público, detalle, comentarios, vistas verificadas y perfiles públicos
		r.Group(func(r chi.Router) {
			r.Use(middleware.OptionalAuth)
			r.Get("/reels/feed", handlers.GetReelsFeed)
			r.Get("/reels/leaderboard/weekly", handlers.GetWeeklyReelsLeaderboard)
			r.Get("/reels/{id}", handlers.GetReelByID)
			r.Get("/reels/{id}/comments", handlers.GetReelComments)
			r.Get("/reels/{id}/video-replies", handlers.GetReelVideoReplies)
			r.Get("/reels/users/{user_id}", handlers.GetUserReelsProfile)
			r.Group(func(r chi.Router) {
				r.Use(reelsViewRateLimit)
				r.Post("/reels/{id}/view/start", handlers.StartReelViewSession)
				r.Post("/reels/{id}/view", handlers.RecordReelView)
			})

			// Debates / Polémicas estilo X-Facebook (Lectura pública con estado de likes si hay sesión)
			r.Get("/debates", handlers.GetDebatesFeed)
			r.Get("/debates/{id}/comments", handlers.GetDebateComments)
			r.Group(func(r chi.Router) {
				r.Use(reelsViewRateLimit)
				r.Post("/debates/{id}/share", handlers.ShareDebatePost)
			})
		})

		// Authenticated Routes
		r.Group(func(r chi.Router) {
			r.Use(middleware.Auth)
			r.Get("/auth/me", handlers.Me)
			r.Put("/auth/me", handlers.UpdateProfile)
			r.Post("/user/obtain-queries", handlers.ObtainQueries)
			r.Post("/user/redeem-referral", handlers.RedeemReferral)
			r.Post("/draft/analyze", handlers.AnalyzeDraft)
			r.Post("/draft/reconsult", handlers.ReconsultDraft)
			r.Post("/draft/chat", handlers.ChatDraft)
			r.Post("/draft/manual", handlers.AnalyzeManualDraft)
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
			r.Post("/store/transfer-queries", handlers.TransferQueries)
			r.Get("/pass/status", handlers.GetPassStatus)
			r.Post("/pass/start-trial", handlers.StartFreeTrial)

			// Donations & Streamer Supporters Ranking ($0.10 - $0.99)
			r.Get("/donations/ranking", handlers.GetDonationsRanking)
			r.Post("/donations/contribute", handlers.ContributeDonation)
			r.Put("/donations/profile", handlers.UpdateDonorProfile)
			r.Post("/donations/ios-launch/push", handlers.SendIosLaunchPushCampaign)

			// Exclusive Admin Control Panel for Events & Live Alerts (0805409802d@gmail.com only)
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

			// Reels Tácticos: Creación, subida directa prefirmada, likes, guardados, seguidores, reportes y moderación
			r.Group(func(r chi.Router) {
				r.Use(reelsWriteRateLimit)
				r.Post("/reels", handlers.CreateReel)
				r.Post("/reels/presign-upload", handlers.PresignReelUpload)
				r.Post("/reels/upload", handlers.UploadReelMedia)
				r.Post("/reels/{id}/like", handlers.ToggleLikeReel)
				r.Post("/reels/{id}/rate", handlers.RateReel)
				r.Post("/reels/{id}/save", handlers.ToggleSaveReel)
				r.Post("/reels/{id}/video-replies", handlers.CreateReelVideoReply)
				r.Post("/reels/{id}/report", handlers.ReportReel)
				r.Post("/reels/{id}/boost", handlers.BoostReel)
				r.Post("/reels/{id}/comments", handlers.CreateReelComment)
				r.Post("/reels/comments/{comment_id}/report", handlers.ReportReelComment)
				r.Post("/reels/users/{user_id}/follow", handlers.ToggleFollowCreator)
				r.Post("/reels/users/{user_id}/block", handlers.ToggleBlockUser)
				r.Post("/reels/me/payouts", handlers.RequestCreatorPayout)
			})
			r.Delete("/reels/comments/{comment_id}", handlers.DeleteReelComment)
			r.Delete("/reels/{id}/video-replies/{reply_reel_id}", handlers.DeleteReelVideoReply)
			r.Delete("/reels/{id}", handlers.DeleteMyReel)
			r.Get("/reels/me/blocked", handlers.GetBlockedUsers)

			// Debates / Polémicas estilo X-Facebook (Publicar, Citar al compartir, Me encanta y Comentar/Responder)
			r.Group(func(r chi.Router) {
				r.Use(reelsWriteRateLimit)
				r.Post("/debates", handlers.CreateDebatePost)
				r.Post("/debates/{id}/like", handlers.ToggleLikeDebatePost)
				r.Post("/debates/{id}/comments", handlers.CreateDebateComment)
				r.Post("/debates/comments/{comment_id}/like", handlers.ToggleLikeDebateComment)
			})
			r.Delete("/debates/{id}", handlers.DeleteDebatePost)
			r.Delete("/debates/comments/{comment_id}", handlers.DeleteDebateComment)

			// Moderación Admin de Reels reportados y retiros de creadores
			r.Get("/reels/admin/reported", handlers.AdminListReportedReels)
			r.Post("/reels/admin/{id}/moderate", handlers.AdminModerateReel)
			r.Get("/reels/admin/payouts", handlers.AdminListPayoutRequests)
			r.Post("/reels/admin/payouts/{id}/review", handlers.AdminReviewPayoutRequest)

			// Perfil de Reels del Usuario (Videos subidos con métricas, retiros, likes, guardados y notificaciones)
			r.Get("/reels/me/uploaded", handlers.GetMyUploadedReels)
			r.Get("/reels/me/liked", handlers.GetMyLikedReels)
			r.Get("/reels/me/saved", handlers.GetMySavedReels)
			r.Get("/reels/me/payouts", handlers.GetMyPayoutRequests)
			r.Get("/reels/me/notifications", handlers.GetMyReelNotifications)
			r.Post("/reels/me/notifications/read", handlers.MarkMyReelNotificationsRead)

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

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := srv.Shutdown(ctx); err != nil {
		log.Fatalf("Server forced to shutdown: %v", err)
	}
	log.Println("Server exiting")
}
