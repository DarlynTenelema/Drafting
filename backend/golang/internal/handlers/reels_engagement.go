package handlers

import (
	"encoding/json"
	"fmt"
	"math"
	"net/http"
	"sort"
	"strings"
	"sync"
	"time"

	"backend/internal/database"
	"backend/internal/middleware"
	"backend/internal/models"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// ==============================================================================
// 1. BARRA INTERACTIVA DE CALIFICACIÓN (1% - 100%)
// ==============================================================================

type RateReelRequest struct {
	Score int `json:"score"` // 1 a 100
}

// RateReel guarda o actualiza la calificación (1..100%) de un usuario sobre un Brief
func RateReel(w http.ResponseWriter, r *http.Request) {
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

	var req RateReelRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Cuerpo de petición inválido"}`, http.StatusBadRequest)
		return
	}
	if req.Score < 1 || req.Score > 100 {
		http.Error(w, `{"error":"La calificación debe estar entre 1 y 100"}`, http.StatusBadRequest)
		return
	}

	var reelCreatorID uuid.UUID
	var avgScore float64
	var totalRatings int64

	err = database.DB.Transaction(func(tx *gorm.DB) error {
		var reel models.Reel
		if errFind := tx.Select("id, creator_id").First(&reel, "id = ?", reelID).Error; errFind != nil {
			return errFind
		}
		reelCreatorID = reel.CreatorID

		now := time.Now().UTC()
		rating := models.ReelRating{
			ReelID:    reelID,
			UserID:    user.ID,
			Score:     req.Score,
			CreatedAt: now,
			UpdatedAt: now,
		}
		if errUpsert := tx.Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "reel_id"}, {Name: "user_id"}},
			DoUpdates: clause.AssignmentColumns([]string{"score", "updated_at"}),
		}).Create(&rating).Error; errUpsert != nil {
			return errUpsert
		}

		type ratingAgg struct {
			Avg   float64
			Count int64
		}
		var agg ratingAgg
		if errAgg := tx.Model(&models.ReelRating{}).
			Select("COALESCE(AVG(score), 0) as avg, COUNT(*) as count").
			Where("reel_id = ?", reelID).
			Scan(&agg).Error; errAgg != nil {
			return errAgg
		}

		avgScore = math.Round(agg.Avg*100) / 100
		totalRatings = agg.Count

		return tx.Model(&models.Reel{}).Where("id = ?", reelID).Updates(map[string]interface{}{
			"rating_avg":   avgScore,
			"rating_count": int(totalRatings),
		}).Error
	})

	if err != nil {
		http.Error(w, `{"error":"No se pudo guardar la calificación"}`, http.StatusInternalServerError)
		return
	}

	if reelCreatorID != uuid.Nil {
		reelIDCopy := reelID
		notifyBriefInteraction(briefInteractionInput{
			RecipientID: reelCreatorID,
			Actor:       user,
			Type:        "rating",
			ReelID:      &reelIDCopy,
			Snippet:     fmt.Sprintf("%d%%", req.Score),
		})
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"my_rating":    req.Score,
		"rating_avg":   avgScore,
		"rating_count": totalRatings,
	})
}

// ==============================================================================
// 2. RANKING SEMANAL DE BRIEF + CORONA TEMPORAL (TOP 1, 2, 3)
// ==============================================================================

type WeeklyCreatorRankEntry struct {
	Rank        int       `json:"rank"`
	UserID      uuid.UUID `json:"user_id"`
	Username    string    `json:"username"`
	ProfilePic  string    `json:"profile_pic"`
	IsPro       bool      `json:"is_pro"`
	WeeklyScore float64   `json:"weekly_score"`
	TotalViews  int       `json:"total_views"`
	TotalLikes  int       `json:"total_likes"`
	ReelsCount  int       `json:"reels_count"`
	AvgRating   float64   `json:"avg_rating"`
}

var (
	weeklyRanksCacheMu sync.RWMutex
	weeklyRanksCache   map[uuid.UUID]int
	weeklyRanksExpiry  time.Time
)

func computeWeeklyReelScore(r models.Reel) float64 {
	return float64(r.LikesCount)*3.0 +
		float64(r.SavesCount)*4.0 +
		float64(r.CommentsCount)*5.0 +
		float64(r.ViewsCount)*0.2 +
		(r.RatingAvg*float64(r.RatingCount))*0.15 +
		float64(r.VideoRepliesCount)*6.0
}

