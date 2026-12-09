package handlers

import (
	"encoding/json"
	"fmt"
	"math"
	"net/http"
	"strings"
	"time"

	"backend/internal/database"
	"backend/internal/middleware"
	"backend/internal/models"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

func computeCreatorWallet(tx *gorm.DB, userID uuid.UUID, lifetimeViews int64, currentReelVerifiedViews int64) (effectiveViews int64, totalEarned, pendingUSD, paidUSD, availableUSD float64) {
	effectiveViews = lifetimeViews
	if currentReelVerifiedViews > effectiveViews {
		effectiveViews = currentReelVerifiedViews
	}
	totalEarned = math.Round(float64(effectiveViews)*CreatorPayoutPerViewUSD*10000) / 10000

	type payoutSum struct {
		Status string
		Total  float64
	}
	var sums []payoutSum
	tx.Model(&models.CreatorPayoutRequest{}).
		Select("status, COALESCE(SUM(amount_usd), 0) as total").
		Where("user_id = ? AND status IN ?", userID, []string{"pending", "approved", "paid"}).
		Group("status").
		Scan(&sums)

	for _, s := range sums {
		switch s.Status {
		case "pending", "approved":
			pendingUSD += s.Total
		case "paid":
			paidUSD += s.Total
		}
	}
	pendingUSD = math.Round(pendingUSD*10000) / 10000
	paidUSD = math.Round(paidUSD*10000) / 10000
	availableUSD = math.Round((totalEarned-pendingUSD-paidUSD)*10000) / 10000
	if availableUSD < 0 {
		availableUSD = 0
	}
	return
}

// GetMyUploadedReels entrega los videos subidos por el usuario autenticado con estadísticas agregadas en SQL y billetera de creador
func GetMyUploadedReels(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	type aggStats struct {
		TotalReels         int64
		TotalViews         int64
		TotalVerifiedViews int64
		TotalLikes         int64
		TotalComments      int64
		TotalSaves         int64
	}
	var agg aggStats
	database.DB.Model(&models.Reel{}).
		Select(`COUNT(*) as total_reels,
			COALESCE(SUM(views_count), 0) as total_views,
			COALESCE(SUM(verified_views_count), 0) as total_verified_views,
			COALESCE(SUM(likes_count), 0) as total_likes,
			COALESCE(SUM(comments_count), 0) as total_comments,
			COALESCE(SUM(saves_count), 0) as total_saves`).
		Where("creator_id = ?", user.ID).
		Scan(&agg)

	var reels []models.Reel
	myReelsQuery := database.DB.Where("creator_id = ?", user.ID)
	if searchQ := strings.TrimSpace(r.URL.Query().Get("q")); searchQ != "" {
		likePattern := "%" + searchQ + "%"
		myReelsQuery = myReelsQuery.Where("title ILIKE ? OR description ILIKE ? OR champion_name ILIKE ?", likePattern, likePattern, likePattern)
	}
	if err := myReelsQuery.
		Order("created_at DESC").
		Limit(120).
		Find(&reels).Error; err != nil {
		http.Error(w, `{"error":"Error al consultar videos subidos"}`, http.StatusInternalServerError)
		return
	}

	userIsPro := user.HasActivePass(time.Now().UTC())
	for i := range reels {
		resolveReelMediaURLs(&reels[i])
		reels[i].CreatorUsername = user.Username
		reels[i].CreatorAvatar = user.ProfilePic
		reels[i].CreatorIsPro = userIsPro
		if reels[i].Orientation == "" {
			reels[i].Orientation = detectVideoOrientation(reels[i].Width, reels[i].Height, "")
		}
	}

	var followersCount, followingCount int64
	database.DB.Model(&models.UserFollow{}).Where("following_id = ?", user.ID).Count(&followersCount)
	database.DB.Model(&models.UserFollow{}).Where("follower_id = ?", user.ID).Count(&followingCount)

	effectiveVerified, totalEarned, pendingUSD, paidUSD, availableUSD := computeCreatorWallet(
		database.DB, user.ID, user.LifetimeVerifiedViews, agg.TotalVerifiedViews,
	)

	stats := models.UserReelsProfileStats{
		TotalReels:            agg.TotalReels,
		TotalViews:            agg.TotalViews,
		TotalVerifiedViews:    agg.TotalVerifiedViews,
		LifetimeVerifiedViews: effectiveVerified,
		TotalLikes:            agg.TotalLikes,
		TotalComments:         agg.TotalComments,
		TotalSaves:            agg.TotalSaves,
		FollowersCount:        followersCount,
		FollowingCount:        followingCount,
		EstimatedEarningsUSD:  totalEarned,
		PendingPayoutUSD:      pendingUSD,
		PaidOutUSD:            paidUSD,
		AvailableBalanceUSD:   availableUSD,
		MinPayoutUSD:          MinCreatorPayoutUSD,
		CanWithdraw:           availableUSD >= MinCreatorPayoutUSD,
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"user": map[string]interface{}{
			"id":            user.ID,
			"username":      user.Username,
			"profile_pic":   user.ProfilePic,
			"bio":           user.Bio,
			"twitch_url":    user.TwitchURL,
			"tiktok_url":    user.TikTokURL,
			"facebook_url":  user.FacebookURL,
			"youtube_url":   user.YouTubeURL,
			"instagram_url": user.InstagramURL,
			"kick_url":      user.KickURL,
			"is_pro":        userIsPro,
		},
		"stats": stats,
		"reels": reels,
	})
}

