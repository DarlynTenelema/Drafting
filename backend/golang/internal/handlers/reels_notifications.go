package handlers

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"time"

	"backend/internal/database"
	"backend/internal/middleware"
	"backend/internal/models"
	"backend/internal/notifications"

	"github.com/google/uuid"
)

const (
	briefNotifAggregateWindow = 30 * time.Minute
	briefNotifPushCooldown    = 10 * time.Minute
	briefFollowDedupWindow    = 24 * time.Hour
)

type briefInteractionInput struct {
	RecipientID uuid.UUID
	Actor       *models.User
	Type        string // like, save, comment, reply, follow, milestone
	ReelID      *uuid.UUID
	CommentID   *uuid.UUID
	Snippet     string
}

func truncateSnippet(s string, maxLen int) string {
	trimmed := strings.TrimSpace(s)
	runes := []rune(trimmed)
	if len(runes) <= maxLen {
		return trimmed
	}
	return string(runes[:maxLen-1]) + "…"
}

func isMilestoneAggregationCount(n int) bool {
	return n == 1 || n == 5 || n == 10 || n == 25 || n == 50 || n == 100 || n == 500 || n == 1000
}

// notifyBriefInteraction registra y despacha de forma inteligente (asíncrona, agrupada y anti-spam)
// una notificación de interacción en Brief (estilo TikTok).
func notifyBriefInteraction(in briefInteractionInput) {
	if in.RecipientID == uuid.Nil {
		return
	}
	// Regla 1: Nunca autonotificarse
	if in.Actor != nil && in.Actor.ID == in.RecipientID {
		return
	}

	go func() {
		now := time.Now().UTC()

		// Regla 2: Respetar bloqueos entre usuarios
		if in.Actor != nil {
			var blockCount int64
			database.DB.Model(&models.UserBlock{}).
				Where("(blocker_id = ? AND blocked_id = ?) OR (blocker_id = ? AND blocked_id = ?)",
					in.RecipientID, in.Actor.ID, in.Actor.ID, in.RecipientID).
				Count(&blockCount)
			if blockCount > 0 {
				return
			}
		}

		// Cargar destinatario para verificar token FCM
		var recipient models.User
		if err := database.DB.Select("id, username, fcm_token").First(&recipient, "id = ?", in.RecipientID).Error; err != nil {
			return
		}

		actorName := "Un invocador"
		var actorIDPtr *uuid.UUID
		if in.Actor != nil {
			idCopy := in.Actor.ID
			actorIDPtr = &idCopy
			if name := strings.TrimSpace(in.Actor.Username); name != "" {
				actorName = "@" + name
			}
		}

		snippet := truncateSnippet(in.Snippet, 140)
		shouldSendPush := false
		finalCount := 1

		switch in.Type {
		case "like", "save", "rating":
			// Agrupación inteligente (estilo TikTok): si existe una notificación no leída reciente
			// del mismo tipo sobre el mismo video, se actualiza en vez de crear spam.
			if in.ReelID != nil {
				var existing models.ReelNotification
				cutoff := now.Add(-briefNotifAggregateWindow)
				errFind := database.DB.
					Where("recipient_id = ? AND type = ? AND reel_id = ? AND is_read = false AND updated_at >= ?",
						in.RecipientID, in.Type, *in.ReelID, cutoff).
					Order("updated_at DESC").
					First(&existing).Error

				if errFind == nil {
					finalCount = existing.AggregatedCount + 1
					updates := map[string]interface{}{
						"actor_id":         actorIDPtr,
						"aggregated_count": finalCount,
						"updated_at":       now,
					}
					cooldownPassed := existing.LastPushedAt == nil || now.Sub(*existing.LastPushedAt) >= briefNotifPushCooldown
					if cooldownPassed || isMilestoneAggregationCount(finalCount) {
						shouldSendPush = true
						updates["last_pushed_at"] = now
					}
					_ = database.DB.Model(&models.ReelNotification{}).Where("id = ?", existing.ID).Updates(updates).Error
				} else {
					shouldSendPush = true
					pushedAt := now
					row := models.ReelNotification{
						RecipientID:     in.RecipientID,
						ActorID:         actorIDPtr,
						Type:            in.Type,
						ReelID:          in.ReelID,
						AggregatedCount: 1,
						IsRead:          false,
						LastPushedAt:    &pushedAt,
						CreatedAt:       now,
						UpdatedAt:       now,
					}
					_ = database.DB.Create(&row).Error
				}
			}

		case "follow":
			// Anti-spam de follow/unfollow rápido: máximo 1 notificación cada 24h por el mismo seguidor
			if actorIDPtr != nil {
				var recent int64
				database.DB.Model(&models.ReelNotification{}).
					Where("recipient_id = ? AND actor_id = ? AND type = 'follow' AND created_at >= ?",
						in.RecipientID, *actorIDPtr, now.Add(-briefFollowDedupWindow)).
					Count(&recent)
				if recent > 0 {
					return
				}
			}
			shouldSendPush = true
			pushedAt := now
			row := models.ReelNotification{
				RecipientID:     in.RecipientID,
				ActorID:         actorIDPtr,
				Type:            "follow",
				AggregatedCount: 1,
				IsRead:          false,
				LastPushedAt:    &pushedAt,
				CreatedAt:       now,
				UpdatedAt:       now,
			}
			_ = database.DB.Create(&row).Error

		case "comment", "reply", "video_reply":
			// Alta intención personal: siempre crea notificación y envía push inmediato con el texto
			shouldSendPush = true
			pushedAt := now
			row := models.ReelNotification{
				RecipientID:     in.RecipientID,
				ActorID:         actorIDPtr,
				Type:            in.Type,
				ReelID:          in.ReelID,
				CommentID:       in.CommentID,
				Snippet:         snippet,
				AggregatedCount: 1,
				IsRead:          false,
				LastPushedAt:    &pushedAt,
				CreatedAt:       now,
				UpdatedAt:       now,
			}
			_ = database.DB.Create(&row).Error

		case "milestone":
			// Hitos de vistas (deduplicados por reel + texto del hito)
			if in.ReelID != nil {
				var exists int64
				database.DB.Model(&models.ReelNotification{}).
					Where("recipient_id = ? AND type = 'milestone' AND reel_id = ? AND snippet = ?",
						in.RecipientID, *in.ReelID, snippet).
					Count(&exists)
				if exists > 0 {
					return
				}
			}
			shouldSendPush = true
			pushedAt := now
			row := models.ReelNotification{
				RecipientID:     in.RecipientID,
				Type:            "milestone",
				ReelID:          in.ReelID,
				Snippet:         snippet,
				AggregatedCount: 1,
				IsRead:          false,
				LastPushedAt:    &pushedAt,
				CreatedAt:       now,
				UpdatedAt:       now,
			}
			_ = database.DB.Create(&row).Error
		}

		if !shouldSendPush || strings.TrimSpace(recipient.FCMToken) == "" {
			return
		}

		title, body := buildBriefInteractionPushCopy(in.Type, actorName, snippet, finalCount)
		reelIDStr := ""
		if in.ReelID != nil {
			reelIDStr = in.ReelID.String()
		}
		actorIDStr := ""
		if actorIDPtr != nil {
			actorIDStr = actorIDPtr.String()
		}

		notifications.SendBriefInteractionPush(
			recipient.FCMToken,
			in.Type,
			title,
			body,
			reelIDStr,
			actorIDStr,
		)
	}()
}