// getWeeklyTopCreatorRanks devuelve un mapa cacheado (5 min TTL) con los 3 mejores creadores de los últimos 7 días
func getWeeklyTopCreatorRanks() map[uuid.UUID]int {
	now := time.Now().UTC()
	weeklyRanksCacheMu.RLock()
	if weeklyRanksCache != nil && now.Before(weeklyRanksExpiry) {
		defer weeklyRanksCacheMu.RUnlock()
		return weeklyRanksCache
	}
	weeklyRanksCacheMu.RUnlock()

	since := now.AddDate(0, 0, -7)
	var weekReels []models.Reel
	if err := database.DB.
		Select("id, creator_id, likes_count, saves_count, comments_count, views_count, rating_avg, rating_count, video_replies_count").
		Where("active = true AND moderation_status IN ('approved', 'verified_safe') AND created_at >= ?", since).
		Find(&weekReels).Error; err != nil {
		return map[uuid.UUID]int{}
	}

	creatorScores := map[uuid.UUID]float64{}
	for _, rl := range weekReels {
		creatorScores[rl.CreatorID] += computeWeeklyReelScore(rl)
	}

	type kv struct {
		id    uuid.UUID
		score float64
	}
	ranked := make([]kv, 0, len(creatorScores))
	for id, sc := range creatorScores {
		if sc > 0 {
			ranked = append(ranked, kv{id: id, score: sc})
		}
	}
	sort.Slice(ranked, func(i, j int) bool { return ranked[i].score > ranked[j].score })

	result := map[uuid.UUID]int{}
	for i := 0; i < len(ranked) && i < 3; i++ {
		result[ranked[i].id] = i + 1
	}

	weeklyRanksCacheMu.Lock()
	weeklyRanksCache = result
	weeklyRanksExpiry = now.Add(5 * time.Minute)
	weeklyRanksCacheMu.Unlock()

	return result
}

// GetWeeklyReelsLeaderboard devuelve el Top 10 de videos y Top 10 de creadores de los últimos 7 días
func GetWeeklyReelsLeaderboard(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	viewer := getOptionalUser(r)
	now := time.Now().UTC()
	since := now.AddDate(0, 0, -7)

	var weekReels []models.Reel
	query := database.DB.
		Where("active = true AND moderation_status IN ('approved', 'verified_safe') AND created_at >= ?", since).
		Preload("Creator")
	if blockedIDs := getBlockedUserIDsForViewer(viewer); len(blockedIDs) > 0 {
		query = query.Where("creator_id NOT IN ?", blockedIDs)
	}
	if err := query.Find(&weekReels).Error; err != nil {
		http.Error(w, `{"error":"Error al cargar ranking semanal"}`, http.StatusInternalServerError)
		return
	}

	// 1. Ordenar Top 10 videos de la semana
	sort.Slice(weekReels, func(i, j int) bool {
		return computeWeeklyReelScore(weekReels[i]) > computeWeeklyReelScore(weekReels[j])
	})

	topReelsLimit := 10
	if len(weekReels) < topReelsLimit {
		topReelsLimit = len(weekReels)
	}
	topReels := make([]models.Reel, topReelsLimit)
	copy(topReels, weekReels[:topReelsLimit])
	if len(topReels) > 0 {
		enrichReelsFeedMetadata(topReels, viewer, now)
	}

	// 2. Agrupar Top 10 creadores de la semana
	type creatorAgg struct {
		user         models.User
		score        float64
		views        int
		likes        int
		reelsCount   int
		ratingSum    float64
		ratingWeight int
	}
	byCreator := map[uuid.UUID]*creatorAgg{}
	for _, rl := range weekReels {
		agg, exists := byCreator[rl.CreatorID]
		if !exists {
			agg = &creatorAgg{user: rl.Creator}
			byCreator[rl.CreatorID] = agg
		}
		agg.score += computeWeeklyReelScore(rl)
		agg.views += rl.ViewsCount
		agg.likes += rl.LikesCount
		agg.reelsCount++
		if rl.RatingCount > 0 {
			agg.ratingSum += rl.RatingAvg * float64(rl.RatingCount)
			agg.ratingWeight += rl.RatingCount
		}
	}

	creators := make([]WeeklyCreatorRankEntry, 0, len(byCreator))
	for cid, agg := range byCreator {
		avgRating := 0.0
		if agg.ratingWeight > 0 {
			avgRating = math.Round((agg.ratingSum/float64(agg.ratingWeight))*10) / 10
		}
		creators = append(creators, WeeklyCreatorRankEntry{
			UserID:      cid,
			Username:    agg.user.Username,
			ProfilePic:  agg.user.ProfilePic,
			IsPro:       agg.user.HasActivePass(now),
			WeeklyScore: math.Round(agg.score*10) / 10,
			TotalViews:  agg.views,
			TotalLikes:  agg.likes,
			ReelsCount:  agg.reelsCount,
			AvgRating:   avgRating,
		})
	}
	sort.Slice(creators, func(i, j int) bool {
		return creators[i].WeeklyScore > creators[j].WeeklyScore
	})
	if len(creators) > 10 {
		creators = creators[:10]
	}
	for i := range creators {
		creators[i].Rank = i + 1
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"period_days":  7,
		"week_start":   since.Format(time.RFC3339),
		"week_end":     now.Format(time.RFC3339),
		"top_reels":    topReels,
		"top_creators": creators,
	})
}

