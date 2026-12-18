package handlers

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"log"
	"net"
	"net/http"
	"strconv"
	"strings"
	"time"

	"backend/internal/config"
	"backend/internal/database"
	"backend/internal/middleware"
	"backend/internal/models"
	"backend/internal/storage"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
)

const (
	MaxReelUploadBytes       = 20 << 20 // 20 MB máximo para videos 720p comprimidos (5-60s)
	MinReelDurationSeconds   = 5
	MaxReelDurationSeconds   = 60
	MaxReelsPerDayPerCreator = 2
	MinVerifiedWatchPercent  = 90
	MinReportsToAutoSilence  = 10
	ReportSilenceRatioMin    = 0.02 // 2% de las vistas para evitar brigading en videos virales
	ReportLowViewsThreshold  = 500
	CreatorPayoutPerViewUSD  = 0.00001 // $0.01 por cada 1,000 vistas verificadas ($10 por millón)
	MinCreatorPayoutUSD      = 100.0   // Mínimo $100 USD para solicitar retiro en efectivo
)

// detectVideoOrientation determina si el video es horizontal ('landscape') o vertical ('portrait').
func detectVideoOrientation(width, height int, requested string) string {
	if width > 0 && height > 0 {
		if float64(width) > float64(height)*1.05 {
			return "landscape"
		}
		return "portrait"
	}
	if strings.EqualFold(strings.TrimSpace(requested), "landscape") {
		return "landscape"
	}
	return "portrait"
}

// encodeFeedCursor codifica un cursor compuesto (trend_score, created_at, id) para paginación estable.
func encodeFeedCursor(score float64, createdAt time.Time, id uuid.UUID) string {
	raw := fmt.Sprintf("%.8f|%s|%s", score, createdAt.UTC().Format(time.RFC3339Nano), id.String())
	return base64.RawURLEncoding.EncodeToString([]byte(raw))
}

func decodeFeedCursor(cursor string) (score float64, createdAt time.Time, id uuid.UUID, isComposite bool, ok bool) {
	trimmed := strings.TrimSpace(cursor)
	if trimmed == "" {
		return 0, time.Time{}, uuid.Nil, false, false
	}
	if decoded, err := base64.RawURLEncoding.DecodeString(trimmed); err == nil {
		parts := strings.Split(string(decoded), "|")
		if len(parts) == 3 {
			s, errS := strconv.ParseFloat(parts[0], 64)
			t, errT := time.Parse(time.RFC3339Nano, parts[1])
			uid, errU := uuid.Parse(parts[2])
			if errS == nil && errT == nil && errU == nil {
				return s, t, uid, true, true
			}
		}
	}
	// Retrocompatibilidad con cursor antiguo de timestamp simple
	if t, err := time.Parse(time.RFC3339Nano, trimmed); err == nil {
		return 0, t, uuid.Nil, false, true
	}
	return 0, time.Time{}, uuid.Nil, false, false
}

func hashClientIP(r *http.Request) string {
	ip := ""
	if xff := strings.TrimSpace(r.Header.Get("X-Forwarded-For")); xff != "" {
		if idx := strings.Index(xff, ","); idx != -1 {
			ip = strings.TrimSpace(xff[:idx])
		} else {
			ip = xff
		}
	} else if xri := strings.TrimSpace(r.Header.Get("X-Real-IP")); xri != "" {
		ip = xri
	} else if host, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
		ip = host
	} else {
		ip = r.RemoteAddr
	}
	if ip == "" {
		return ""
	}
	salt := config.GetEnv("JWT_SECRET", "drafting-ip-salt")
	sum := sha256.Sum256([]byte(salt + ":" + ip))
	return hex.EncodeToString(sum[:])
}

func cleanupReelStorageFiles(reel *models.Reel) {
	if storage.Instance == nil || reel == nil {
		return
	}
	videoKey := strings.TrimSpace(reel.VideoKey)
	thumbKey := strings.TrimSpace(reel.ThumbnailURL)
	go func() {
		if videoKey != "" {
			if err := storage.Instance.DeleteObject(videoKey); err != nil {
				log.Printf("[Reels] Error eliminando video %s de storage: %v", videoKey, err)
			}
		}
		if thumbKey != "" && !strings.HasPrefix(strings.ToLower(thumbKey), "http") {
			_ = storage.Instance.DeleteObject(thumbKey)
		}
	}()
}

// Helper para parsear usuario autenticado opcional (para endpoints públicos que muestran likes/saves si hay token)
func getOptionalUser(r *http.Request) *models.User {
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if ok && user != nil {
		return user
	}
	return nil
}

func isReelAdmin(user *models.User) bool {
	return user != nil && strings.EqualFold(strings.TrimSpace(user.Email), AuthorizedAdminEmail)
}

