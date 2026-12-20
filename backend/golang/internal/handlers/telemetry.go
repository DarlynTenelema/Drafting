package handlers

import (
	"encoding/json"
	"log"
	"net/http"
	"strings"
	"sync"
	"time"

	"backend/internal/database"
	"backend/internal/middleware"
	"backend/internal/models"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

const (
	maxTelemetryBatchSize     = 20
	maxTelemetryDurationSec   = 7200
	maxTelemetryMetadataBytes = 1024
	passiveTrackCooldown      = 5 * time.Minute
)

var passiveTrackCache sync.Map // key: "userID|screen" -> time.Time

type TelemetryEventInput struct {
	EventName   string          `json:"event_name"`
	ScreenName  string          `json:"screen_name,omitempty"`
	DurationSec int             `json:"duration_sec,omitempty"`
	Metadata    json.RawMessage `json:"metadata,omitempty"`
	OccurredAt  string          `json:"occurred_at,omitempty"`
}

type TelemetryBatchRequest struct {
	Events []TelemetryEventInput `json:"events"`
}

// inferScreenFromPath mapea rutas autenticadas de la API a una pantalla lógica
// para capturar uso pasivo incluso de versiones anteriores de la app.
func inferScreenFromPath(path string) string {
	p := strings.ToLower(strings.TrimSpace(path))
	switch {
	case strings.Contains(p, "/coach/chat"):
		return "coach_chat"
	case strings.Contains(p, "/coach/profile"), strings.Contains(p, "/coach/analyze-profile"):
		return "coach_profile"
	case strings.Contains(p, "/draft/"):
		return "index"
	case strings.Contains(p, "/trivia/"):
		return "trivia"
	case strings.Contains(p, "/voice/"):
		return "voice_hub"
	case strings.Contains(p, "/store/"), strings.Contains(p, "/pass/"):
		return "store"
	case strings.Contains(p, "/donations/"):
		return "donations"
	case strings.Contains(p, "/reports/"):
		return "bug_report"
	case strings.Contains(p, "/events"):
		return "events"
	default:
		return ""
	}
}

func sanitizeMetadataJSON(raw json.RawMessage) string {
	trimmed := strings.TrimSpace(string(raw))
	if trimmed == "" || trimmed == "null" || len(trimmed) > maxTelemetryMetadataBytes {
		return "{}"
	}
	var obj map[string]any
	if err := json.Unmarshal([]byte(trimmed), &obj); err != nil || obj == nil {
		return "{}"
	}
	encoded, err := json.Marshal(obj)
	if err != nil || len(encoded) > maxTelemetryMetadataBytes {
		return "{}"
	}
	return string(encoded)
}

func clampDurationSec(sec int) int {
	if sec < 0 {
		return 0
	}
	if sec > maxTelemetryDurationSec {
		return maxTelemetryDurationSec
	}
	return sec
}

// upsertUserEngagement actualiza la fila única de retención del usuario dentro de una transacción.
func upsertUserEngagement(tx *gorm.DB, userID uuid.UUID, screenCounts map[string]int, eventsAdded int, now time.Time) error {
	var stats models.UserEngagementStats
	err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
		Where("user_id = ?", userID).
		First(&stats).Error

	isNew := false
	if err != nil {
		if err == gorm.ErrRecordNotFound {
			isNew = true
			stats = models.UserEngagementStats{
				UserID:           userID,
				FirstSeenAt:      now.UTC(),
				ScreenCountsJSON: "{}",
			}
		} else {
			return err
		}
	}

	prevDate := stats.LastActiveDate
	stats.ApplyDailyActivity(now)
	stats.TotalEvents += eventsAdded
	for screen, count := range screenCounts {
		stats.IncrementScreenCount(screen, count)
	}

	// Recalcular active_days_30d solo cuando cambia el día calendario (o en creación)
	if isNew || prevDate != stats.LastActiveDate {
		var activeDays int64
		cutoff30d := now.UTC().AddDate(0, 0, -30)
		if qErr := tx.Model(&models.TelemetryEvent{}).
			Where("user_id = ? AND created_at >= ?", userID, cutoff30d).
			Distinct("TO_CHAR(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')").
			Count(&activeDays).Error; qErr == nil && activeDays > 0 {
			stats.ActiveDays30d = int(activeDays)
		} else if stats.ActiveDays30d < 1 {
			stats.ActiveDays30d = 1
		}
	}

	if isNew {
		return tx.Create(&stats).Error
	}
	return tx.Save(&stats).Error
}

// IngestTelemetryBatch recibe lotes ligeros de eventos de pantallas/acciones desde la app.
func IngestTelemetryBatch(w http.ResponseWriter, r *http.Request) {
	user, ok := middleware.UserFromContext(r.Context())
	if !ok || user == nil {
		http.Error(w, "Unauthorized", http.StatusUnauthorized)
		return
	}

	var req TelemetryBatchRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64*1024)).Decode(&req); err != nil {
		http.Error(w, "Invalid telemetry payload", http.StatusBadRequest)
		return
	}
	if len(req.Events) == 0 {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{"accepted": 0})
		return
	}
	if len(req.Events) > maxTelemetryBatchSize {
		req.Events = req.Events[:maxTelemetryBatchSize]
	}

	db := database.GetDB()
	if db == nil {
		http.Error(w, "Database unavailable", http.StatusServiceUnavailable)
		return
	}

	now := time.Now().UTC()
	rows := make([]models.TelemetryEvent, 0, len(req.Events))
	screenCounts := make(map[string]int)

	for _, ev := range req.Events {
		eventName := models.NormalizeTelemetrySlug(ev.EventName)
		if eventName == "" {
			continue
		}
		screenName := models.NormalizeTelemetrySlug(ev.ScreenName)
		createdAt := now
		if ts := strings.TrimSpace(ev.OccurredAt); ts != "" {
			if parsed, err := time.Parse(time.RFC3339, ts); err == nil {
				// Evitar timestamps absurdos del reloj del dispositivo
				if parsed.After(now.Add(-7*24*time.Hour)) && parsed.Before(now.Add(15*time.Minute)) {
					createdAt = parsed.UTC()
				}
			}
		}

		rows = append(rows, models.TelemetryEvent{
			UserID:      user.ID,
			EventName:   eventName,
			ScreenName:  screenName,
			DurationSec: clampDurationSec(ev.DurationSec),
			Metadata:    sanitizeMetadataJSON(ev.Metadata),
			CreatedAt:   createdAt,
		})
		if screenName != "" {
			screenCounts[screenName]++
		}
	}

	if len(rows) == 0 {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{"accepted": 0})
		return
	}

	err := db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Create(&rows).Error; err != nil {
			return err
		}
		return upsertUserEngagement(tx, user.ID, screenCounts, len(rows), now)
	})
	if err != nil {
		log.Printf("⚠️ [Telemetry] Error guardando lote (user=%s): %v", user.ID, err)
		http.Error(w, "Error saving telemetry", http.StatusInternalServerError)
		return
	}

	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]any{"accepted": len(rows)})
}

