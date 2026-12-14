package handlers

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"math"
	"net/http"
	"strings"
	"time"

	"backend/internal/config"
	"backend/internal/database"
	"backend/internal/models"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

type viewTokenPayload struct {
	ReelID          string `json:"r"`
	UserID          string `json:"u"`
	DurationSeconds int    `json:"d"`
	StartedAt       int64  `json:"t"`
}

func viewTokenSecret() []byte {
	secret := config.GetEnv("JWT_SECRET", "drafting-dev-view-secret")
	return []byte("reel-view-v1:" + secret)
}

func signViewToken(p viewTokenPayload) (string, error) {
	raw, err := json.Marshal(p)
	if err != nil {
		return "", err
	}
	encoded := base64.RawURLEncoding.EncodeToString(raw)
	mac := hmac.New(sha256.New, viewTokenSecret())
	mac.Write([]byte(encoded))
	sig := hex.EncodeToString(mac.Sum(nil))
	return encoded + "." + sig, nil
}

func verifyViewToken(token string) (*viewTokenPayload, bool) {
	parts := strings.Split(token, ".")
	if len(parts) != 2 {
		return nil, false
	}
	mac := hmac.New(sha256.New, viewTokenSecret())
	mac.Write([]byte(parts[0]))
	expectedSig := hex.EncodeToString(mac.Sum(nil))
	if !hmac.Equal([]byte(parts[1]), []byte(expectedSig)) {
		return nil, false
	}
	raw, err := base64.RawURLEncoding.DecodeString(parts[0])
	if err != nil {
		return nil, false
	}
	var p viewTokenPayload
	if err := json.Unmarshal(raw, &p); err != nil {
		return nil, false
	}
	return &p, true
}

// StartReelViewSession emite un token firmado con timestamp real del servidor al iniciar la reproducción.
func StartReelViewSession(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	reelID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de reel inválido"}`, http.StatusBadRequest)
		return
	}

	_, duration, err := loadActiveReelMeta(reelID)
	if err != nil {
		http.Error(w, `{"error":"Reel no encontrado"}`, http.StatusNotFound)
		return
	}

	if duration < MinReelDurationSeconds {
		duration = MinReelDurationSeconds
	}

	userIDStr := ""
	if currentUser := getOptionalUser(r); currentUser != nil {
		userIDStr = currentUser.ID.String()
	}

	token, err := signViewToken(viewTokenPayload{
		ReelID:          reelID.String(),
		UserID:          userIDStr,
		DurationSeconds: duration,
		StartedAt:       time.Now().UTC().Unix(),
	})
	if err != nil {
		http.Error(w, `{"error":"No se pudo iniciar la sesión de reproducción"}`, http.StatusInternalServerError)
		return
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"view_token":       token,
		"duration_seconds": duration,
		"min_percent":      MinVerifiedWatchPercent,
	})
}

type RecordReelViewRequest struct {
	ViewToken      string `json:"view_token"`
	WatchedSeconds int    `json:"watched_seconds"`
	WatchedPercent int    `json:"watched_percent"`
}