// resolveReelMediaURLs normaliza las URLs de video usando MEDIA_PUBLIC_URL si existe video_key (portabilidad Bare Metal/S3)
func resolveReelMediaURLs(reel *models.Reel) {
	if storage.Instance == nil {
		return
	}
	if strings.TrimSpace(reel.VideoKey) != "" {
		reel.VideoURL = storage.Instance.PublicURLForKey(reel.VideoKey)
	}
	if strings.TrimSpace(reel.ThumbnailURL) != "" && !strings.HasPrefix(strings.ToLower(reel.ThumbnailURL), "http") {
		reel.ThumbnailURL = storage.Instance.PublicURLForKey(reel.ThumbnailURL)
	}
}

func countUserReelsTodayUTC(userID uuid.UUID) (int64, error) {
	nowUTC := time.Now().UTC()
	startOfDay := time.Date(nowUTC.Year(), nowUTC.Month(), nowUTC.Day(), 0, 0, 0, 0, time.UTC)
	var count int64
	err := database.DB.Model(&models.Reel{}).
		Where("creator_id = ? AND created_at >= ?", userID, startOfDay).
		Count(&count).Error
	return count, err
}

// StartReelsTrendWorker recalcula trend_score en lote cada 5 minutos en 1 sola consulta SQL.
// Evita lanzar miles de goroutines/queries por vista al escalar a millones de usuarios.
func StartReelsTrendWorker() {
	StartReelsTrendWorkerWithContext(context.Background())
}

// StartReelsTrendWorkerWithContext ejecuta el worker de tendencias respetando la cancelación del contexto al apagar.
func StartReelsTrendWorkerWithContext(ctx context.Context) {
	go func() {
		ticker := time.NewTicker(5 * time.Minute)
		defer ticker.Stop()

		recalc := func() {
			if database.DB == nil {
				return
			}
			// Fórmula de tendencia: pondera likes (x3), vistas verificadas (x2), vistas totales (x1) + prioridad a Reels con Boost activo
			sql := `
				UPDATE reels
				SET trend_score = (
					(COALESCE(likes_count, 0) * 3.0 + COALESCE(verified_views_count, 0) * 2.0 + COALESCE(views_count, 0) + 10.0)
					/ POWER(GREATEST(EXTRACT(EPOCH FROM (NOW() - created_at)) / 3600.0, 0.0) + 2.0, 1.4)
				) + CASE WHEN boosted_until IS NOT NULL AND boosted_until > NOW() THEN 10000.0 ELSE 0.0 END
				WHERE active = TRUE
				  AND deleted_at IS NULL
				  AND created_at >= NOW() - INTERVAL '30 days'
			`
			if err := database.DB.Exec(sql).Error; err != nil {
				log.Printf("[ReelsTrendWorker] Error recalculando trend_score: %v", err)
			} else {
				invalidateReelsFeedCache()
			}
		}

		// Primera ejecución al arrancar (con pequeño retraso cancelable para no competir con el boot)
		bootTimer := time.NewTimer(10 * time.Second)
		select {
		case <-ctx.Done():
			bootTimer.Stop()
			return
		case <-bootTimer.C:
			recalc()
		}

		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				recalc()
			}
		}
	}()
}

