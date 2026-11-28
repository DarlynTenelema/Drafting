package handlers

import (
	"encoding/json"
	"net/http"
	"strings"
	"time"

	"backend/internal/database"
	"backend/internal/middleware"
	"backend/internal/models"
	"backend/internal/playstore"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
)

const (
	BoostReelProductID   = "boost_reel_99"
	BoostReelPriceUSD    = 0.99
	BoostReelDurationHrs = 24
)

type BoostReelRequest struct {
	CTAPlatform           string `json:"cta_platform"` // tiktok | twitch | kick | youtube
	CTAURL                string `json:"cta_url"`
	Provider              string `json:"provider"`
	ProviderTransactionID string `json:"provider_transaction_id"`
	PurchaseToken         string `json:"purchase_token,omitempty"`
	PackageName           string `json:"package_name,omitempty"`
}

func normalizeCTAPlatform(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "tiktok":
		return "tiktok"
	case "twitch":
		return "twitch"
	case "kick":
		return "kick"
	case "youtube", "yt":
		return "youtube"
	default:
		return ""
	}
}

func sanitizeCTAURL(raw string) string {
	u := strings.TrimSpace(raw)
	if u == "" {
		return ""
	}
	lower := strings.ToLower(u)
	if !strings.HasPrefix(lower, "https://") && !strings.HasPrefix(lower, "http://") {
		u = "https://" + u
	}
	if len(u) > 255 {
		u = u[:255]
	}
	return u
}

// BoostReel activa 24h de viralidad prioritaria en el feed de Reels ($0.99)
// y adjunta un botón directo hacia el canal del creador (TikTok / Twitch / Kick / YouTube).
func BoostReel(w http.ResponseWriter, r *http.Request) {
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, "Unauthorized", http.StatusUnauthorized)
		return
	}

	reelID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, "ID de reel inválido", http.StatusBadRequest)
		return
	}

	var req BoostReelRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, "Payload inválido", http.StatusBadRequest)
		return
	}

	var reel models.Reel
	if err := database.DB.Where("id = ? AND creator_id = ? AND deleted_at IS NULL", reelID, user.ID).First(&reel).Error; err != nil {
		http.Error(w, "Reel no encontrado o no te pertenece", http.StatusNotFound)
		return
	}

	provider, txID, purchaseToken, errMsg := ValidateStoreReceipt(req.Provider, req.ProviderTransactionID, req.PurchaseToken)
	if errMsg != "" {
		http.Error(w, errMsg, http.StatusBadRequest)
		return
	}

	if provider == "google_play" {
		verifiedOrderID, verifyErr := playstore.VerifyProductPurchase(r.Context(), req.PackageName, BoostReelProductID, purchaseToken)
		if verifyErr != nil {
			http.Error(w, verifyErr.Error(), http.StatusBadRequest)
			return
		}
		if verifiedOrderID != "" {
			txID = verifiedOrderID
		}
	}

	// Idempotencia por transacción
	var existing models.Transaction
	if err := database.DB.Where("status = 'completed' AND provider_transaction_id = ?", txID).First(&existing).Error; err == nil {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]interface{}{
			"success":           true,
			"already_processed": true,
			"message":           "Este impulso ya fue acreditado anteriormente.",
			"boosted_until":     reel.BoostedUntil,
		})
		return
	}

	now := time.Now().UTC()
	baseTime := now
	if reel.BoostedUntil != nil && reel.BoostedUntil.After(now) {
		baseTime = reel.BoostedUntil.UTC()
	}
	boostedUntil := baseTime.Add(BoostReelDurationHrs * time.Hour)

	platform := normalizeCTAPlatform(req.CTAPlatform)
	ctaURL := sanitizeCTAURL(req.CTAURL)

	newScore := reel.TrendScore
	if newScore < 10000.0 {
		newScore += 10000.0
	}

	tx := database.DB.Begin()
	if tx.Error != nil {
		http.Error(w, "Error iniciando transacción", http.StatusInternalServerError)
		return
	}

	txRecord := models.Transaction{
		UserID:                user.ID,
		Type:                  "reel_boost",
		ItemKey:               BoostReelProductID,
		AmountUSD:             BoostReelPriceUSD,
		QueriesAdded:          0,
		Provider:              provider,
		ProviderTransactionID: txID,
		PurchaseToken:         purchaseToken,
		Status:                "completed",
		CreatedAt:             now,
	}
	if err := tx.Create(&txRecord).Error; err != nil {
		tx.Rollback()
		http.Error(w, "Error registrando compra de impulso", http.StatusInternalServerError)
		return
	}

	if err := tx.Model(&reel).Updates(map[string]interface{}{
		"boosted_until": boostedUntil,
		"cta_platform":  platform,
		"cta_url":       ctaURL,
		"trend_score":   newScore,
	}).Error; err != nil {
		tx.Rollback()
		http.Error(w, "Error aplicando impulso al reel", http.StatusInternalServerError)
		return
	}

	if err := tx.Commit().Error; err != nil {
		http.Error(w, "Error confirmando impulso", http.StatusInternalServerError)
		return
	}

	invalidateReelsFeedCache()

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(map[string]interface{}{
		"success":       true,
		"message":       "¡Reel impulsado por 24 horas! Ahora aparecerá destacado con botón directo a tu canal.",
		"boosted_until": boostedUntil,
		"cta_platform":  platform,
		"cta_url":       ctaURL,
		"is_boosted":    true,
	})
}
