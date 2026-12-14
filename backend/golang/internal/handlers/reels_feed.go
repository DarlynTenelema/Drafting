package handlers

import (
	"crypto/sha256"
	"encoding/binary"
	"fmt"
	"math"
	"sort"
	"strings"
	"time"

	"backend/internal/database"
	"backend/internal/models"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

const (
	MaxFeedExcludeIDs = 200
)

// userFeedAffinity almacena señales ligeras de interés del usuario para personalizar el feed de Brief.
type userFeedAffinity struct {
	FollowedCreators map[uuid.UUID]bool
	Categories       map[string]int
	GameModes        map[string]int
	Champions        map[string]int
}

func newUserFeedAffinity() *userFeedAffinity {
	return &userFeedAffinity{
		FollowedCreators: make(map[uuid.UUID]bool),
		Categories:       make(map[string]int),
		GameModes:        make(map[string]int),
		Champions:        make(map[string]int),
	}
}

// parseFeedExcludeIDs parsea una lista separada por comas de UUIDs ya mostrados en la sesión actual.
func parseFeedExcludeIDs(raw string) []uuid.UUID {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return nil
	}
	parts := strings.Split(trimmed, ",")
	seen := make(map[uuid.UUID]struct{}, len(parts))
	out := make([]uuid.UUID, 0, len(parts))
	for _, p := range parts {
		if len(out) >= MaxFeedExcludeIDs {
			break
		}
		id, err := uuid.Parse(strings.TrimSpace(p))
		if err != nil || id == uuid.Nil {
			continue
		}
		if _, dup := seen[id]; dup {
			continue
		}
		seen[id] = struct{}{}
		out = append(out, id)
	}
	return out
}

// resolveFeedSeed garantiza una semilla por sesión para que cada entrada al feed tenga orden fresco.
func resolveFeedSeed(rawSeed string, user *models.User) string {
	cleaned := strings.TrimSpace(rawSeed)
	if cleaned != "" {
		if len(cleaned) > 64 {
			cleaned = cleaned[:64]
		}
		return cleaned
	}
	userPart := "anon"
	if user != nil {
		userPart = user.ID.String()
	}
	return fmt.Sprintf("%s-%d", userPart, time.Now().UTC().UnixNano())
}

// deterministicUnitFloat devuelve un valor pseudoaleatorio uniforme en [0, 1) estable para (seed, id).
func deterministicUnitFloat(seed string, id uuid.UUID) float64 {
	sum := sha256.Sum256([]byte(seed + ":" + id.String()))
	u := binary.BigEndian.Uint64(sum[:8])
	return float64(u) / float64(math.MaxUint64)
}

// isReelCurrentlyBoosted indica si el reel tiene un boost activo en el instante indicado.
func isReelCurrentlyBoosted(reel models.Reel, now time.Time) bool {
	return reel.BoostedUntil != nil && now.UTC().Before(reel.BoostedUntil.UTC())
}

// computeDynamicReelScore calcula un puntaje dinámico por sesión combinando tendencia, frescura,
// afinidad del usuario y exploración aleatoria (jitter).
func computeDynamicReelScore(reel models.Reel, affinity *userFeedAffinity, seed string, now time.Time) float64 {
	// Retirar el bono plano de +10,000 de boost para que el boost se inyecte en ranuras controladas
	// en lugar de quedar clavado en #1 eternamente.
	baseTrend := reel.TrendScore
	if baseTrend >= 9000.0 {
		baseTrend -= 10000.0
	}
	if baseTrend < 0 {
		baseTrend = 0
	}
	trendComponent := math.Log1p(baseTrend) * 2.4

	// Frescura con decaimiento suave: prioriza videos nuevos/de ayer sin enterrar buen contenido de LoL/WR.
	ageHours := now.UTC().Sub(reel.CreatedAt.UTC()).Hours()
	if ageHours < 0 {
		ageHours = 0
	}
	freshnessComponent := 3.6 / math.Pow(1.0+ageHours/24.0, 0.72)

	// Afinidad personalizada ligera (seguidos, categoría, modo de juego y campeón).
	affinityComponent := 0.0
	if affinity != nil {
		if affinity.FollowedCreators[reel.CreatorID] {
			affinityComponent += 3.5
		}
		if cat := strings.ToLower(strings.TrimSpace(reel.Category)); cat != "" {
			if weight := affinity.Categories[cat]; weight > 0 {
				affinityComponent += math.Min(2.2, 0.75*float64(weight))
			}
		}
		if mode := strings.ToLower(strings.TrimSpace(reel.GameMode)); mode != "" {
			if weight := affinity.GameModes[mode]; weight > 0 {
				affinityComponent += math.Min(1.4, 0.5*float64(weight))
			}
		}
		if champ := strings.ToLower(strings.TrimSpace(reel.ChampionName)); champ != "" {
			if weight := affinity.Champions[champ]; weight > 0 {
				affinityComponent += math.Min(2.4, 0.8*float64(weight))
			}
		}
	}

	// Factor de exploración por sesión: garantiza variedad real entre usuarios y entre aperturas.
	jitter := deterministicUnitFloat(seed, reel.ID) * 4.2

	return trendComponent + freshnessComponent + affinityComponent + jitter
}