// RecordReelView registra una vista única por usuario y valida si califica como vista verificada (>=90% real).
func RecordReelView(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	reelID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de reel inválido"}`, http.StatusBadRequest)
		return
	}

	var req RecordReelViewRequest
	if r.Body != nil {
		_ = json.NewDecoder(r.Body).Decode(&req)
	}

	creatorID, duration, err := loadActiveReelMeta(reelID)
	if err != nil {
		http.Error(w, `{"error":"Reel no encontrado"}`, http.StatusNotFound)
		return
	}
	reel := models.Reel{ID: reelID, CreatorID: creatorID, DurationSeconds: duration}

	currentUser := getOptionalUser(r)
	if currentUser == nil {
		// Usuarios anónimos no generan vistas verificadas ni monetizables (anti-bots)
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"status":   "ignored_anonymous",
			"verified": false,
		})
		return
	}

	if duration < MinReelDurationSeconds {
		duration = MinReelDurationSeconds
	}

	// Evaluar si cumple criterios de vista verificada:
	// 1. No es el propio creador (anti self-farming)
	// 2. Token firmado válido emitido por /view/start para este reel y usuario
	// 3. Tiempo real transcurrido en el servidor >= 85% de la duración (tolerancia de 5% por latencia de red)
	// 4. Porcentaje reportado >= 90% y segundos vistos >= 90% de duración
	isVerified := false
	if currentUser.ID != reel.CreatorID && req.ViewToken != "" && req.WatchedPercent >= MinVerifiedWatchPercent {
		if payload, ok := verifyViewToken(req.ViewToken); ok {
			elapsed := time.Now().UTC().Unix() - payload.StartedAt
			minServerSeconds := int64(math.Floor(float64(duration) * 0.85))
			minWatchedSeconds := int(math.Floor(float64(duration) * 0.90))

			if payload.ReelID == reelID.String() &&
				payload.UserID == currentUser.ID.String() &&
				elapsed >= minServerSeconds &&
				elapsed <= 600 && // ventana máxima de 10 minutos para evitar tokens reutilizados viejos
				req.WatchedSeconds >= minWatchedSeconds {
				isVerified = true
			}
		}
	}

	ipHash := hashClientIP(r)
	deviceID := strings.TrimSpace(currentUser.DeviceID)

	// Anti-granja: impedir que varias cuentas en el mismo dispositivo o IP generen vistas verificadas del mismo video
	if isVerified {
		var dupCount int64
		if deviceID != "" {
			database.DB.Model(&models.ReelView{}).
				Where("reel_id = ? AND device_id = ? AND verified = ? AND (user_id IS NULL OR user_id <> ?)", reelID, deviceID, true, currentUser.ID).
				Count(&dupCount)
		}
		if dupCount == 0 && ipHash != "" {
			database.DB.Model(&models.ReelView{}).
				Where("reel_id = ? AND ip_hash = ? AND verified = ? AND (user_id IS NULL OR user_id <> ?)", reelID, ipHash, true, currentUser.ID).
				Count(&dupCount)
		}
		if dupCount > 0 {
			isVerified = false
		}
	}

	// Garantizar estrictamente 1 vista única por usuario por video usando ON CONFLICT DO NOTHING
	viewEntry := models.ReelView{
		ReelID:         reelID,
		UserID:         &currentUser.ID,
		IPHash:         ipHash,
		DeviceID:       deviceID,
		WatchedSeconds: req.WatchedSeconds,
		WatchedPercent: req.WatchedPercent,
		Verified:       isVerified,
	}

	counted := false
	verifiedCounted := false

	err = database.DB.Transaction(func(tx *gorm.DB) error {
		res := tx.Clauses(clause.OnConflict{
			Columns:     []clause.Column{{Name: "reel_id"}, {Name: "user_id"}},
			TargetWhere: clause.Where{Exprs: []clause.Expression{clause.Expr{SQL: "user_id IS NOT NULL"}}},
			DoNothing:   true,
		}).Create(&viewEntry)
		if res.Error != nil {
			return res.Error
		}

		if res.RowsAffected > 0 {
			counted = true
			updates := map[string]interface{}{
				"views_count": gorm.Expr("views_count + 1"),
			}
			if isVerified {
				verifiedCounted = true
				updates["verified_views_count"] = gorm.Expr("verified_views_count + 1")
			}
			if err := tx.Model(&models.Reel{}).Where("id = ?", reelID).Updates(updates).Error; err != nil {
				return err
			}
			if isVerified {
				return tx.Model(&models.User{}).Where("id = ?", reel.CreatorID).
					Update("lifetime_verified_views", gorm.Expr("COALESCE(lifetime_verified_views, 0) + 1")).Error
			}
			return nil
		}

		// Si ya existía una vista no verificada de este usuario y ahora completó el 90%, promoverla una sola vez
		if isVerified {
			upd := tx.Model(&models.ReelView{}).
				Where("reel_id = ? AND user_id = ? AND verified = ?", reelID, currentUser.ID, false).
				Updates(map[string]interface{}{
					"verified":        true,
					"ip_hash":         ipHash,
					"device_id":       deviceID,
					"watched_seconds": req.WatchedSeconds,
					"watched_percent": req.WatchedPercent,
				})
			if upd.Error != nil {
				return upd.Error
			}
			if upd.RowsAffected > 0 {
				verifiedCounted = true
				if err := tx.Model(&models.Reel{}).Where("id = ?", reelID).
					Update("verified_views_count", gorm.Expr("verified_views_count + 1")).Error; err != nil {
					return err
				}
				return tx.Model(&models.User{}).Where("id = ?", reel.CreatorID).
					Update("lifetime_verified_views", gorm.Expr("COALESCE(lifetime_verified_views, 0) + 1")).Error
			}
		}

		return nil
	})

	if err != nil {
		http.Error(w, `{"error":"Error al registrar la visualización"}`, http.StatusInternalServerError)
		return
	}

	// Notificar hitos de visualizaciones (100, 500, 1,000, 5,000, 10,000) para motivar al creador
	if counted && reel.CreatorID != uuid.Nil {
		newViews := reel.ViewsCount + 1
		var milestoneMsg string
		switch newViews {
		case 100:
			milestoneMsg = "¡Tu Brief superó las 100 visualizaciones! Sigue así 🔥"
		case 500:
			milestoneMsg = "¡Tu Brief alcanzó 500 visualizaciones! Estás cerca de 1,000 🚀"
		case 1000:
			milestoneMsg = "¡Tu Brief llegó a 1,000 visualizaciones! Ya estás generando ingresos 💰"
		case 5000:
			milestoneMsg = "¡Tu Brief es tendencia con 5,000 visualizaciones! 🏆"
		case 10000:
			milestoneMsg = "¡Viral total! Tu Brief superó las 10,000 visualizaciones 🌟"
		}
		if milestoneMsg != "" {
			reelIDCopy := reelID
			notifyBriefInteraction(briefInteractionInput{
				RecipientID: reel.CreatorID,
				Type:        "milestone",
				ReelID:      &reelIDCopy,
				Snippet:     milestoneMsg,
			})
		}
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"status":           "ok",
		"unique_counted":   counted,
		"verified_counted": verifiedCounted,
	})
}

// ==============================================================================
// SISTEMA DE REPORTES COMUNITARIOS (ANTI-BRIGADING) Y PANEL ADMIN
// ==============================================================================