// GetMyLikedReels entrega los videos que le gustan al usuario autenticado
func GetMyLikedReels(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	var reels []models.Reel
	err := database.DB.Table("reels").
		Joins("INNER JOIN reel_likes ON reel_likes.reel_id = reels.id").
		Where("reel_likes.user_id = ? AND reels.active = ? AND reels.deleted_at IS NULL", user.ID, true).
		Order("reel_likes.created_at DESC").
		Preload("Creator").
		Find(&reels).Error

	if err != nil {
		http.Error(w, `{"error":"Error al consultar videos con me gusta"}`, http.StatusInternalServerError)
		return
	}

	nowLiked := time.Now().UTC()
	for i := range reels {
		resolveReelMediaURLs(&reels[i])
		reels[i].HasLiked = true
		reels[i].CreatorUsername = reels[i].Creator.Username
		reels[i].CreatorAvatar = reels[i].Creator.ProfilePic
		reels[i].CreatorIsPro = reels[i].Creator.HasActivePass(nowLiked)
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"reels": reels,
		"count": len(reels),
	})
}

// GetMySavedReels entrega los videos guardados en favoritos por el usuario autenticado
func GetMySavedReels(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	var reels []models.Reel
	err := database.DB.Table("reels").
		Joins("INNER JOIN reel_saves ON reel_saves.reel_id = reels.id").
		Where("reel_saves.user_id = ? AND reels.active = ? AND reels.deleted_at IS NULL", user.ID, true).
		Order("reel_saves.created_at DESC").
		Preload("Creator").
		Find(&reels).Error

	if err != nil {
		http.Error(w, `{"error":"Error al consultar videos guardados"}`, http.StatusInternalServerError)
		return
	}

	nowSaved := time.Now().UTC()
	for i := range reels {
		resolveReelMediaURLs(&reels[i])
		reels[i].HasSaved = true
		reels[i].CreatorUsername = reels[i].Creator.Username
		reels[i].CreatorAvatar = reels[i].Creator.ProfilePic
		reels[i].CreatorIsPro = reels[i].Creator.HasActivePass(nowSaved)
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"reels": reels,
		"count": len(reels),
	})
}