// applyCreatorDiversity evita mostrar dos videos seguidos del mismo creador cuando hay otros disponibles.
func applyCreatorDiversity(ordered []models.Reel, limit int) []models.Reel {
	if len(ordered) == 0 || limit <= 0 {
		return nil
	}
	remaining := make([]models.Reel, len(ordered))
	copy(remaining, ordered)

	result := make([]models.Reel, 0, minInt(limit, len(remaining)))
	var lastCreator uuid.UUID

	for len(result) < limit && len(remaining) > 0 {
		pickedIdx := 0
		if lastCreator != uuid.Nil {
			for i, candidate := range remaining {
				if candidate.CreatorID != lastCreator {
					pickedIdx = i
					break
				}
			}
		}
		chosen := remaining[pickedIdx]
		result = append(result, chosen)
		lastCreator = chosen.CreatorID
		remaining = append(remaining[:pickedIdx], remaining[pickedIdx+1:]...)
	}
	return result
}

// rankAndSelectUnseenReels ordena candidatos NO vistos con puntuación dinámica, diversidad de creadores
// e inyección controlada de máximo 1 video con Boost activo en una posición natural del feed.
func rankAndSelectUnseenReels(candidates []models.Reel, affinity *userFeedAffinity, seed string, limit int, now time.Time) []models.Reel {
	if len(candidates) == 0 || limit <= 0 {
		return nil
	}

	type scoredReel struct {
		reel  models.Reel
		score float64
	}

	organic := make([]scoredReel, 0, len(candidates))
	boosted := make([]scoredReel, 0, 4)

	for _, r := range candidates {
		sc := computeDynamicReelScore(r, affinity, seed, now)
		if isReelCurrentlyBoosted(r, now) {
			boosted = append(boosted, scoredReel{reel: r, score: sc})
		} else {
			organic = append(organic, scoredReel{reel: r, score: sc})
		}
	}

	sort.Slice(organic, func(i, j int) bool {
		if organic[i].score != organic[j].score {
			return organic[i].score > organic[j].score
		}
		return organic[i].reel.CreatedAt.After(organic[j].reel.CreatedAt)
	})
	sort.Slice(boosted, func(i, j int) bool {
		if boosted[i].score != boosted[j].score {
			return boosted[i].score > boosted[j].score
		}
		return boosted[i].reel.CreatedAt.After(boosted[j].reel.CreatedAt)
	})

	organicReels := make([]models.Reel, len(organic))
	for i, item := range organic {
		organicReels[i] = item.reel
	}

	// Reservar 1 ranura para un video con Boost activo (si existe y hay espacio)
	hasBoostToInject := len(boosted) > 0
	organicTarget := limit
	if hasBoostToInject && limit > 1 {
		organicTarget = limit - 1
	} else if hasBoostToInject && len(organicReels) == 0 {
		organicTarget = 0
	}

	selected := applyCreatorDiversity(organicReels, organicTarget)

	if hasBoostToInject {
		topBoost := boosted[0].reel
		if len(selected) == 0 {
			selected = append(selected, topBoost)
		} else {
			// Insertar en posición 1 (2º video) o 2 (3º video) según la semilla de sesión
			insertAt := 1
			if len(selected) >= 3 && deterministicUnitFloat(seed+":boost-slot", topBoost.ID) >= 0.5 {
				insertAt = 2
			}
			if insertAt > len(selected) {
				insertAt = len(selected)
			}
			selected = append(selected, models.Reel{})
			copy(selected[insertAt+1:], selected[insertAt:])
			selected[insertAt] = topBoost
		}
	}

	// Si aún sobran ranuras y hay más videos con boost, completarlos para no desperdiciar catálogo no visto
	if len(selected) < limit && len(boosted) > 1 {
		for _, extra := range boosted[1:] {
			if len(selected) >= limit {
				break
			}
			selected = append(selected, extra.reel)
		}
	}

	return selected
}