// ==============================================================================
// 3. RESPUESTAS EN VIDEO / DUELOS ("⚔️ Superar esta jugada")
// ==============================================================================

type CreateVideoReplyRequest struct {
	ReplyReelID string `json:"reply_reel_id"`
	Caption     string `json:"caption"`
}

// GetReelVideoReplies lista las respuestas en video (duelos) enlazadas a un Brief, con búsqueda opcional ?q=
func GetReelVideoReplies(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	parentReelID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de reel inválido"}`, http.StatusBadRequest)
		return
	}

	viewer := getOptionalUser(r)
	searchQ := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("q")))

	var links []models.ReelVideoReply
	query := database.DB.Where("parent_reel_id = ?", parentReelID).Order("created_at DESC").Limit(100)
	if blockedIDs := getBlockedUserIDsForViewer(viewer); len(blockedIDs) > 0 {
		query = query.Where("user_id NOT IN ?", blockedIDs)
	}
	if err := query.Find(&links).Error; err != nil {
		http.Error(w, `{"error":"Error al cargar respuestas en video"}`, http.StatusInternalServerError)
		return
	}

	if len(links) == 0 {
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"replies": []models.ReelVideoReply{},
			"count":   0,
		})
		return
	}

	replyIDs := make([]uuid.UUID, 0, len(links))
	for _, l := range links {
		replyIDs = append(replyIDs, l.ReplyReelID)
	}

	var replyReels []models.Reel
	database.DB.
		Where("id IN ? AND active = true AND moderation_status IN ('approved', 'verified_safe')", replyIDs).
		Preload("Creator").
		Find(&replyReels)

	if len(replyReels) > 0 {
		enrichReelsFeedMetadata(replyReels, viewer, time.Now().UTC())
	}

	reelMap := make(map[uuid.UUID]models.Reel, len(replyReels))
	for _, rl := range replyReels {
		reelMap[rl.ID] = rl
	}

	enriched := make([]models.ReelVideoReply, 0, len(links))
	for _, l := range links {
		rl, ok := reelMap[l.ReplyReelID]
		if !ok {
			continue
		}
		if searchQ != "" {
			haystack := strings.ToLower(rl.Title + " " + l.Caption + " " + rl.CreatorUsername + " " + rl.Description)
			if !strings.Contains(haystack, searchQ) {
				continue
			}
		}
		rlCopy := rl
		l.ReplyReel = &rlCopy
		enriched = append(enriched, l)
	}

	// Ordenar respuestas más gustadas/calificadas primero
	sort.SliceStable(enriched, func(i, j int) bool {
		return computeWeeklyReelScore(*enriched[i].ReplyReel) > computeWeeklyReelScore(*enriched[j].ReplyReel)
	})

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"replies": enriched,
		"count":   len(enriched),
	})
}

