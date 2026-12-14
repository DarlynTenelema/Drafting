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
	"backend/internal/moderation"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

func ToggleLikeReel(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	reelID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de reel inválido"}`, http.StatusBadRequest)
		return
	}

	var liked bool
	var currentLikes int
	var reelCreatorID uuid.UUID

	err = database.DB.Transaction(func(tx *gorm.DB) error {
		var existingLike models.ReelLike
		errFind := tx.Where("reel_id = ? AND user_id = ?", reelID, user.ID).First(&existingLike).Error

		if errFind == nil {
			if errDel := tx.Delete(&existingLike).Error; errDel != nil {
				return errDel
			}
			if errUpd := tx.Model(&models.Reel{}).Where("id = ?", reelID).
				Update("likes_count", gorm.Expr("GREATEST(0, likes_count - 1)")).Error; errUpd != nil {
				return errUpd
			}
			liked = false
		} else {
			newLike := models.ReelLike{ReelID: reelID, UserID: user.ID}
			if errIns := tx.Create(&newLike).Error; errIns != nil {
				return errIns
			}
			if errUpd := tx.Model(&models.Reel{}).Where("id = ?", reelID).
				Update("likes_count", gorm.Expr("likes_count + 1")).Error; errUpd != nil {
				return errUpd
			}
			liked = true
		}

		var updatedReel models.Reel
		if errGet := tx.Select("creator_id, likes_count").First(&updatedReel, "id = ?", reelID).Error; errGet != nil {
			return errGet
		}
		currentLikes = updatedReel.LikesCount
		reelCreatorID = updatedReel.CreatorID
		return nil
	})

	if err != nil {
		http.Error(w, `{"error":"Error al procesar el like"}`, http.StatusInternalServerError)
		return
	}

	if liked && reelCreatorID != uuid.Nil {
		idCopy := reelID
		notifyBriefInteraction(briefInteractionInput{
			RecipientID: reelCreatorID,
			Actor:       user,
			Type:        "like",
			ReelID:      &idCopy,
		})
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"liked":       liked,
		"likes_count": currentLikes,
	})
}

// ToggleSaveReel añade o quita un reel de guardados/favoritos
func ToggleSaveReel(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	reelID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de reel inválido"}`, http.StatusBadRequest)
		return
	}

	var saved bool
	var currentSaves int
	var reelCreatorID uuid.UUID

	err = database.DB.Transaction(func(tx *gorm.DB) error {
		var existingSave models.ReelSave
		errFind := tx.Where("reel_id = ? AND user_id = ?", reelID, user.ID).First(&existingSave).Error

		if errFind == nil {
			if errDel := tx.Delete(&existingSave).Error; errDel != nil {
				return errDel
			}
			if errUpd := tx.Model(&models.Reel{}).Where("id = ?", reelID).
				Update("saves_count", gorm.Expr("GREATEST(0, saves_count - 1)")).Error; errUpd != nil {
				return errUpd
			}
			saved = false
		} else {
			newSave := models.ReelSave{ReelID: reelID, UserID: user.ID}
			if errIns := tx.Create(&newSave).Error; errIns != nil {
				return errIns
			}
			if errUpd := tx.Model(&models.Reel{}).Where("id = ?", reelID).
				Update("saves_count", gorm.Expr("saves_count + 1")).Error; errUpd != nil {
				return errUpd
			}
			saved = true
		}

		var updatedReel models.Reel
		if errGet := tx.Select("creator_id, saves_count").First(&updatedReel, "id = ?", reelID).Error; errGet != nil {
			return errGet
		}
		currentSaves = updatedReel.SavesCount
		reelCreatorID = updatedReel.CreatorID
		return nil
	})

	if err != nil {
		http.Error(w, `{"error":"Error al procesar el guardado"}`, http.StatusInternalServerError)
		return
	}

	if saved && reelCreatorID != uuid.Nil {
		idCopy := reelID
		notifyBriefInteraction(briefInteractionInput{
			RecipientID: reelCreatorID,
			Actor:       user,
			Type:        "save",
			ReelID:      &idCopy,
		})
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"saved":       saved,
		"saves_count": currentSaves,
	})
}