// shuffleSeenFallbackReels reordena aleatoriamente (por sesión) videos ya vistos cuando el usuario
// agotó todo el catálogo nuevo, evitando que siempre vea el mismo orden repetitivo.
func shuffleSeenFallbackReels(candidates []models.Reel, seed string, limit int) []models.Reel {
	if len(candidates) == 0 || limit <= 0 {
		return nil
	}
	type weighted struct {
		reel models.Reel
		key  float64
	}
	items := make([]weighted, len(candidates))
	for i, r := range candidates {
		items[i] = weighted{
			reel: r,
			key:  deterministicUnitFloat(seed+":seen-fallback", r.ID),
		}
	}
	sort.Slice(items, func(i, j int) bool {
		if items[i].key != items[j].key {
			return items[i].key > items[j].key
		}
		return items[i].reel.ID.String() > items[j].reel.ID.String()
	})

	shuffled := make([]models.Reel, len(items))
	for i, it := range items {
		shuffled[i] = it.reel
	}
	return applyCreatorDiversity(shuffled, limit)
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}

// loadUserFeedAffinity consulta en pocas queries indexadas los creadores seguidos y preferencias
// recientes (likes y guardados) del usuario actual.
func loadUserFeedAffinity(userID uuid.UUID) *userFeedAffinity {
	if database.DB == nil || userID == uuid.Nil {
		return nil
	}
	aff := newUserFeedAffinity()

	var followedIDs []uuid.UUID
	database.DB.Model(&models.UserFollow{}).
		Where("follower_id = ?", userID).
		Limit(200).
		Pluck("following_id", &followedIDs)
	for _, cid := range followedIDs {
		aff.FollowedCreators[cid] = true
	}

	type prefRow struct {
		Category     string
		GameMode     string
		ChampionName string
	}

	var likedPrefs []prefRow
	database.DB.Table("reel_likes rl").
		Select("r.category, r.game_mode, r.champion_name").
		Joins("JOIN reels r ON r.id = rl.reel_id").
		Where("rl.user_id = ? AND r.deleted_at IS NULL", userID).
		Order("rl.created_at DESC").
		Limit(30).
		Scan(&likedPrefs)
	for _, p := range likedPrefs {
		if c := strings.ToLower(strings.TrimSpace(p.Category)); c != "" {
			aff.Categories[c]++
		}
		if m := strings.ToLower(strings.TrimSpace(p.GameMode)); m != "" {
			aff.GameModes[m]++
		}
		if ch := strings.ToLower(strings.TrimSpace(p.ChampionName)); ch != "" {
			aff.Champions[ch]++
		}
	}

	var savedPrefs []prefRow
	database.DB.Table("reel_saves rs").
		Select("r.category, r.game_mode, r.champion_name").
		Joins("JOIN reels r ON r.id = rs.reel_id").
		Where("rs.user_id = ? AND r.deleted_at IS NULL", userID).
		Order("rs.created_at DESC").
		Limit(20).
		Scan(&savedPrefs)
	for _, p := range savedPrefs {
		if c := strings.ToLower(strings.TrimSpace(p.Category)); c != "" {
			aff.Categories[c] += 2 // Guardar indica mayor afinidad que un like
		}
		if m := strings.ToLower(strings.TrimSpace(p.GameMode)); m != "" {
			aff.GameModes[m]++
		}
		if ch := strings.ToLower(strings.TrimSpace(p.ChampionName)); ch != "" {
			aff.Champions[ch] += 2
		}
	}

	return aff
}

