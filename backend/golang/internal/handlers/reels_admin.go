package handlers

import (
	"encoding/json"
	"net/http"
	"strings"

	"backend/internal/database"
	"backend/internal/middleware"
	"backend/internal/models"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

func AdminListReportedReels(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !isReelAdmin(user) || !ok {
		http.Error(w, `{"error":"Acceso restringido al administrador"}`, http.StatusForbidden)
		return
	}

	var reels []models.Reel
	if err := database.DB.Preload("Creator").
		Where("reports_count > 0 OR silenced_by_reports = ? OR moderation_status IN ?", true, []string{ModerationStatusQuarantined, ModerationStatusPendingScan}).
		Order("silenced_by_reports DESC, weighted_reports_score DESC, reports_count DESC, updated_at DESC").
		Limit(100).
		Find(&reels).Error; err != nil {
		http.Error(w, `{"error":"Error consultando videos reportados"}`, http.StatusInternalServerError)
		return
	}

	for i := range reels {
		resolveReelMediaURLs(&reels[i])
		reels[i].CreatorUsername = reels[i].Creator.Username
		reels[i].CreatorAvatar = reels[i].Creator.ProfilePic
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"reels": reels,
		"count": len(reels),
	})
}

type AdminModerateReelRequest struct {
	Action string `json:"action"` // "restore", "silence", "delete"
}

// AdminModerateReel permite al administrador restaurar, silenciar o eliminar un reel reportado
func AdminModerateReel(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !isReelAdmin(user) || !ok {
		http.Error(w, `{"error":"Acceso restringido al administrador"}`, http.StatusForbidden)
		return
	}

	reelID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de reel inválido"}`, http.StatusBadRequest)
		return
	}

	var req AdminModerateReelRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Cuerpo de petición inválido"}`, http.StatusBadRequest)
		return
	}

	switch strings.ToLower(strings.TrimSpace(req.Action)) {
	case "restore":
		// Anti-brigading: penalizar Trust Score de quienes reportaron en falso un video aprobado por el admin
		var reporterIDs []uuid.UUID
		_ = database.DB.Model(&models.ReelReport{}).Where("reel_id = ?", reelID).Pluck("user_id", &reporterIDs).Error
		if len(reporterIDs) > 0 {
			_ = database.DB.Model(&models.User{}).
				Where("id IN ?", reporterIDs).
				Update("report_trust_score", gorm.Expr("GREATEST(0.10, COALESCE(report_trust_score, 1.0) - 0.20)")).Error
		}
		if err := database.DB.Model(&models.Reel{}).Where("id = ?", reelID).Updates(map[string]interface{}{
			"active":                 true,
			"silenced_by_reports":    false,
			"reports_count":          0,
			"weighted_reports_score": 0,
			"moderation_status":      ModerationStatusVerifiedSafe,
			"moderation_reason":      "Aprobado manualmente por administrador",
		}).Error; err != nil {
			http.Error(w, `{"error":"Error al restaurar el video"}`, http.StatusInternalServerError)
			return
		}
		_ = database.DB.Where("reel_id = ?", reelID).Delete(&models.ReelReport{}).Error
	case "silence":
		if err := database.DB.Model(&models.Reel{}).Where("id = ?", reelID).Updates(map[string]interface{}{
			"active":              false,
			"silenced_by_reports": true,
			"moderation_status":   ModerationStatusQuarantined,
		}).Error; err != nil {
			http.Error(w, `{"error":"Error al silenciar el video"}`, http.StatusInternalServerError)
			return
		}
	case "delete", "strike_delete", "ban_nsfw":
		actionLower := strings.ToLower(strings.TrimSpace(req.Action))
		var reelToDelete models.Reel
		_ = database.DB.First(&reelToDelete, "id = ?", reelID).Error
		if err := database.DB.Where("id = ?", reelID).Delete(&models.Reel{}).Error; err != nil {
			http.Error(w, `{"error":"Error al eliminar el video"}`, http.StatusInternalServerError)
			return
		}
		if reelToDelete.ID != uuid.Nil {
			if actionLower == "ban_nsfw" {
				if strings.TrimSpace(reelToDelete.ContentHash) != "" {
					storeBannedFrameHashes(reelToDelete.ID, []string{reelToDelete.ContentHash}, "admin_nsfw_gore")
				}
				banUserAndDeviceImmediately(reelToDelete.CreatorID, "admin_ban_nsfw")
			} else if actionLower == "strike_delete" {
				applyModerationStrike(reelToDelete.CreatorID, "admin_strike_delete")
			}
			cleanupReelStorageFiles(&reelToDelete)
		}
	default:
		http.Error(w, `{"error":"Acción inválida (usa restore, silence, delete, strike_delete o ban_nsfw)"}`, http.StatusBadRequest)
		return
	}

	invalidateReelsFeedCache()
	invalidateReelMeta(reelID)

	_ = json.NewEncoder(w).Encode(map[string]string{
		"status": "ok",
		"action": req.Action,
	})
}

// GetReelComments obtiene los comentarios de un reel
func AdminListPayoutRequests(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !isReelAdmin(user) || !ok {
		http.Error(w, `{"error":"Acceso restringido al administrador"}`, http.StatusForbidden)
		return
	}

	var payouts []models.CreatorPayoutRequest
	if err := database.DB.Preload("User").
		Order("CASE status WHEN 'pending' THEN 0 WHEN 'approved' THEN 1 ELSE 2 END, created_at DESC").
		Limit(100).
		Find(&payouts).Error; err != nil {
		http.Error(w, `{"error":"Error consultando solicitudes de retiro"}`, http.StatusInternalServerError)
		return
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"payouts": payouts,
		"count":   len(payouts),
	})
}

type AdminReviewPayoutBody struct {
	Status     string `json:"status"` // "approved", "paid", "rejected"
	AdminNotes string `json:"admin_notes"`
}

// AdminReviewPayoutRequest permite al administrador aprobar, marcar como pagado o rechazar un retiro
func AdminReviewPayoutRequest(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !isReelAdmin(user) || !ok {
		http.Error(w, `{"error":"Acceso restringido al administrador"}`, http.StatusForbidden)
		return
	}

	payoutID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de retiro inválido"}`, http.StatusBadRequest)
		return
	}

	var req AdminReviewPayoutBody
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Cuerpo de petición inválido"}`, http.StatusBadRequest)
		return
	}

	status := strings.ToLower(strings.TrimSpace(req.Status))
	switch status {
	case "approved", "paid", "rejected":
	default:
		http.Error(w, `{"error":"Estado inválido (usa approved, paid o rejected)"}`, http.StatusBadRequest)
		return
	}

	notes := strings.TrimSpace(req.AdminNotes)
	if len(notes) > 300 {
		notes = notes[:300]
	}

	if err := database.DB.Model(&models.CreatorPayoutRequest{}).Where("id = ?", payoutID).Updates(map[string]interface{}{
		"status":      status,
		"admin_notes": notes,
	}).Error; err != nil {
		http.Error(w, `{"error":"Error al actualizar la solicitud de retiro"}`, http.StatusInternalServerError)
		return
	}

	_ = json.NewEncoder(w).Encode(map[string]string{
		"status": status,
	})
}

// DeleteMyReel elimina un reel subido por el propio creador y limpia sus archivos en R2/S3