// GetReelsFeed entrega un feed dinámico estilo TikTok:
// 1) Prioriza estrictamente videos NO vistos por el usuario (mezclando tendencia, frescura, afinidad y semilla de sesión).
// 2) Solo si el usuario ya agotó todo el catálogo nuevo, recicla videos ya vistos en orden barajado por sesión.
func GetReelsFeed(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")

	lang := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("lang")))
	category := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("category")))
	gameMode := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("game_mode")))
	cursorStr := strings.TrimSpace(r.URL.Query().Get("cursor"))
	limitStr := r.URL.Query().Get("limit")
	rawSeed := r.URL.Query().Get("seed")
	excludeIDs := parseFeedExcludeIDs(r.URL.Query().Get("exclude_ids"))

	limit := 10
	if l, err := strconv.Atoi(limitStr); err == nil && l > 0 && l <= 30 {
		limit = l
	}

	currentUser := getOptionalUser(r)
	blockedIDs := getBlockedUserIDsForViewer(currentUser)
	seed := resolveFeedSeed(rawSeed, currentUser)
	nowUTC := time.Now().UTC()

	// Retrocompatibilidad para versiones antiguas de la app que paginan solo con cursor y sin exclude_ids
	if cursorStr != "" && len(excludeIDs) == 0 && rawSeed == "" {
		query := buildBaseReelsFeedQuery(lang, category, gameMode, blockedIDs, nil)
		if currentUser != nil {
			query = query.Where("NOT EXISTS (SELECT 1 FROM reel_views rv WHERE rv.reel_id = reels.id AND rv.user_id = ?)", currentUser.ID)
		}
		if cScore, cTime, cID, isComp, ok := decodeFeedCursor(cursorStr); ok {
			if isComp {
				query = query.Where(
					"(trend_score < ?) OR (trend_score = ? AND created_at < ?) OR (trend_score = ? AND created_at = ? AND id < ?)",
					cScore, cScore, cTime, cScore, cTime, cID,
				)
			} else {
				query = query.Where("created_at < ?", cTime)
			}
		}
		var legacyReels []models.Reel
		if err := query.Order("trend_score DESC, created_at DESC, id DESC").Limit(limit).Find(&legacyReels).Error; err != nil {
			http.Error(w, `{"error":"Error al consultar el feed de reels"}`, http.StatusInternalServerError)
			return
		}
		enrichReelsFeedMetadata(legacyReels, currentUser, nowUTC)
		nextCursor := ""
		if len(legacyReels) == limit {
			last := legacyReels[len(legacyReels)-1]
			nextCursor = encodeFeedCursor(last.TrendScore, last.CreatedAt, last.ID)
		}
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"reels":          legacyReels,
			"next_cursor":    nextCursor,
			"count":          len(legacyReels),
			"feed_exhausted": false,
			"seed":           seed,
		})
		return
	}

	// 1. Buscar pool diverso de videos NO vistos (tendencias + recientes + boost activos)
	unseenCandidates, err := fetchDynamicUnseenCandidates(lang, category, gameMode, blockedIDs, excludeIDs, currentUser, limit, nowUTC)
	if err != nil {
		http.Error(w, `{"error":"Error al consultar el feed de reels"}`, http.StatusInternalServerError)
		return
	}

	var reels []models.Reel
	var nextCursor string
	feedExhausted := false

	if len(unseenCandidates) > 0 {
		var affinity *userFeedAffinity
		if currentUser != nil {
			affinity = loadUserFeedAffinity(currentUser.ID)
		}
		reels = rankAndSelectUnseenReels(unseenCandidates, affinity, seed, limit, nowUTC)

		if len(reels) > 0 {
			hasMoreUnseen := len(unseenCandidates) > len(reels)
			// Si quedan más videos no vistos, o si esta página tuvo menos de `limit` (ej. catálogo pequeño
			// donde el usuario podría querer hacer scroll al fallback de ya vistos), entregamos cursor.
			if hasMoreUnseen || (currentUser != nil && len(reels) < limit) {
				last := reels[len(reels)-1]
				nextCursor = encodeFeedCursor(last.TrendScore, last.CreatedAt, last.ID)
			}
		}
	} else {
		// 2. Fallback: SOLO cuando no queda ningún video nuevo sin ver, reciclar videos ya vistos barajados por sesión
		feedExhausted = true
		seenCandidates, errSeen := fetchSeenFallbackCandidates(lang, category, gameMode, blockedIDs, excludeIDs, limit)
		if errSeen != nil {
			http.Error(w, `{"error":"Error al consultar el feed de reels"}`, http.StatusInternalServerError)
			return
		}
		reels = shuffleSeenFallbackReels(seenCandidates, seed, limit)
		if len(reels) > 0 && len(seenCandidates) > len(reels) {
			last := reels[len(reels)-1]
			nextCursor = encodeFeedCursor(last.TrendScore, last.CreatedAt, last.ID)
		}
	}

	enrichReelsFeedMetadata(reels, currentUser, nowUTC)

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"reels":          reels,
		"next_cursor":    nextCursor,
		"count":          len(reels),
		"feed_exhausted": feedExhausted,
		"seed":           seed,
	})
}

// GetReelByID obtiene el detalle de un reel específico
func GetReelByID(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	idStr := chi.URLParam(r, "id")
	reelID, err := uuid.Parse(idStr)
	if err != nil {
		http.Error(w, `{"error":"ID de reel inválido"}`, http.StatusBadRequest)
		return
	}

	var reel models.Reel
	if err := database.DB.Preload("Creator").First(&reel, "id = ? AND active = ?", reelID, true).Error; err != nil {
		http.Error(w, `{"error":"Reel no encontrado"}`, http.StatusNotFound)
		return
	}

	resolveReelMediaURLs(&reel)

	var followersCount int64
	database.DB.Model(&models.UserFollow{}).Where("following_id = ?", reel.CreatorID).Count(&followersCount)
	reel.CreatorFollowersCount = followersCount

	currentUser := getOptionalUser(r)
	if currentUser != nil {
		var likeCount int64
		database.DB.Model(&models.ReelLike{}).Where("reel_id = ? AND user_id = ?", reel.ID, currentUser.ID).Count(&likeCount)
		reel.HasLiked = likeCount > 0

		var saveCount int64
		database.DB.Model(&models.ReelSave{}).Where("reel_id = ? AND user_id = ?", reel.ID, currentUser.ID).Count(&saveCount)
		reel.HasSaved = saveCount > 0

		var followCount int64
		database.DB.Model(&models.UserFollow{}).Where("follower_id = ? AND following_id = ?", currentUser.ID, reel.CreatorID).Count(&followCount)
		reel.IsFollowing = followCount > 0
	}
	reel.CreatorUsername = reel.Creator.Username
	reel.CreatorAvatar = reel.Creator.ProfilePic
	reel.CreatorIsPro = reel.Creator.HasActivePass(time.Now().UTC())
	if reel.Orientation == "" {
		reel.Orientation = detectVideoOrientation(reel.Width, reel.Height, "")
	}

	_ = json.NewEncoder(w).Encode(reel)
}

// PresignUploadRequest solicita una URL prefirmada para subir directo a Cloudflare R2 / S3 sin pasar por RAM del servidor