// buildBaseReelsFeedQuery aplica los filtros comunes del feed (activos, idioma, categoría, modo, bloqueados y excluidos).
func buildBaseReelsFeedQuery(lang, category, gameMode string, blockedIDs, excludeIDs []uuid.UUID) *gorm.DB {
	query := database.DB.Model(&models.Reel{}).
		Where("active = ?", true).
		Preload("Creator")

	if len(blockedIDs) > 0 {
		query = query.Where("creator_id NOT IN ?", blockedIDs)
	}
	if len(excludeIDs) > 0 {
		query = query.Where("id NOT IN ?", excludeIDs)
	}
	if lang != "" && lang != "all" {
		query = query.Where("language = ? OR language = 'universal'", lang)
	}
	if category != "" && category != "todos" && category != "all" {
		query = query.Where("LOWER(category) = ?", category)
	}
	if gameMode != "" && gameMode != "todos" && gameMode != "all" {
		query = query.Where("LOWER(game_mode) = ?", gameMode)
	}
	return query
}

// fetchDynamicUnseenCandidates reúne un pool diverso de videos NO vistos (tendencias + recientes + boost).
func fetchDynamicUnseenCandidates(
	lang, category, gameMode string,
	blockedIDs, excludeIDs []uuid.UUID,
	currentUser *models.User,
	limit int,
	now time.Time,
) ([]models.Reel, error) {
	applyUnseenFilter := func(q *gorm.DB) *gorm.DB {
		if currentUser != nil {
			q = q.Where("NOT EXISTS (SELECT 1 FROM reel_views rv WHERE rv.reel_id = reels.id AND rv.user_id = ?)", currentUser.ID)
		}
		return q
	}

	trendPoolSize := limit * 4
	if trendPoolSize < 40 {
		trendPoolSize = 40
	}
	recentPoolSize := limit * 3
	if recentPoolSize < 30 {
		recentPoolSize = 30
	}

	var trendReels []models.Reel
	if err := applyUnseenFilter(buildBaseReelsFeedQuery(lang, category, gameMode, blockedIDs, excludeIDs)).
		Order("trend_score DESC, created_at DESC, id DESC").
		Limit(trendPoolSize).
		Find(&trendReels).Error; err != nil {
		return nil, err
	}

	var recentReels []models.Reel
	if err := applyUnseenFilter(buildBaseReelsFeedQuery(lang, category, gameMode, blockedIDs, excludeIDs)).
		Order("created_at DESC, id DESC").
		Limit(recentPoolSize).
		Find(&recentReels).Error; err != nil {
		return nil, err
	}

	var boostedReels []models.Reel
	_ = applyUnseenFilter(buildBaseReelsFeedQuery(lang, category, gameMode, blockedIDs, excludeIDs)).
		Where("boosted_until IS NOT NULL AND boosted_until > ?", now.UTC()).
		Order("boosted_until DESC").
		Limit(5).
		Find(&boostedReels).Error

	dedup := make(map[uuid.UUID]models.Reel, len(trendReels)+len(recentReels)+len(boostedReels))
	candidates := make([]models.Reel, 0, len(trendReels)+len(recentReels)+len(boostedReels))
	appendUnique := func(list []models.Reel) {
		for _, r := range list {
			if _, ok := dedup[r.ID]; !ok {
				dedup[r.ID] = r
				candidates = append(candidates, r)
			}
		}
	}
	appendUnique(trendReels)
	appendUnique(recentReels)
	appendUnique(boostedReels)

	return candidates, nil
}

// fetchSeenFallbackCandidates trae videos ya vistos cuando el usuario agotó todo el catálogo nuevo.
func fetchSeenFallbackCandidates(
	lang, category, gameMode string,
	blockedIDs, excludeIDs []uuid.UUID,
	limit int,
) ([]models.Reel, error) {
	poolSize := limit * 5
	if poolSize < 50 {
		poolSize = 50
	}
	var seenReels []models.Reel
	err := buildBaseReelsFeedQuery(lang, category, gameMode, blockedIDs, excludeIDs).
		Order("created_at DESC, id DESC").
		Limit(poolSize).
		Find(&seenReels).Error
	return seenReels, err
}