// ==============================================================================
// VISTAS VERIFICADAS ANTI-BOT (TOKEN FIRMADO + >=90% VISTO + 1 VISTA ÚNICA/USUARIO)
// ==============================================================================

type ReportReelRequest struct {
	Reason  string `json:"reason"`
	Details string `json:"details"`
}

// ReportReel permite reportar un video. A los 10 reportes (y >=2% de vistas en videos virales)
// silencia el video automáticamente y lo deja en cola para revisión en el panel admin.
func ReportReel(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	reelID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de reel inválido"}`, http.StatusBadRequest)
		return
	}

	var req ReportReelRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Cuerpo de petición inválido"}`, http.StatusBadRequest)
		return
	}

	reason := normalizeReportReason(req.Reason)

	details := strings.TrimSpace(req.Details)
	if len(details) > 300 {
		details = details[:300]
	}

	var reel models.Reel
	if err := database.DB.First(&reel, "id = ?", reelID).Error; err != nil {
		http.Error(w, `{"error":"Reel no encontrado"}`, http.StatusNotFound)
		return
	}

	if reel.CreatorID == user.ID {
		http.Error(w, `{"error":"No puedes reportar tu propio video"}`, http.StatusBadRequest)
		return
	}

	reportWeight := calculateReportWeight(user, time.Now().UTC())
	silencedNow := false
	alreadyReported := false
	dominantReason := reason

	err = database.DB.Transaction(func(tx *gorm.DB) error {
		report := models.ReelReport{
			ReelID:  reelID,
			UserID:  user.ID,
			Reason:  reason,
			Details: details,
			Weight:  reportWeight,
		}
		res := tx.Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "reel_id"}, {Name: "user_id"}},
			DoNothing: true,
		}).Create(&report)
		if res.Error != nil {
			return res.Error
		}
		if res.RowsAffected == 0 {
			alreadyReported = true
			return nil
		}

		if err := tx.Model(&models.Reel{}).Where("id = ?", reelID).Updates(map[string]interface{}{
			"reports_count":          gorm.Expr("reports_count + 1"),
			"weighted_reports_score": gorm.Expr("COALESCE(weighted_reports_score, 0) + ?", reportWeight),
		}).Error; err != nil {
			return err
		}

		var updated models.Reel
		if err := tx.Select("id, reports_count, weighted_reports_score, views_count, active, moderation_status").First(&updated, "id = ?", reelID).Error; err != nil {
			return err
		}

		// Determinar el motivo dominante ponderado para enrutar correctamente la IA bajo demanda
		type reasonAgg struct {
			Reason string
			Total  float64
		}
		var topReason reasonAgg
		if err := tx.Model(&models.ReelReport{}).
			Select("reason, COALESCE(SUM(weight), 0) as total").
			Where("reel_id = ?", reelID).
			Group("reason").
			Order("total DESC").
			Limit(1).
			Scan(&topReason).Error; err == nil && topReason.Reason != "" {
			dominantReason = topReason.Reason
		}

		if updated.Active && shouldQuarantineReel(updated.WeightedReportsScore, updated.ViewsCount, updated.ModerationStatus, dominantReason) {
			if err := tx.Model(&models.Reel{}).Where("id = ?", reelID).Updates(map[string]interface{}{
				"active":              false,
				"silenced_by_reports": true,
				"moderation_status":   ModerationStatusQuarantined,
			}).Error; err != nil {
				return err
			}
			silencedNow = true
		}

		return nil
	})

	if err != nil {
		http.Error(w, `{"error":"Error al registrar el reporte"}`, http.StatusInternalServerError)
		return
	}

	if alreadyReported {
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"status":  "already_reported",
			"message": "Ya habías reportado este video anteriormente",
		})
		return
	}

	// Si acaba de entrar en cuarentena, disparar análisis de IA bajo demanda según el motivo dominante
	if silencedNow {
		invalidateReelsFeedCache()
		invalidateReelMeta(reelID)
		RunQuarantineAIReview(reelID, dominantReason)
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"status":   "reported",
		"silenced": silencedNow,
		"message":  "Gracias por reportar. Revisaremos este video.",
	})
}