// GetUserReelsProfile obtiene el perfil público de reels de cualquier invocador (incluye bio, redes, vistas y seguidores)
func GetUserReelsProfile(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	targetUserID, err := uuid.Parse(chi.URLParam(r, "user_id"))
	if err != nil {
		http.Error(w, `{"error":"ID de usuario inválido"}`, http.StatusBadRequest)
		return
	}

	var targetUser models.User
	if err := database.DB.Select("id, username, profile_pic, bio, twitch_url, tiktok_url, facebook_url, youtube_url, instagram_url, kick_url, pass_status, pass_expires_at, subscription_plan, subscription_ends_at, created_at").First(&targetUser, "id = ?", targetUserID).Error; err != nil {
		http.Error(w, `{"error":"Usuario no encontrado"}`, http.StatusNotFound)
		return
	}

	type aggStats struct {
		TotalReels         int64
		TotalViews         int64
		TotalVerifiedViews int64
		TotalLikes         int64
	}
	var agg aggStats
	database.DB.Model(&models.Reel{}).
		Select(`COUNT(*) as total_reels,
			COALESCE(SUM(views_count), 0) as total_views,
			COALESCE(SUM(verified_views_count), 0) as total_verified_views,
			COALESCE(SUM(likes_count), 0) as total_likes`).
		Where("creator_id = ? AND active = ?", targetUserID, true).
		Scan(&agg)

	var reels []models.Reel
	if err := database.DB.Where("creator_id = ? AND active = ?", targetUserID, true).
		Order("created_at DESC").
		Limit(120).
		Find(&reels).Error; err != nil {
		http.Error(w, `{"error":"Error al consultar reels del usuario"}`, http.StatusInternalServerError)
		return
	}

	var followersCount, followingCount int64
	database.DB.Model(&models.UserFollow{}).Where("following_id = ?", targetUserID).Count(&followersCount)
	database.DB.Model(&models.UserFollow{}).Where("follower_id = ?", targetUserID).Count(&followingCount)

	isFollowing := false
	if currentUser := getOptionalUser(r); currentUser != nil && currentUser.ID != targetUserID {
		var cnt int64
		database.DB.Model(&models.UserFollow{}).
			Where("follower_id = ? AND following_id = ?", currentUser.ID, targetUserID).
			Count(&cnt)
		isFollowing = cnt > 0
	}

	targetIsPro := targetUser.HasActivePass(time.Now().UTC())
	for i := range reels {
		resolveReelMediaURLs(&reels[i])
		reels[i].CreatorUsername = targetUser.Username
		reels[i].CreatorAvatar = targetUser.ProfilePic
		reels[i].CreatorIsPro = targetIsPro
		reels[i].CreatorFollowersCount = followersCount
		reels[i].IsFollowing = isFollowing
		if reels[i].Orientation == "" {
			reels[i].Orientation = detectVideoOrientation(reels[i].Width, reels[i].Height, "")
		}
	}

	stats := models.UserReelsProfileStats{
		TotalReels:         agg.TotalReels,
		TotalViews:         agg.TotalViews,
		TotalVerifiedViews: agg.TotalVerifiedViews,
		TotalLikes:         agg.TotalLikes,
		FollowersCount:     followersCount,
		FollowingCount:     followingCount,
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"user": map[string]interface{}{
			"id":            targetUser.ID,
			"username":      targetUser.Username,
			"profile_pic":   targetUser.ProfilePic,
			"bio":           targetUser.Bio,
			"twitch_url":    targetUser.TwitchURL,
			"tiktok_url":    targetUser.TikTokURL,
			"facebook_url":  targetUser.FacebookURL,
			"youtube_url":   targetUser.YouTubeURL,
			"instagram_url": targetUser.InstagramURL,
			"kick_url":      targetUser.KickURL,
			"is_pro":        targetIsPro,
			"is_following":  isFollowing,
		},
		"stats": stats,
		"reels": reels,
	})
}

// ToggleFollowCreator sigue o deja de seguir a un creador en PostgreSQL
func ToggleFollowCreator(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	targetUserID, err := uuid.Parse(chi.URLParam(r, "user_id"))
	if err != nil {
		http.Error(w, `{"error":"ID de usuario inválido"}`, http.StatusBadRequest)
		return
	}
	if targetUserID == user.ID {
		http.Error(w, `{"error":"No puedes seguirte a ti mismo"}`, http.StatusBadRequest)
		return
	}

	var exists int64
	database.DB.Model(&models.User{}).Where("id = ?", targetUserID).Count(&exists)
	if exists == 0 {
		http.Error(w, `{"error":"Usuario no encontrado"}`, http.StatusNotFound)
		return
	}

	var following bool
	var followersCount int64

	err = database.DB.Transaction(func(tx *gorm.DB) error {
		var existing models.UserFollow
		errFind := tx.Where("follower_id = ? AND following_id = ?", user.ID, targetUserID).First(&existing).Error
		if errFind == nil {
			if errDel := tx.Delete(&existing).Error; errDel != nil {
				return errDel
			}
			following = false
		} else {
			entry := models.UserFollow{FollowerID: user.ID, FollowingID: targetUserID}
			if errIns := tx.Create(&entry).Error; errIns != nil {
				return errIns
			}
			following = true
		}
		return tx.Model(&models.UserFollow{}).Where("following_id = ?", targetUserID).Count(&followersCount).Error
	})

	if err != nil {
		http.Error(w, `{"error":"Error al actualizar seguimiento"}`, http.StatusInternalServerError)
		return
	}

	if following {
		notifyBriefInteraction(briefInteractionInput{
			RecipientID: targetUserID,
			Actor:       user,
			Type:        "follow",
		})
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"following":       following,
		"followers_count": followersCount,
	})
}