// CreateReelVideoReply enlaza uno de los videos propios del usuario como duelo/respuesta a otro Brief
func CreateReelVideoReply(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	parentReelID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de reel inválido"}`, http.StatusBadRequest)
		return
	}

	var req CreateVideoReplyRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Cuerpo de petición inválido"}`, http.StatusBadRequest)
		return
	}

	replyReelID, err := uuid.Parse(strings.TrimSpace(req.ReplyReelID))
	if err != nil {
		http.Error(w, `{"error":"ID del video de respuesta inválido"}`, http.StatusBadRequest)
		return
	}
	if replyReelID == parentReelID {
		http.Error(w, `{"error":"No puedes responder un video consigo mismo"}`, http.StatusBadRequest)
		return
	}

	caption := truncateSnippet(req.Caption, 180)

	var parentReel models.Reel
	if err := database.DB.Select("id, creator_id").First(&parentReel, "id = ? AND active = true", parentReelID).Error; err != nil {
		http.Error(w, `{"error":"El Brief original no existe"}`, http.StatusNotFound)
		return
	}

	var replyReel models.Reel
	if err := database.DB.Preload("Creator").First(&replyReel, "id = ? AND creator_id = ? AND active = true", replyReelID, user.ID).Error; err != nil {
		http.Error(w, `{"error":"Solo puedes enlazar un Brief propio que esté publicado"}`, http.StatusForbidden)
		return
	}

	entry := models.ReelVideoReply{
		ParentReelID: parentReelID,
		ReplyReelID:  replyReelID,
		UserID:       user.ID,
		Caption:      caption,
	}

	createdNow := false
	err = database.DB.Transaction(func(tx *gorm.DB) error {
		res := tx.Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "parent_reel_id"}, {Name: "reply_reel_id"}},
			DoNothing: true,
		}).Create(&entry)
		if res.Error != nil {
			return res.Error
		}
		if res.RowsAffected > 0 {
			createdNow = true
			return tx.Model(&models.Reel{}).Where("id = ?", parentReelID).
				Update("video_replies_count", gorm.Expr("video_replies_count + 1")).Error
		}
		return nil
	})

	if err != nil {
		http.Error(w, `{"error":"No se pudo publicar la respuesta en video"}`, http.StatusInternalServerError)
		return
	}

	if createdNow && parentReel.CreatorID != uuid.Nil {
		parentCopy := parentReelID
		notifyBriefInteraction(briefInteractionInput{
			RecipientID: parentReel.CreatorID,
			Actor:       user,
			Type:        "video_reply",
			ReelID:      &parentCopy,
			Snippet:     replyReel.Title,
		})
	}

	enrichedList := []models.Reel{replyReel}
	enrichReelsFeedMetadata(enrichedList, user, time.Now().UTC())
	entry.ReplyReel = &enrichedList[0]

	w.WriteHeader(http.StatusCreated)
	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"status":  "created",
		"reply":   entry,
		"created": createdNow,
	})
}

// DeleteReelVideoReply desvincula una respuesta en video propia
func DeleteReelVideoReply(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	parentReelID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de reel inválido"}`, http.StatusBadRequest)
		return
	}
	replyReelID, err := uuid.Parse(chi.URLParam(r, "reply_reel_id"))
	if err != nil {
		http.Error(w, `{"error":"ID de respuesta inválido"}`, http.StatusBadRequest)
		return
	}

	err = database.DB.Transaction(func(tx *gorm.DB) error {
		q := tx.Where("parent_reel_id = ? AND reply_reel_id = ?", parentReelID, replyReelID)
		if !isReelAdmin(user) {
			q = q.Where("user_id = ?", user.ID)
		}
		res := q.Delete(&models.ReelVideoReply{})
		if res.Error != nil {
			return res.Error
		}
		if res.RowsAffected > 0 {
			return tx.Model(&models.Reel{}).Where("id = ?", parentReelID).
				Update("video_replies_count", gorm.Expr("GREATEST(0, video_replies_count - 1)")).Error
		}
		return nil
	})

	if err != nil {
		http.Error(w, `{"error":"No se pudo eliminar la respuesta en video"}`, http.StatusInternalServerError)
		return
	}

	_ = json.NewEncoder(w).Encode(map[string]string{"status": "deleted"})
}