// AdminListReportedReels lista videos reportados o silenciados para el panel de control del administrador
func GetReelComments(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	reelID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de reel inválido"}`, http.StatusBadRequest)
		return
	}

	var comments []models.ReelComment
	commentsQuery := database.DB.Where("reel_id = ?", reelID)
	if blockedIDs := getBlockedUserIDsForViewer(getOptionalUser(r)); len(blockedIDs) > 0 {
		commentsQuery = commentsQuery.Where("user_id NOT IN ?", blockedIDs)
	}
	if err := commentsQuery.
		Preload("User").
		Order("created_at ASC").
		Limit(200).
		Find(&comments).Error; err != nil {
		http.Error(w, `{"error":"Error al consultar comentarios"}`, http.StatusInternalServerError)
		return
	}

	// Cargar en lote las calificaciones (1..100%) de los autores que comentaron en este Brief
	// para mostrar su barra de calificación debajo de su comentario (50% opacidad en frontend)
	authorRatingMap := make(map[uuid.UUID]int)
	if len(comments) > 0 {
		authorIDs := make([]uuid.UUID, 0, len(comments))
		seenAuthors := make(map[uuid.UUID]bool, len(comments))
		for _, c := range comments {
			if !seenAuthors[c.UserID] {
				seenAuthors[c.UserID] = true
				authorIDs = append(authorIDs, c.UserID)
			}
		}
		var ratings []models.ReelRating
		database.DB.Model(&models.ReelRating{}).
			Select("user_id, score").
			Where("reel_id = ? AND user_id IN ?", reelID, authorIDs).
			Find(&ratings)
		for _, rt := range ratings {
			authorRatingMap[rt.UserID] = rt.Score
		}
	}

	weeklyRanks := getWeeklyTopCreatorRanks()
	nowUTC := time.Now().UTC()
	for i := range comments {
		comments[i].Username = comments[i].User.Username
		comments[i].ProfilePic = comments[i].User.ProfilePic
		comments[i].IsPro = comments[i].User.HasActivePass(nowUTC)
		comments[i].AuthorRating = authorRatingMap[comments[i].UserID]
		comments[i].WeeklyRank = weeklyRanks[comments[i].UserID]
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"comments": comments,
		"count":    len(comments),
	})
}

// CreateCommentRequest estructura de creación de comentario o respuesta
type CreateCommentRequest struct {
	Content  string `json:"content"`
	ParentID string `json:"parent_id,omitempty"`
}