// PassiveEngagementMiddleware registra actividad diaria y pantalla inferida de forma asíncrona
// con enfriamiento de 5 minutos en memoria (cero latencia añadida, cubre versiones viejas de la app).
func PassiveEngagementMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.Contains(r.URL.Path, "/telemetry/") && !strings.Contains(r.URL.Path, "/admin/analytics") {
			if user, ok := middleware.UserFromContext(r.Context()); ok && user != nil {
				screen := inferScreenFromPath(r.URL.Path)
				cacheKey := user.ID.String() + "|" + screen
				now := time.Now().UTC()

				shouldRecord := true
				if prev, exists := passiveTrackCache.Load(cacheKey); exists {
					if prevTime, okTime := prev.(time.Time); okTime && now.Sub(prevTime) < passiveTrackCooldown {
						shouldRecord = false
					}
				}

				if shouldRecord {
					passiveTrackCache.Store(cacheKey, now)
					userID := user.ID
					go recordPassiveEngagement(userID, screen, now)
				}
			}
		}
		next.ServeHTTP(w, r)
	})
}

func recordPassiveEngagement(userID uuid.UUID, screen string, now time.Time) {
	db := database.GetDB()
	if db == nil {
		return
	}
	screenCounts := map[string]int{}
	if screen != "" {
		screenCounts[screen] = 1
	}
	err := db.Transaction(func(tx *gorm.DB) error {
		if screen != "" {
			ev := models.TelemetryEvent{
				UserID:     userID,
				EventName:  "api_activity",
				ScreenName: screen,
				Metadata:   "{}",
				CreatedAt:  now,
			}
			if err := tx.Create(&ev).Error; err != nil {
				return err
			}
		}
		return upsertUserEngagement(tx, userID, screenCounts, 1, now)
	})
	if err != nil {
		log.Printf("⚠️ [Telemetry] Passive tracking error (user=%s): %v", userID, err)
	}
}

type screenRankRow struct {
	ScreenName     string  `json:"screen_name"`
	EventsCount    int64   `json:"events_count"`
	UniqueUsers    int64   `json:"unique_users"`
	AvgDurationSec float64 `json:"avg_duration_sec"`
}

type engagementUserRow struct {
	UserID            uuid.UUID `json:"user_id"`
	Username          string    `json:"username"`
	Email             string    `json:"email"`
	PassStatus        string    `json:"pass_status"`
	CurrentStreakDays int       `json:"current_streak_days"`
	MaxStreakDays     int       `json:"max_streak_days"`
	ActiveDays30d     int       `json:"active_days_30d"`
	TotalSessions     int       `json:"total_sessions"`
	FavoriteScreen    string    `json:"favorite_screen"`
	ChurnRisk         string    `json:"churn_risk"`
	LastSeenAt        time.Time `json:"last_seen_at"`
}