func buildBriefInteractionPushCopy(notifType, actorName, snippet string, count int) (string, string) {
	switch notifType {
	case "like":
		if count > 1 {
			return "❤️ Tu Brief está gustando", fmt.Sprintf("%s y %d personas más le dieron like a tu video.", actorName, count-1)
		}
		return "❤️ Nuevo like en Brief", fmt.Sprintf("A %s le gustó tu video.", actorName)
	case "save":
		if count > 1 {
			return "🔖 Guardaron tu Brief", fmt.Sprintf("%s y %d personas más guardaron tu video.", actorName, count-1)
		}
		return "🔖 Video guardado", fmt.Sprintf("%s guardó tu Brief en favoritos.", actorName)
	case "comment":
		if snippet != "" {
			return fmt.Sprintf("💬 %s comentó tu Brief", actorName), snippet
		}
		return "💬 Nuevo comentario", fmt.Sprintf("%s comentó en tu Brief.", actorName)
	case "reply":
		if snippet != "" {
			return fmt.Sprintf("↩️ %s respondió tu comentario", actorName), snippet
		}
		return "↩️ Nueva respuesta", fmt.Sprintf("%s respondió a tu comentario en Brief.", actorName)
	case "follow":
		return "👤 Nuevo seguidor en Brief", fmt.Sprintf("%s comenzó a seguirte.", actorName)
	case "rating":
		if count > 1 {
			return "⚡ Calificaron tu Brief", fmt.Sprintf("%s y %d personas más calificaron tu jugada.", actorName, count-1)
		}
		if snippet != "" {
			return "⚡ Nueva calificación en Brief", fmt.Sprintf("%s calificó tu jugada con %s.", actorName, snippet)
		}
		return "⚡ Nueva calificación en Brief", fmt.Sprintf("%s calificó tu video.", actorName)
	case "video_reply":
		if snippet != "" {
			return fmt.Sprintf("⚔️ %s retó tu jugada", actorName), fmt.Sprintf("Respondió con su Brief: %s", snippet)
		}
		return "⚔️ Nuevo duelo en Brief", fmt.Sprintf("%s respondió a tu jugada con su propio video.", actorName)
	case "milestone":
		return "🔥 ¡Tu Brief está creciendo!", snippet
	default:
		return "🔔 Actividad en Brief", "Tienes nueva actividad en tus videos."
	}
}