// enrichReelsFeedMetadata completa URLs públicas, seguidores del creador y banderas por usuario.
func enrichReelsFeedMetadata(reels []models.Reel, currentUser *models.User, nowUTC time.Time) {
	if len(reels) == 0 {
		return
	}

	creatorIDSet := make(map[uuid.UUID]struct{}, len(reels))
	creatorIDs := make([]uuid.UUID, 0, len(reels))
	reelIDs := make([]uuid.UUID, len(reels))

	for i, reel := range reels {
		reelIDs[i] = reel.ID
		if _, exists := creatorIDSet[reel.CreatorID]; !exists {
			creatorIDSet[reel.CreatorID] = struct{}{}
			creatorIDs = append(creatorIDs, reel.CreatorID)
		}
	}

	type followAgg struct {
		FollowingID uuid.UUID
		Cnt         int64
	}
	var followCounts []followAgg
	database.DB.Model(&models.UserFollow{}).
		Select("following_id, COUNT(*) as cnt").
		Where("following_id IN ?", creatorIDs).
		Group("following_id").
		Scan(&followCounts)
	followersMap := make(map[uuid.UUID]int64, len(followCounts))
	for _, fc := range followCounts {
		followersMap[fc.FollowingID] = fc.Cnt
	}

	weeklyRanks := getWeeklyTopCreatorRanks()

	for i := range reels {
		resolveReelMediaURLs(&reels[i])
		reels[i].IsBoosted = reels[i].BoostedUntil != nil && nowUTC.Before(reels[i].BoostedUntil.UTC())
		reels[i].CreatorUsername = reels[i].Creator.Username
		reels[i].CreatorAvatar = reels[i].Creator.ProfilePic
		reels[i].CreatorIsPro = reels[i].Creator.HasActivePass(nowUTC)
		reels[i].CreatorWeeklyRank = weeklyRanks[reels[i].CreatorID]
		reels[i].CreatorFollowersCount = followersMap[reels[i].CreatorID]
		if reels[i].Orientation == "" {
			reels[i].Orientation = detectVideoOrientation(reels[i].Width, reels[i].Height, "")
		}
		setCachedReelMeta(reels[i].ID, reels[i].CreatorID, reels[i].DurationSeconds)
	}

	if currentUser != nil {
		likedMap := make(map[uuid.UUID]bool)
		savedMap := make(map[uuid.UUID]bool)
		followingMap := make(map[uuid.UUID]bool)
		myRatingMap := make(map[uuid.UUID]int)

		var myRatings []models.ReelRating
		database.DB.Model(&models.ReelRating{}).
			Select("reel_id, score").
			Where("user_id = ? AND reel_id IN ?", currentUser.ID, reelIDs).
			Find(&myRatings)
		for _, mr := range myRatings {
			myRatingMap[mr.ReelID] = mr.Score
		}

		var likedIDs []uuid.UUID
		database.DB.Model(&models.ReelLike{}).
			Where("user_id = ? AND reel_id IN ?", currentUser.ID, reelIDs).
			Pluck("reel_id", &likedIDs)
		for _, id := range likedIDs {
			likedMap[id] = true
		}

		var savedIDs []uuid.UUID
		database.DB.Model(&models.ReelSave{}).
			Where("user_id = ? AND reel_id IN ?", currentUser.ID, reelIDs).
			Pluck("reel_id", &savedIDs)
		for _, id := range savedIDs {
			savedMap[id] = true
		}

		var followedCreatorIDs []uuid.UUID
		database.DB.Model(&models.UserFollow{}).
			Where("follower_id = ? AND following_id IN ?", currentUser.ID, creatorIDs).
			Pluck("following_id", &followedCreatorIDs)
		for _, cid := range followedCreatorIDs {
			followingMap[cid] = true
		}

		for i := range reels {
			reels[i].HasLiked = likedMap[reels[i].ID]
			reels[i].HasSaved = savedMap[reels[i].ID]
			reels[i].IsFollowing = followingMap[reels[i].CreatorID]
			reels[i].MyRating = myRatingMap[reels[i].ID]
		}
	}
}