type churnCountRow struct {
	ChurnRisk string `gorm:"column:churn_risk"`
	Count     int64  `gorm:"column:count"`
}

// AdminGetAnalyticsSummary devuelve métricas accionables de DAU/WAU/MAU, pantallas top,
// power users (rachas) y usuarios en riesgo de abandono. Solo accesible para el admin.
func AdminGetAnalyticsSummary(w http.ResponseWriter, r *http.Request) {
	user, ok := middleware.UserFromContext(r.Context())
	if !ok || !middleware.IsAdminUser(user) {
		http.Error(w, "Forbidden", http.StatusForbidden)
		return
	}

	db := database.GetDB()
	if db == nil {
		http.Error(w, "Database unavailable", http.StatusServiceUnavailable)
		return
	}

	now := time.Now().UTC()
	var totalRegistered, totalTracked, dau, wau, mau int64

	db.Model(&models.User{}).Count(&totalRegistered)
	db.Model(&models.UserEngagementStats{}).Count(&totalTracked)
	db.Model(&models.UserEngagementStats{}).Where("last_seen_at >= ?", now.Add(-24*time.Hour)).Count(&dau)
	db.Model(&models.UserEngagementStats{}).Where("last_seen_at >= ?", now.AddDate(0, 0, -7)).Count(&wau)
	db.Model(&models.UserEngagementStats{}).Where("last_seen_at >= ?", now.AddDate(0, 0, -30)).Count(&mau)

	churnBreakdown := map[string]int64{
		models.ChurnRiskActive:  0,
		models.ChurnRiskCooling: 0,
		models.ChurnRiskAtRisk:  0,
		models.ChurnRiskDormant: 0,
	}
	var churnRows []churnCountRow
	db.Model(&models.UserEngagementStats{}).
		Select("churn_risk, COUNT(*) AS count").
		Group("churn_risk").
		Scan(&churnRows)
	for _, row := range churnRows {
		churnBreakdown[row.ChurnRisk] = row.Count
	}

	var topScreens []screenRankRow
	db.Raw(`
		SELECT
			screen_name,
			COUNT(*) AS events_count,
			COUNT(DISTINCT user_id) AS unique_users,
			ROUND(COALESCE(AVG(NULLIF(duration_sec, 0)), 0)::numeric, 1) AS avg_duration_sec
		FROM telemetry_events
		WHERE screen_name <> ''
		  AND created_at >= NOW() - INTERVAL '30 days'
		GROUP BY screen_name
		ORDER BY unique_users DESC, events_count DESC
		LIMIT 15
	`).Scan(&topScreens)
	if topScreens == nil {
		topScreens = []screenRankRow{}
	}

	var powerUsers []engagementUserRow
	db.Raw(`
		SELECT
			s.user_id,
			COALESCE(u.username, '') AS username,
			COALESCE(u.email, '') AS email,
			COALESCE(u.pass_status, 'none') AS pass_status,
			s.current_streak_days,
			s.max_streak_days,
			s.active_days_30d,
			s.total_sessions,
			s.favorite_screen,
			s.churn_risk,
			s.last_seen_at
		FROM user_engagement_stats s
		LEFT JOIN users u ON u.id = s.user_id
		ORDER BY s.current_streak_days DESC, s.active_days_30d DESC, s.total_sessions DESC
		LIMIT 20
	`).Scan(&powerUsers)
	if powerUsers == nil {
		powerUsers = []engagementUserRow{}
	}

	var atRiskUsers []engagementUserRow
	db.Raw(`
		SELECT
			s.user_id,
			COALESCE(u.username, '') AS username,
			COALESCE(u.email, '') AS email,
			COALESCE(u.pass_status, 'none') AS pass_status,
			s.current_streak_days,
			s.max_streak_days,
			s.active_days_30d,
			s.total_sessions,
			s.favorite_screen,
			s.churn_risk,
			s.last_seen_at
		FROM user_engagement_stats s
		LEFT JOIN users u ON u.id = s.user_id
		WHERE s.churn_risk = 'at_risk'
		ORDER BY s.total_sessions DESC, s.last_seen_at DESC
		LIMIT 20
	`).Scan(&atRiskUsers)
	if atRiskUsers == nil {
		atRiskUsers = []engagementUserRow{}
	}

	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]any{
		"generated_at":           now.Format(time.RFC3339),
		"total_registered_users": totalRegistered,
		"total_tracked_users":    totalTracked,
		"dau":                    dau,
		"wau":                    wau,
		"mau":                    mau,
		"churn_breakdown":        churnBreakdown,
		"top_screens_30d":        topScreens,
		"power_users":            powerUsers,
		"at_risk_users":          atRiskUsers,
	})
}