// GetMyReelNotifications devuelve la bandeja de notificaciones de interacciones de Brief (estilo TikTok)
func GetMyReelNotifications(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	var rows []models.ReelNotification
	if err := database.DB.
		Where("recipient_id = ?", user.ID).
		Order("updated_at DESC").
		Limit(50).
		Find(&rows).Error; err != nil {
		http.Error(w, `{"error":"Error al cargar notificaciones"}`, http.StatusInternalServerError)
		return
	}

	var unreadCount int64
	database.DB.Model(&models.ReelNotification{}).
		Where("recipient_id = ? AND is_read = false", user.ID).
		Count(&unreadCount)

	// Enriquecer actores y reels en lote (2 queries rápidas, 0 N+1)
	actorIDs := make([]uuid.UUID, 0, len(rows))
	reelIDs := make([]uuid.UUID, 0, len(rows))
	for _, n := range rows {
		if n.ActorID != nil && *n.ActorID != uuid.Nil {
			actorIDs = append(actorIDs, *n.ActorID)
		}
		if n.ReelID != nil && *n.ReelID != uuid.Nil {
			reelIDs = append(reelIDs, *n.ReelID)
		}
	}

	now := time.Now().UTC()
	actorsMap := map[uuid.UUID]models.User{}
	if len(actorIDs) > 0 {
		var actors []models.User
		if err := database.DB.Select("id, username, profile_pic, active_plan, pass_expires_at").
			Where("id IN ?", actorIDs).Find(&actors).Error; err == nil {
			for _, a := range actors {
				actorsMap[a.ID] = a
			}
		}
	}

	reelsMap := map[uuid.UUID]models.Reel{}
	if len(reelIDs) > 0 {
		var reels []models.Reel
		if err := database.DB.Select("id, title, thumbnail_url").
			Where("id IN ?", reelIDs).Find(&reels).Error; err == nil {
			for _, rl := range reels {
				reelsMap[rl.ID] = rl
			}
		}
	}

	for i := range rows {
		if rows[i].ActorID != nil {
			if actor, found := actorsMap[*rows[i].ActorID]; found {
				rows[i].ActorUsername = actor.Username
				rows[i].ActorAvatar = actor.ProfilePic
				rows[i].ActorIsPro = actor.HasActivePass(now)
			}
		}
		if rows[i].ReelID != nil {
			if rl, found := reelsMap[*rows[i].ReelID]; found {
				rows[i].ReelTitle = rl.Title
				rows[i].ReelThumbnail = rl.ThumbnailURL
			}
		}
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"unread_count":  unreadCount,
		"notifications": rows,
	})
}

type MarkNotificationsReadRequest struct {
	NotificationID string `json:"notification_id"`
}

// MarkMyReelNotificationsRead marca todas (o una específica) como leídas
func MarkMyReelNotificationsRead(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	var req MarkNotificationsReadRequest
	if r.Body != nil {
		_ = json.NewDecoder(r.Body).Decode(&req)
	}

	trimmedID := strings.TrimSpace(req.NotificationID)
	if trimmedID != "" {
		if parsedID, err := uuid.Parse(trimmedID); err == nil {
			_ = database.DB.Model(&models.ReelNotification{}).
				Where("id = ? AND recipient_id = ?", parsedID, user.ID).
				Update("is_read", true).Error
		}
	} else {
		_ = database.DB.Model(&models.ReelNotification{}).
			Where("recipient_id = ? AND is_read = false", user.ID).
			Update("is_read", true).Error
	}

	var unreadCount int64
	database.DB.Model(&models.ReelNotification{}).
		Where("recipient_id = ? AND is_read = false", user.ID).
		Count(&unreadCount)

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"status":       "ok",
		"unread_count": unreadCount,
	})
}