// CreateReelComment añade un comentario o una respuesta a otro comentario en un reel
func CreateReelComment(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	reelID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de reel inválido"}`, http.StatusBadRequest)
		return
	}

	var req CreateCommentRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Cuerpo de petición inválido"}`, http.StatusBadRequest)
		return
	}

	req.Content = strings.TrimSpace(req.Content)
	if req.Content == "" || len(req.Content) > 400 {
		http.Error(w, `{"error":"El comentario no puede estar vacío ni superar 400 caracteres"}`, http.StatusBadRequest)
		return
	}

	// Moderación instantánea de comentarios (bloquea discriminación, odio, contenido +18, gore y palabras ofensivas)
	if textCheck := moderation.CheckTextSafety(req.Content); textCheck.Blocked {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, textCheck.Reason), http.StatusBadRequest)
		return
	}

	var resolvedParentID *uuid.UUID
	var replyTargetUserID uuid.UUID
	replyToUsername := ""
	if trimmedParent := strings.TrimSpace(req.ParentID); trimmedParent != "" {
		parsedParentID, errParse := uuid.Parse(trimmedParent)
		if errParse != nil {
			http.Error(w, `{"error":"ID de comentario padre inválido"}`, http.StatusBadRequest)
			return
		}
		var targetComment models.ReelComment
		if errFind := database.DB.Preload("User").First(&targetComment, "id = ? AND reel_id = ?", parsedParentID, reelID).Error; errFind != nil {
			http.Error(w, `{"error":"El comentario al que intentas responder no existe"}`, http.StatusNotFound)
			return
		}
		// Aplanar a 1 nivel de hilo (estilo TikTok/Reels): si responden a una respuesta, cuelga del padre raíz
		if targetComment.ParentID != nil && *targetComment.ParentID != uuid.Nil {
			rootID := *targetComment.ParentID
			resolvedParentID = &rootID
		} else {
			resolvedParentID = &targetComment.ID
		}
		replyTargetUserID = targetComment.UserID
		replyToUsername = strings.TrimSpace(targetComment.User.Username)
	}

	comment := models.ReelComment{
		ReelID:          reelID,
		UserID:          user.ID,
		ParentID:        resolvedParentID,
		ReplyToUsername: replyToUsername,
		Content:         req.Content,
	}

	err = database.DB.Transaction(func(tx *gorm.DB) error {
		if err := tx.Create(&comment).Error; err != nil {
			return err
		}
		return tx.Model(&models.Reel{}).Where("id = ?", reelID).
			Update("comments_count", gorm.Expr("comments_count + 1")).Error
	})

	if err != nil {
		http.Error(w, `{"error":"Error al guardar el comentario"}`, http.StatusInternalServerError)
		return
	}

	// Notificaciones inteligentes de comentario y respuesta
	reelIDCopy := reelID
	commentIDCopy := comment.ID
	if replyTargetUserID != uuid.Nil {
		notifyBriefInteraction(briefInteractionInput{
			RecipientID: replyTargetUserID,
			Actor:       user,
			Type:        "reply",
			ReelID:      &reelIDCopy,
			CommentID:   &commentIDCopy,
			Snippet:     req.Content,
		})
	}
	var targetReel models.Reel
	if errReel := database.DB.Select("creator_id").First(&targetReel, "id = ?", reelID).Error; errReel == nil {
		if targetReel.CreatorID != uuid.Nil && targetReel.CreatorID != replyTargetUserID {
			notifyBriefInteraction(briefInteractionInput{
				RecipientID: targetReel.CreatorID,
				Actor:       user,
				Type:        "comment",
				ReelID:      &reelIDCopy,
				CommentID:   &commentIDCopy,
				Snippet:     req.Content,
			})
		}
	}

	comment.Username = user.Username
	comment.ProfilePic = user.ProfilePic
	comment.IsPro = user.HasActivePass(time.Now().UTC())
	comment.WeeklyRank = getWeeklyTopCreatorRanks()[user.ID]
	var userRating models.ReelRating
	if errRt := database.DB.Select("score").Where("reel_id = ? AND user_id = ?", reelID, user.ID).First(&userRating).Error; errRt == nil {
		comment.AuthorRating = userRating.Score
	}

	w.WriteHeader(http.StatusCreated)
	_ = json.NewEncoder(w).Encode(comment)
}

// DeleteReelComment borra un comentario del propio usuario
func DeleteReelComment(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	commentID, err := uuid.Parse(chi.URLParam(r, "comment_id"))
	if err != nil {
		http.Error(w, `{"error":"ID de comentario inválido"}`, http.StatusBadRequest)
		return
	}

	var comment models.ReelComment
	if err := database.DB.First(&comment, "id = ?", commentID).Error; err != nil {
		http.Error(w, `{"error":"Comentario no encontrado"}`, http.StatusNotFound)
		return
	}

	if comment.UserID != user.ID && !isReelAdmin(user) {
		http.Error(w, `{"error":"No puedes eliminar comentarios de otros usuarios"}`, http.StatusForbidden)
		return
	}

	err = database.DB.Transaction(func(tx *gorm.DB) error {
		if err := tx.Delete(&comment).Error; err != nil {
			return err
		}
		deletedCount := int64(1)
		// Si es un comentario raíz, eliminar también sus respuestas para no dejar hilos huérfanos
		if comment.ParentID == nil {
			resChildren := tx.Where("parent_id = ?", comment.ID).Delete(&models.ReelComment{})
			if resChildren.Error != nil {
				return resChildren.Error
			}
			deletedCount += resChildren.RowsAffected
		}
		return tx.Model(&models.Reel{}).Where("id = ?", comment.ReelID).
			Update("comments_count", gorm.Expr("GREATEST(0, comments_count - ?)", deletedCount)).Error
	})

	if err != nil {
		http.Error(w, `{"error":"Error al eliminar el comentario"}`, http.StatusInternalServerError)
		return
	}

	_ = json.NewEncoder(w).Encode(map[string]string{"status": "deleted"})
}