// ==============================================================================
// SISTEMA DE RETIROS DE CREADORES ($0.01 / 1,000 VISTAS VERIFICADAS • MÍN. $100)
// ==============================================================================

type RequestCreatorPayoutBody struct {
	PayoutMethod      string `json:"payout_method"`      // "paypal", "wise", "binance", "bank"
	PayoutDestination string `json:"payout_destination"` // Correo de PayPal, ID Binance, IBAN/cuenta
}

// RequestCreatorPayout crea una solicitud de retiro si el creador tiene >= $100 USD disponibles
func RequestCreatorPayout(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	var req RequestCreatorPayoutBody
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Cuerpo de petición inválido"}`, http.StatusBadRequest)
		return
	}

	method := strings.ToLower(strings.TrimSpace(req.PayoutMethod))
	switch method {
	case "paypal", "wise", "binance", "bank":
	default:
		http.Error(w, `{"error":"Método de pago inválido (usa paypal, wise, binance o bank)"}`, http.StatusBadRequest)
		return
	}

	dest := strings.TrimSpace(req.PayoutDestination)
	if len(dest) < 4 || len(dest) > 255 {
		http.Error(w, `{"error":"Debes ingresar una cuenta o correo válido para recibir el pago"}`, http.StatusBadRequest)
		return
	}

	var created models.CreatorPayoutRequest
	var availableBefore float64

	err := database.DB.Transaction(func(tx *gorm.DB) error {
		var lockedUser models.User
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&lockedUser, "id = ?", user.ID).Error; err != nil {
			return err
		}

		var currentReelVerified int64
		tx.Model(&models.Reel{}).
			Select("COALESCE(SUM(verified_views_count), 0)").
			Where("creator_id = ?", user.ID).
			Scan(&currentReelVerified)

		effectiveViews, _, _, _, avail := computeCreatorWallet(tx, user.ID, lockedUser.LifetimeVerifiedViews, currentReelVerified)
		availableBefore = avail
		if avail < MinCreatorPayoutUSD {
			return fmt.Errorf("INSUFFICIENT_BALANCE")
		}

		created = models.CreatorPayoutRequest{
			UserID:                user.ID,
			AmountUSD:             avail,
			VerifiedViewsSnapshot: effectiveViews,
			PayoutMethod:          method,
			PayoutDestination:     dest,
			Status:                "pending",
		}
		return tx.Create(&created).Error
	})

	if err != nil {
		if err.Error() == "INSUFFICIENT_BALANCE" {
			http.Error(w, fmt.Sprintf(`{"error":"El mínimo de retiro es $%.2f USD. Tu saldo disponible actual es $%.2f USD."}`, MinCreatorPayoutUSD, availableBefore), http.StatusBadRequest)
			return
		}
		http.Error(w, `{"error":"Error al registrar la solicitud de retiro"}`, http.StatusInternalServerError)
		return
	}

	w.WriteHeader(http.StatusCreated)
	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"status":  "pending",
		"payout":  created,
		"message": "Solicitud de retiro enviada. Será revisada y procesada por el equipo.",
	})
}

// GetMyPayoutRequests devuelve el historial de retiros y estado actual de billetera del creador
func GetMyPayoutRequests(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	var currentReelVerified int64
	database.DB.Model(&models.Reel{}).
		Select("COALESCE(SUM(verified_views_count), 0)").
		Where("creator_id = ?", user.ID).
		Scan(&currentReelVerified)

	effectiveViews, totalEarned, pendingUSD, paidUSD, availableUSD := computeCreatorWallet(
		database.DB, user.ID, user.LifetimeVerifiedViews, currentReelVerified,
	)

	var payouts []models.CreatorPayoutRequest
	database.DB.Where("user_id = ?", user.ID).Order("created_at DESC").Limit(50).Find(&payouts)

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"wallet": map[string]interface{}{
			"lifetime_verified_views": effectiveViews,
			"rate_per_1000_views_usd": CreatorPayoutPerViewUSD * 1000.0,
			"total_earned_usd":        totalEarned,
			"pending_payout_usd":      pendingUSD,
			"paid_out_usd":            paidUSD,
			"available_balance_usd":   availableUSD,
			"min_payout_usd":          MinCreatorPayoutUSD,
			"can_withdraw":            availableUSD >= MinCreatorPayoutUSD,
		},
		"payouts": payouts,
	})
}

// AdminListPayoutRequests lista solicitudes de retiro para revisión del administrador
