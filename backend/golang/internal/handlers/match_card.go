package handlers

import (
	"encoding/json"
	"log"
	"net/http"
	"strings"
	"time"

	"backend/internal/database"
	"backend/internal/gemini"
	"backend/internal/middleware"
	"backend/internal/models"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

const (
	matchCardFreeDailyLimit = 3
	matchCardProDailyCap    = 20
)

type MatchCardAnalyzeRequest struct {
	ImageBase64 string `json:"image_base64"`
	MimeType    string `json:"mime_type,omitempty"`
	Language    string `json:"language,omitempty"`
}

func matchCardTodayKey() string {
	// Día calendario en zona horaria LATAM (-05:00) para que coincida con México/Colombia/Perú/Venezuela
	loc := time.FixedZone("LATAM", -5*3600)
	return time.Now().In(loc).Format("2006-01-02")
}

func userHasMatchCardPro(user *models.User) bool {
	if user == nil {
		return false
	}
	now := time.Now().UTC()
	if user.PassStatus == "active" && (user.PassExpiresAt == nil || user.PassExpiresAt.After(now)) {
		return true
	}
	if user.SubscriptionPlan != "" && user.SubscriptionPlan != "none" &&
		(user.SubscriptionEndsAt == nil || user.SubscriptionEndsAt.After(now)) {
		return true
	}
	return false
}

func getMatchCardUsedToday(userID interface{}, dateKey string) int {
	var usage models.MatchAnalysisUsage
	err := database.DB.Where("user_id = ? AND usage_date = ?", userID, dateKey).First(&usage).Error
	if err != nil {
		return 0
	}
	return usage.UsedCount
}

// GetMatchCardQuota devuelve cuántos análisis de imagen le quedan hoy al usuario.
func GetMatchCardQuota(w http.ResponseWriter, r *http.Request) {
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, "User context missing", http.StatusInternalServerError)
		return
	}

	isPro := userHasMatchCardPro(user)
	limit := matchCardFreeDailyLimit
	if isPro {
		limit = matchCardProDailyCap
	}
	used := getMatchCardUsedToday(user.ID, matchCardTodayKey())
	remaining := limit - used
	if remaining < 0 {
		remaining = 0
	}

	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"used_today":  used,
		"daily_limit": limit,
		"remaining":   remaining,
		"is_pro":      isPro,
	})
}

// AnalyzeMatchCard analiza 1 captura de Wild Rift (scoreboard, estadísticas, runas o perfil).
// Si la imagen no es válida de Wild Rift, responde 422 sin descontar intentos.
func AnalyzeMatchCard(w http.ResponseWriter, r *http.Request) {
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, "User context missing", http.StatusInternalServerError)
		return
	}

	r.Body = http.MaxBytesReader(w, r.Body, 8<<20) // máx 8 MB
	var req MatchCardAnalyzeRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSONError(w, http.StatusBadRequest, "No se pudo leer la imagen enviada.")
		return
	}
	if strings.TrimSpace(req.ImageBase64) == "" {
		writeJSONError(w, http.StatusBadRequest, "Debes seleccionar una imagen.")
		return
	}

	isPro := userHasMatchCardPro(user)
	limit := matchCardFreeDailyLimit
	if isPro {
		limit = matchCardProDailyCap
	}
	today := matchCardTodayKey()
	used := getMatchCardUsedToday(user.ID, today)

	if used >= limit {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusTooManyRequests)
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"valid":       false,
			"limit_hit":   true,
			"error":       "Ya usaste tus 3 análisis de hoy. Vuelve mañana o activa PRO.",
			"used_today":  used,
			"daily_limit": limit,
			"remaining":   0,
			"is_pro":      isPro,
		})
		return
	}

	lang := strings.TrimSpace(req.Language)
	if lang == "" {
		lang = r.Header.Get("Accept-Language")
	}

	analysis, tokens, _, err := gemini.AnalyzeWildRiftMatchImage(r.Context(), req.ImageBase64, req.MimeType, lang)
	if err != nil {
		writeJSONError(w, http.StatusBadGateway, "No pudimos analizar tu imagen en este momento. Intenta de nuevo.")
		return
	}

	// Si no es una captura de Wild Rift: rechazar SIN descontar el intento del día
	if !analysis.Valid || analysis.ScreenType == "invalid" {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusUnprocessableEntity)
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"valid":       false,
			"error":       "No se pudo reconocer la imagen",
			"used_today":  used,
			"daily_limit": limit,
			"remaining":   limit - used,
			"is_pro":      isPro,
		})
		return
	}

	// Incremento atómico de cuota diaria
	now := time.Now().UTC()
	newUsage := models.MatchAnalysisUsage{
		BaseUUIDModel: models.BaseUUIDModel{ID: uuid.New()},
		UserID:        user.ID,
		UsageDate:     today,
		UsedCount:     1,
		UpdatedAt:     now,
	}
	if err := database.DB.Clauses(clause.OnConflict{
		Columns: []clause.Column{{Name: "user_id"}, {Name: "usage_date"}},
		DoUpdates: clause.Assignments(map[string]interface{}{
			"used_count": gorm.Expr("match_analysis_usages.used_count + 1"),
			"updated_at": now,
		}),
	}).Create(&newUsage).Error; err != nil {
		log.Printf("⚠️ [match-card] Error actualizando cuota (user=%s date=%s): %v", user.ID, today, err)
	}

	// Registrar consumo en ApiUsage para visibilidad de métricas
	_ = database.DB.Create(&models.ApiUsage{
		UserID:     user.ID,
		TokensUsed: int(tokens),
	}).Error

	newUsed := used + 1
	remaining := limit - newUsed
	if remaining < 0 {
		remaining = 0
	}

	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"valid":       true,
		"card":        analysis,
		"used_today":  newUsed,
		"daily_limit": limit,
		"remaining":   remaining,
		"is_pro":      isPro,
	})
}