type ReportCommentRequest struct {
	Reason string `json:"reason"`
}

// ReportReelComment permite reportar comentarios ofensivos o discriminatorios.
// Al alcanzar 3 reportes únicos (o 2 por odio/discriminación/+18), oculta el comentario automáticamente.
func ReportReelComment(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	commentID, err := uuid.Parse(chi.URLParam(r, "comment_id"))
	if err != nil {
		http.Error(w, `{"error":"ID de comentario inválido"}`, http.StatusBadRequest)
		return
	}

	var req ReportCommentRequest
	if r.Body != nil {
		_ = json.NewDecoder(r.Body).Decode(&req)
	}
	reason := normalizeReportReason(req.Reason)

	var comment models.ReelComment
	if err := database.DB.First(&comment, "id = ?", commentID).Error; err != nil {
		http.Error(w, `{"error":"Comentario no encontrado"}`, http.StatusNotFound)
		return
	}
	if comment.UserID == user.ID {
		http.Error(w, `{"error":"No puedes reportar tu propio comentario"}`, http.StatusBadRequest)
		return
	}

	alreadyReported := false
	removedNow := false

	err = database.DB.Transaction(func(tx *gorm.DB) error {
		report := models.ReelCommentReport{
			CommentID: commentID,
			ReelID:    comment.ReelID,
			UserID:    user.ID,
			Reason:    reason,
		}
		res := tx.Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "comment_id"}, {Name: "user_id"}},
			DoNothing: true,
		}).Create(&report)
		if res.Error != nil {
			return res.Error
		}
		if res.RowsAffected == 0 {
			alreadyReported = true
			return nil
		}

		var totalReports int64
		if err := tx.Model(&models.ReelCommentReport{}).
			Where("comment_id = ?", commentID).
			Count(&totalReports).Error; err != nil {
			return err
		}

		threshold := int64(3)
		if reason == "nsfw_gore" || reason == "harassment_hate" {
			threshold = 2
		}

		if totalReports >= threshold {
			if err := tx.Delete(&comment).Error; err != nil {
				return err
			}
			if err := tx.Model(&models.Reel{}).Where("id = ?", comment.ReelID).
				Update("comments_count", gorm.Expr("GREATEST(0, comments_count - 1)")).Error; err != nil {
				return err
			}
			removedNow = true
		}
		return nil
	})

	if err != nil {
		http.Error(w, `{"error":"Error al reportar el comentario"}`, http.StatusInternalServerError)
		return
	}

	if alreadyReported {
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"status":  "already_reported",
			"removed": false,
			"message": "Ya habías reportado este comentario.",
		})
		return
	}

	msg := "Gracias por reportar. Revisaremos este comentario."
	if removedNow {
		msg = "Comentario ocultado automáticamente por múltiples reportes."
	}
	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"status":  "reported",
		"removed": removedNow,
		"message": msg,
	})
}

// ==============================================================================
// PERFIL DE REELS DEL USUARIO (SUBIDOS, GUARDADOS, LIKES Y MÉTRICAS)
// ==============================================================================

// computeCreatorWallet calcula saldo histórico, retiros pendientes, pagados y disponible para un creador.
