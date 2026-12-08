package handlers

import (
	"fmt"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"backend/internal/database"
	"backend/internal/gemini"
	"backend/internal/models"
	"backend/internal/moderation"
	"backend/internal/notifications"
	"backend/internal/voice"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

const (
	voiceMaxParticipants = 5
	voiceMaxMatchQuery   = 10
)

// syncUserPointsAndReputation aplica la recuperación diaria (+2/día hasta Azul 80),
// sincroniza `voice_card_color` y devuelve el resumen completo de reputación 0–100.
func syncUserPointsAndReputation(db *gorm.DB, userID uuid.UUID) (voice.ReputationSummary, error) {
	now := time.Now().UTC()
	var u models.User
	if err := db.Select("id, voice_points, voice_points_last_recovery_at, voice_card_color").
		First(&u, "id = ?", userID).Error; err != nil {
		return voice.ReputationSummary{
			VoicePoints: voice.VoicePointsDefault,
			CardColor:   models.VoiceCardBlue,
		}, err
	}

	// Si el registro legacy tenía 0 sin historial ni strikes, inicializar en 80 (Azul estándar)
	points := u.VoicePoints
	if points == 0 && u.VoicePointsLastRecoveryAt == nil {
		points = voice.VoicePointsDefault
	}

	newPoints, recovered, shouldUpdateTs := voice.ApplyDailyRecovery(points, u.VoicePointsLastRecoveryAt, now)
	cardColor := voice.CardColorForPoints(newPoints)

	if newPoints != u.VoicePoints || cardColor != u.VoiceCardColor || shouldUpdateTs {
		updates := map[string]any{
			"voice_points":     newPoints,
			"voice_card_color": cardColor,
		}
		if shouldUpdateTs {
			updates["voice_points_last_recovery_at"] = now
		}
		_ = db.Model(&models.User{}).Where("id = ?", userID).Updates(updates).Error
	}

	var records []models.VoiceMatchReputation
	_ = db.Where("user_id = ?", userID).
		Order("created_at DESC").
		Limit(voice.ReputationWindowSize).
		Find(&records).Error

	return voice.BuildReputationSummary(newPoints, records, recovered), nil
}

// adjustUserVoicePoints suma o resta puntos (0–100) y actualiza el color de tarjeta sin banear jamás.
func adjustUserVoicePoints(db *gorm.DB, userID uuid.UUID, delta int) (int, string) {
	var u models.User
	if err := db.Select("id, voice_points, voice_points_last_recovery_at").First(&u, "id = ?", userID).Error; err != nil {
		return voice.VoicePointsDefault, models.VoiceCardBlue
	}
	base := u.VoicePoints
	if base == 0 && u.VoicePointsLastRecoveryAt == nil {
		base = voice.VoicePointsDefault
	}
	now := time.Now().UTC()
	base, _, recoveredTs := voice.ApplyDailyRecovery(base, u.VoicePointsLastRecoveryAt, now)
	next := voice.ClampVoicePoints(base + delta)
	color := voice.CardColorForPoints(next)
	updates := map[string]any{
		"voice_points":     next,
		"voice_card_color": color,
	}
	// Reiniciar el reloj de recuperación diaria cuando:
	// - Nunca tuvo timestamp
	// - Se aplicó recuperación diaria
	// - Acaba de bajar por debajo de 80 (evita recuperar meses acumulados de golpe)
	droppedBelowCap := base >= voice.VoicePointsRecoveryCap && next < voice.VoicePointsRecoveryCap
	if u.VoicePointsLastRecoveryAt == nil || recoveredTs || droppedBelowCap {
		updates["voice_points_last_recovery_at"] = now
	}
	_ = db.Model(&models.User{}).Where("id = ?", userID).Updates(updates).Error
	return next, color
}

// isUserVoiceMuted: el sistema de voz NUNCA banea ni silencia por reputación
// (únicamente bloquea si la cuenta completa fue baneada en Drafting).
func isUserVoiceMuted(u *models.User, _ time.Time) bool {
	if u == nil {
		return true
	}
	return u.Banned
}

// GetVoiceProfile devuelve el perfil Wild Rift y el estado de reputación (0–100) del usuario.
func GetVoiceProfile(w http.ResponseWriter, r *http.Request) {
	user, ok := requireUser(w, r)
	if !ok {
		return
	}
	db := database.GetDB()
	summary, _ := syncUserPointsAndReputation(db, user.ID)
	_, _, _, lkConfigured := voice.LiveKitConfig()
	now := time.Now().UTC()

	writeJSON(w, http.StatusOK, map[string]any{
		"user_id":            user.ID,
		"wr_nickname":        user.WRNickname,
		"wr_tag":             user.WRTag,
		"wr_alias":           user.WRAlias,
		"voice_opt_in":       user.VoiceOptIn,
		"voice_points":       summary.VoicePoints,
		"voice_card_color":   summary.CardColor,
		"voice_strikes":      user.VoiceStrikes,
		"voice_muted_until":  nil,
		"is_voice_muted":     isUserVoiceMuted(user, now),
		"is_online":          voice.Hub.IsOnline(user.ID),
		"livekit_configured": lkConfigured,
		"reputation":         summary,
	})
}

type updateVoiceProfileReq struct {
	WRNickname *string `json:"wr_nickname"`
	WRTag      *string `json:"wr_tag"`
	WRAlias    *string `json:"wr_alias"`
	VoiceOptIn *bool   `json:"voice_opt_in"`
	FCMToken   *string `json:"fcm_token"`
}

// UpdateVoiceProfile registra o actualiza el Nickname + #TAG de Wild Rift (y alias único opcional).
func UpdateVoiceProfile(w http.ResponseWriter, r *http.Request) {
	user, ok := requireUser(w, r)
	if !ok {
		return
	}
	var req updateVoiceProfileReq
	if err := decodeJSON(r, &req); err != nil {
		http.Error(w, "JSON inválido", http.StatusBadRequest)
		return
	}

	updates := map[string]any{}

	if req.WRNickname != nil {
		rawNick := voice.ExactWRName(*req.WRNickname)
		if len(rawNick) > 64 {
			http.Error(w, "El nickname de Wild Rift no puede superar 64 caracteres", http.StatusBadRequest)
			return
		}
		if rawNick != "" {
			if mod := moderation.CheckTextSafety(rawNick); mod.Blocked {
				http.Error(w, "El nickname contiene lenguaje no permitido", http.StatusBadRequest)
				return
			}
		}
		normNick := voice.NormalizeWRName(rawNick)
		updates["wr_nickname"] = rawNick
		updates["wr_nickname_norm"] = normNick
		user.WRNickname = rawNick
		user.WRNicknameNorm = normNick
	}

	if req.WRTag != nil {
		tag := voice.NormalizeWRTag(*req.WRTag)
		updates["wr_tag"] = tag
		user.WRTag = tag
	}

	if req.WRAlias != nil {
		rawAlias := strings.TrimSpace(*req.WRAlias)
		if len(rawAlias) > 40 {
			http.Error(w, "El alias único no puede superar 40 caracteres", http.StatusBadRequest)
			return
		}
		if rawAlias != "" {
			if mod := moderation.CheckTextSafety(rawAlias); mod.Blocked {
				http.Error(w, "El alias contiene lenguaje no permitido", http.StatusBadRequest)
				return
			}
			normAlias := voice.NormalizeWRName(rawAlias)
			var existing int64
			database.GetDB().Model(&models.User{}).
				Where("wr_alias_norm = ? AND id <> ?", normAlias, user.ID).
				Count(&existing)
			if existing > 0 {
				http.Error(w, "Ese alias único ya está en uso por otro jugador", http.StatusConflict)
				return
			}
			updates["wr_alias"] = rawAlias
			updates["wr_alias_norm"] = normAlias
			user.WRAlias = rawAlias
			user.WRAliasNorm = normAlias
		} else {
			updates["wr_alias"] = ""
			updates["wr_alias_norm"] = ""
			user.WRAlias = ""
			user.WRAliasNorm = ""
		}
	}

	if req.VoiceOptIn != nil {
		updates["voice_opt_in"] = *req.VoiceOptIn
		user.VoiceOptIn = *req.VoiceOptIn
	}

	if req.FCMToken != nil {
		tok := strings.TrimSpace(*req.FCMToken)
		if len(tok) <= 255 {
			updates["fcm_token"] = tok
		}
	}

	if len(updates) > 0 {
		if err := database.GetDB().Model(&models.User{}).Where("id = ?", user.ID).Updates(updates).Error; err != nil {
			http.Error(w, "Error actualizando perfil de voz", http.StatusInternalServerError)
			return
		}
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"ok":               true,
		"wr_nickname":      user.WRNickname,
		"wr_tag":           user.WRTag,
		"wr_alias":         user.WRAlias,
		"voice_opt_in":     user.VoiceOptIn,
		"voice_card_color": user.VoiceCardColor,
	})
}

type matchDraftPlayersReq struct {
	Players         []string                `json:"players"`
	Slots           []voice.DraftRosterSlot `json:"slots"`
	CropImageBase64 string                  `json:"crop_image_base64"`
	ImageMime       string                  `json:"image_mime"`
}

type matchedPlayerCard struct {
	UserID       uuid.UUID `json:"user_id"`
	WRNickname   string    `json:"wr_nickname"`
	WRTag        string    `json:"wr_tag"`
	WRAlias      string    `json:"wr_alias,omitempty"`
	ProfilePic   string    `json:"profile_pic"`
	CardColor    string    `json:"card_color"`
	VoicePoints  int       `json:"voice_points"`
	Champion     string    `json:"champion,omitempty"`
	Role         string    `json:"role,omitempty"`
	IsOnline     bool      `json:"is_online"`
	CanCall      bool      `json:"can_call"`
	MatchedQuery string    `json:"matched_query"`
}

// MatchDraftPlayers busca en la base de datos qué jugadores detectados en el draft (OCR o chat)
// están registrados en Drafting y disponibles para hablar por voz.
func MatchDraftPlayers(w http.ResponseWriter, r *http.Request) {
	user, ok := requireUser(w, r)
	if !ok {
		return
	}

	var req matchDraftPlayersReq
	if err := decodeJSON(r, &req); err != nil {
		http.Error(w, "JSON inválido", http.StatusBadRequest)
		return
	}
	if len(req.Players) == 0 {
		writeJSON(w, http.StatusOK, map[string]any{"matches": []matchedPlayerCard{}})
		return
	}
	if len(req.Players) > voiceMaxMatchQuery {
		req.Players = req.Players[:voiceMaxMatchQuery]
	}

	type parsedQuery struct {
		raw       string
		nickExact string
	}
	queries := make([]parsedQuery, 0, len(req.Players))
	exactKeys := make([]string, 0, len(req.Players))
	seenExact := map[string]bool{}

	for _, raw := range req.Players {
		nickExact := voice.ExactWRName(raw)
		if nickExact == "" {
			continue
		}
		queries = append(queries, parsedQuery{raw: raw, nickExact: nickExact})
		if !seenExact[nickExact] {
			seenExact[nickExact] = true
			exactKeys = append(exactKeys, nickExact)
		}
	}
	if len(exactKeys) == 0 {
		writeJSON(w, http.StatusOK, map[string]any{"matches": []matchedPlayerCard{}})
		return
	}

	db := database.GetDB()
	var candidates []models.User
	if err := db.Where(
		"(wr_nickname IN ? OR wr_alias IN ?) AND id <> ? AND banned = false AND voice_opt_in = true",
		exactKeys, exactKeys, user.ID,
	).Limit(25).Find(&candidates).Error; err != nil {
		http.Error(w, "Error consultando jugadores", http.StatusInternalServerError)
		return
	}

	// Filtrar bloqueos mutuos (user_blocks)
	blockedSet := map[uuid.UUID]bool{}
	if len(candidates) > 0 {
		candIDs := make([]uuid.UUID, 0, len(candidates))
		for _, c := range candidates {
			candIDs = append(candIDs, c.ID)
		}
		var blocks []models.UserBlock
		db.Where(
			"(blocker_id = ? AND blocked_id IN ?) OR (blocker_id IN ? AND blocked_id = ?)",
			user.ID, candIDs, candIDs, user.ID,
		).Find(&blocks)
		for _, b := range blocks {
			blockedSet[b.BlockerID] = true
			blockedSet[b.BlockedID] = true
		}
	}

	now := time.Now().UTC()
	matches := make([]matchedPlayerCard, 0, len(candidates))
	addedIDs := map[uuid.UUID]bool{}

	for _, q := range queries {
		for _, c := range candidates {
			if addedIDs[c.ID] || blockedSet[c.ID] {
				continue
			}
			// Coincidencia ESTRICTA (mayúsculas, minúsculas, números y símbolos exactos)
			matchedByNick := c.WRNickname != "" && c.WRNickname == q.nickExact
			matchedByAlias := c.WRAlias != "" && c.WRAlias == q.nickExact
			if !matchedByNick && !matchedByAlias {
				continue
			}

			pts := c.VoicePoints
			if pts == 0 && c.VoicePointsLastRecoveryAt == nil {
				pts = voice.VoicePointsDefault
			}
			cardColor := voice.CardColorForPoints(pts)
			addedIDs[c.ID] = true
			matches = append(matches, matchedPlayerCard{
				UserID:       c.ID,
				WRNickname:   c.WRNickname,
				WRTag:        c.WRTag,
				WRAlias:      c.WRAlias,
				ProfilePic:   c.ProfilePic,
				CardColor:    cardColor,
				VoicePoints:  pts,
				IsOnline:     voice.Hub.IsOnline(c.ID),
				CanCall:      !isUserVoiceMuted(&c, now),
				MatchedQuery: q.raw,
			})
		}
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"matches": matches,
		"count":   len(matches),
	})
}

// SyncDraftVoiceLobby implementa la sincronización mutua por captura de draft (hasta 5 jugadores):
// - Si otro compañero del mismo lobby ya capturó (coinciden >= 3 nombres del roster), une automáticamente
//   a este jugador a la misma sala LiveKit sin colisiones de nicknames repetidos.
// - Si es el primero en capturar, crea el lobby en espera y envía una notificación discreta (WS/FCM)
//   a los candidatos con esos nicknames para que tomen su captura y se sincronicen.
func SyncDraftVoiceLobby(w http.ResponseWriter, r *http.Request) {
	user, ok := requireUser(w, r)
	if !ok {
		return
	}
	now := time.Now().UTC()
	if isUserVoiceMuted(user, now) {
		http.Error(w, "Tu chat de voz está temporalmente suspendido por moderación", http.StatusForbidden)
		return
	}

	var req matchDraftPlayersReq
	if err := decodeJSON(r, &req); err != nil {
		http.Error(w, "JSON inválido", http.StatusBadRequest)
		return
	}

	// Si llega el recorte 1:1 de la columna izquierda, extraer los nicknames exactos con Gemini 2.5 Flash
	if len(req.Slots) == 0 && len(req.Players) == 0 && strings.TrimSpace(req.CropImageBase64) != "" {
		extracted, _, err := gemini.ExtractVoiceDraftRoster(r.Context(), req.CropImageBase64, req.ImageMime)
		if err != nil {
			http.Error(w, fmt.Sprintf("No se pudieron leer los nombres del draft: %v", err), http.StatusBadGateway)
			return
		}
		for _, s := range extracted {
			req.Slots = append(req.Slots, voice.DraftRosterSlot{
				Nickname: s.Nickname,
				Champion: s.Champion,
			})
		}
	}

	rosterSlots := voice.BuildExactRosterSlots(req.Slots, req.Players)
	if len(rosterSlots) < 2 {
		http.Error(w, "Se requieren al menos 2 nombres exactos del draft para sincronizar", http.StatusBadRequest)
		return
	}
	detectedNames := make([]string, 0, len(rosterSlots))
	for _, sl := range rosterSlots {
		detectedNames = append(detectedNames, sl.Nickname)
	}

	db := database.GetDB()
	userSummary, _ := syncUserPointsAndReputation(db, user.ID)
	displayName := user.WRNickname
	if displayName == "" {
		displayName = user.Username
	}
	userCard := userSummary.CardColor

	// 1. Verificar si ya existe un lobby activo con coincidencia >= 80% (nombres exactos)
	var reuseWaitingRoom *models.VoiceRoom
	if existing, overlap, matchRatio := voice.DraftSync.FindMatchingLobby(rosterSlots, now); existing != nil {
		var room models.VoiceRoom
		if err := db.First(&room, "id = ?", existing.RoomID).Error; err == nil && room.Status != models.VoiceRoomStatusClosed {
			// Si el propio Jugador A vuelve a capturar mientras sigue esperando solo,
			// NO hacer self-match ni marcar la sala como activa: reutilizar su lobby y re-notificar aliados.
			if voice.DraftSync.IsSoleMember(room.ID, user.ID) {
				reuseWaitingRoom = &room
				voice.DraftSync.RefreshWaitingLobby(room.ID, rosterSlots, now)
			} else {
				// Verificar que no haya bloqueo mutuo con el host
				var blockCount int64
				db.Model(&models.UserBlock{}).Where(
					"(blocker_id = ? AND blocked_id = ?) OR (blocker_id = ? AND blocked_id = ?)",
					user.ID, room.HostUserID, room.HostUserID, user.ID,
				).Count(&blockCount)

				if blockCount == 0 {
					// Unir (o actualizar) participante en la sala
					part := models.VoiceRoomParticipant{
						ID:        uuid.New(),
						RoomID:    room.ID,
						UserID:    user.ID,
						Status:    models.VoiceParticipantJoined,
						JoinedAt:  &now,
						CreatedAt: now,
						UpdatedAt: now,
					}
					db.Clauses(clause.OnConflict{
						Columns:   []clause.Column{{Name: "room_id"}, {Name: "user_id"}},
						DoUpdates: clause.AssignmentColumns([]string{"status", "joined_at", "updated_at"}),
					}).Create(&part)

					if room.Status == models.VoiceRoomStatusPending {
						db.Model(&room).Updates(map[string]any{
							"status":     models.VoiceRoomStatusActive,
							"started_at": &now,
							"updated_at": now,
						})
					}

					memberIDs, slotSnapshot := voice.DraftSync.AddMember(room.ID, user.ID, rosterSlots, now)
					lkToken, lkURL, lkConfigured, err := voice.GenerateLiveKitToken(room.LiveKitRoomName, user.ID.String(), displayName, 2*time.Hour)
					if err != nil {
						http.Error(w, "Error generando token de voz", http.StatusInternalServerError)
						return
					}

					mySlotInfo := slotSnapshot[user.WRNickname]

					// Notificar a los demás compañeros sincronizados con tarjeta completa (campeón, rol, color, puntos)
					others := make([]uuid.UUID, 0, len(memberIDs))
					for _, id := range memberIDs {
						if id != user.ID {
							others = append(others, id)
						}
					}
					voice.Hub.BroadcastToUsers(others, "voice_participant_joined", map[string]any{
						"room_id":      room.ID,
						"user_id":      user.ID,
						"wr_nickname":  displayName,
						"profile_pic":  user.ProfilePic,
						"card_color":   userCard,
						"voice_points": userSummary.VoicePoints,
						"champion":     mySlotInfo.Champion,
						"role":         mySlotInfo.Role,
						"synced":       true,
					})

					// Devolver tarjetas completas de los compañeros sincronizados (excluyendo al propio usuario)
					var peerUsers []models.User
					if len(others) > 0 {
						db.Where("id IN ?", others).Find(&peerUsers)
					}
					peers := make([]map[string]any, 0, len(peerUsers))
					for _, p := range peerUsers {
						if p.ID == user.ID {
							continue
						}
						pSum, _ := syncUserPointsAndReputation(db, p.ID)
						sInfo := slotSnapshot[p.WRNickname]
						pNick := p.WRNickname
						if pNick == "" {
							pNick = p.Username
						}
						if pNick == "" {
							pNick = "Aliado"
						}
						peers = append(peers, map[string]any{
							"user_id":      p.ID,
							"wr_nickname":  pNick,
							"card_color":   pSum.CardColor,
							"voice_points": pSum.VoicePoints,
							"champion":     sInfo.Champion,
							"role":         sInfo.Role,
							"profile_pic":  p.ProfilePic,
						})
					}

					writeJSON(w, http.StatusOK, map[string]any{
						"synced":             true,
						"waiting":            false,
						"matched_names":      overlap,
						"match_ratio":        matchRatio,
						"detected_players":   detectedNames,
						"room_id":            room.ID,
						"livekit_room_name":  room.LiveKitRoomName,
						"livekit_url":        lkURL,
						"livekit_token":      lkToken,
						"livekit_configured": lkConfigured,
						"participants":       peers,
					})
					return
				}
			}
		}
	}

	// 2. No había lobby previo (o Jugador A volvió a capturar mientras esperaba solo) ->
	//    Crear o reutilizar lobby en espera y buscar usuarios con nombre EXACTAMENTE igual.
	exactKeys := make([]string, 0, len(rosterSlots))
	slotByNick := make(map[string]voice.DraftRosterSlot, len(rosterSlots))
	for _, sl := range rosterSlots {
		exactKeys = append(exactKeys, sl.Nickname)
		slotByNick[sl.Nickname] = sl
	}

	var candidates []models.User
	db.Where(
		"(wr_nickname IN ? OR wr_alias IN ?) AND id <> ? AND banned = false AND voice_opt_in = true",
		exactKeys, exactKeys, user.ID,
	).Limit(20).Find(&candidates)

	blockedSet := map[uuid.UUID]bool{}
	if len(candidates) > 0 {
		candIDs := make([]uuid.UUID, 0, len(candidates))
		for _, c := range candidates {
			candIDs = append(candIDs, c.ID)
		}
		var blocks []models.UserBlock
		db.Where(
			"(blocker_id = ? AND blocked_id IN ?) OR (blocker_id IN ? AND blocked_id = ?)",
			user.ID, candIDs, candIDs, user.ID,
		).Find(&blocks)
		for _, b := range blocks {
			blockedSet[b.BlockerID] = true
			blockedSet[b.BlockedID] = true
		}
	}

	var room models.VoiceRoom
	if reuseWaitingRoom != nil {
		room = *reuseWaitingRoom
	} else {
		roomID := uuid.New()
		lkRoomName := fmt.Sprintf("wr_%s", strings.ReplaceAll(roomID.String(), "-", "")[:16])
		room = models.VoiceRoom{
			ID:              roomID,
			LiveKitRoomName: lkRoomName,
			HostUserID:      user.ID,
			Status:          models.VoiceRoomStatusPending,
			MaxParticipants: voiceMaxParticipants,
			CreatedAt:       now,
			UpdatedAt:       now,
		}
		if err := db.Create(&room).Error; err != nil {
			slog.Error("Error creando lobby de sincronización de voz", "user_id", user.ID, "error", err)
			http.Error(w, fmt.Sprintf("Error creando lobby de sincronización: %v", err), http.StatusInternalServerError)
			return
		}

		_ = db.Create(&models.VoiceRoomParticipant{
			ID:        uuid.New(),
			RoomID:    room.ID,
			UserID:    user.ID,
			Status:    models.VoiceParticipantJoined,
			JoinedAt:  &now,
			CreatedAt: now,
			UpdatedAt: now,
		}).Error

		voice.DraftSync.RegisterLobby(room.ID, room.LiveKitRoomName, user.ID, rosterSlots, now)
	}
	lkRoomName := room.LiveKitRoomName

	lkToken, lkURL, lkConfigured, err := voice.GenerateLiveKitToken(lkRoomName, user.ID.String(), displayName, 2*time.Hour)
	if err != nil {
		http.Error(w, "Error generando token de voz", http.StatusInternalServerError)
		return
	}

	hostSlot := slotByNick[user.WRNickname]
	pingPayload := map[string]any{
		"room_id":         room.ID,
		"host_user_id":    user.ID,
		"host_nickname":   displayName,
		"host_tag":        user.WRTag,
		"host_pic":        user.ProfilePic,
		"host_card_color": userCard,
		"host_points":     userSummary.VoicePoints,
		"host_champion":   hostSlot.Champion,
		"host_role":       hostSlot.Role,
		"action_hint":     "capture_draft_to_sync",
		"created_at":      now,
	}

	notifiedIDs := make([]uuid.UUID, 0, len(candidates))
	notifiedCards := make([]map[string]any, 0, len(candidates))
	for _, c := range candidates {
		if blockedSet[c.ID] || isUserVoiceMuted(&c, now) {
			continue
		}
		notifiedIDs = append(notifiedIDs, c.ID)
		deliveredWS := voice.Hub.SendToUser(c.ID, "voice_draft_ping", pingPayload)
		if !deliveredWS && c.FCMToken != "" {
			notifications.SendVoiceInvitePush(c.FCMToken, room.ID.String(), displayName, userCard)
		}
		cSum, _ := syncUserPointsAndReputation(db, c.ID)
		cSlot := slotByNick[c.WRNickname]
		notifiedCards = append(notifiedCards, map[string]any{
			"user_id":      c.ID,
			"wr_nickname":  c.WRNickname,
			"wr_tag":       c.WRTag,
			"profile_pic":  c.ProfilePic,
			"card_color":   cSum.CardColor,
			"voice_points": cSum.VoicePoints,
			"champion":     cSlot.Champion,
			"role":         cSlot.Role,
			"is_online":    deliveredWS,
			"delivered_ws": deliveredWS,
		})
	}
	voice.DraftSync.SetLobbyPingMeta(room.ID, voice.DraftHostCardInfo{
		UserID:      user.ID,
		Nickname:    displayName,
		Tag:         user.WRTag,
		ProfilePic:  user.ProfilePic,
		CardColor:   userCard,
		VoicePoints: userSummary.VoicePoints,
		Champion:    hostSlot.Champion,
		Role:        hostSlot.Role,
	}, notifiedIDs)

	writeJSON(w, http.StatusOK, map[string]any{
		"synced":              false,
		"waiting":             true,
		"detected_players":    detectedNames,
		"room_id":             room.ID,
		"livekit_room_name":   lkRoomName,
		"livekit_url":         lkURL,
		"livekit_token":       lkToken,
		"livekit_configured":  lkConfigured,
		"candidates_notified": notifiedCards,
		"candidates_count":    len(notifiedCards),
	})
}

// GetPendingVoicePings devuelve las tarjetas al 50% pendientes de los últimos 90 segundos
// para usuarios que acaban de activar la burbuja flotante después de recibir una notificación.
func GetPendingVoicePings(w http.ResponseWriter, r *http.Request) {
	user, ok := requireUser(w, r)
	if !ok {
		return
	}
	pings := voice.DraftSync.PendingPingsForUser(user.ID, time.Now().UTC())
	writeJSON(w, http.StatusOK, map[string]any{
		"pings": pings,
		"count": len(pings),
	})
}

type pairDecisionReq struct {
	TargetUserID uuid.UUID `json:"target_user_id"`
	Action       string    `json:"action"` // "accept" | "reject"
}

// SubmitVoicePairDecision gestiona el consentimiento mutuo bidireccional (A ↔ B):
// - Si ambos pulsan "accept" -> emite `voice_pair_connected` a ambos con sus tokens LiveKit.
// - Si cualquiera pulsa "reject" -> emite `voice_pair_rejected` a ambos para bloquear el par en ambos sentidos.
// - Si solo uno ha pulsado "accept" -> responde "waiting_peer" sin abrir audio todavía.
func SubmitVoicePairDecision(w http.ResponseWriter, r *http.Request) {
	user, ok := requireUser(w, r)
	if !ok {
		return
	}
	roomID, ok := parseUUIDParam(w, r, "room_id", "room_id inválido")
	if !ok {
		return
	}
	var req pairDecisionReq
	if err := decodeJSON(r, &req); err != nil {
		http.Error(w, "JSON inválido", http.StatusBadRequest)
		return
	}
	action := strings.ToLower(strings.TrimSpace(req.Action))
	if req.TargetUserID == uuid.Nil || req.TargetUserID == user.ID || (action != "accept" && action != "reject") {
		http.Error(w, "target_user_id y action ('accept'|'reject') son obligatorios", http.StatusBadRequest)
		return
	}

	now := time.Now().UTC()
	mutualAccepted, rejected, lkRoomName, exists := voice.DraftSync.SetPairDecision(roomID, user.ID, req.TargetUserID, action, now)
	if !exists {
		db := database.GetDB()
		var room models.VoiceRoom
		if err := db.First(&room, "id = ?", roomID).Error; err != nil {
			http.Error(w, "Lobby no encontrado o expirado", http.StatusNotFound)
			return
		}
		if room.Status == models.VoiceRoomStatusClosed {
			http.Error(w, "La sala de voz ya fue cerrada", http.StatusGone)
			return
		}
		var parts []models.VoiceRoomParticipant
		db.Where("room_id = ?", room.ID).Find(&parts)
		memberIDs := make([]uuid.UUID, 0, len(parts))
		for _, p := range parts {
			memberIDs = append(memberIDs, p.UserID)
		}
		voice.DraftSync.EnsureLobbyForPairDecisions(room.ID, room.LiveKitRoomName, room.HostUserID, memberIDs, now)
		mutualAccepted, rejected, lkRoomName, _ = voice.DraftSync.SetPairDecision(roomID, user.ID, req.TargetUserID, action, now)
	}

	displayName := user.WRNickname
	if displayName == "" {
		displayName = user.Username
	}

	if rejected {
		voice.Hub.SendToUser(req.TargetUserID, "voice_pair_rejected", map[string]any{
			"room_id":      roomID,
			"peer_user_id": user.ID,
			"wr_nickname":  displayName,
		})
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":              true,
			"status":          "rejected",
			"mutual_accepted": false,
			"rejected":        true,
		})
		return
	}

	if mutualAccepted {
		myTok, lkURL, lkConfigured, err := voice.GenerateLiveKitToken(lkRoomName, user.ID.String(), displayName, 2*time.Hour)
		if err != nil {
			http.Error(w, "Error generando token LiveKit", http.StatusInternalServerError)
			return
		}

		// Generar token también para el compañero y notificarle que el consentimiento mutuo se completó
		var targetUser models.User
		targetName := "Aliado"
		if err := database.GetDB().Select("id, wr_nickname, username").First(&targetUser, "id = ?", req.TargetUserID).Error; err == nil {
			if targetUser.WRNickname != "" {
				targetName = targetUser.WRNickname
			} else if targetUser.Username != "" {
				targetName = targetUser.Username
			}
		}
		targetTok, _, _, _ := voice.GenerateLiveKitToken(lkRoomName, req.TargetUserID.String(), targetName, 2*time.Hour)

		voice.Hub.SendToUser(req.TargetUserID, "voice_pair_connected", map[string]any{
			"room_id":            roomID,
			"peer_user_id":       user.ID,
			"wr_nickname":        displayName,
			"livekit_url":        lkURL,
			"livekit_token":      targetTok,
			"livekit_configured": lkConfigured,
		})

		writeJSON(w, http.StatusOK, map[string]any{
			"ok":                 true,
			"status":             "connected",
			"mutual_accepted":    true,
			"rejected":           false,
			"room_id":            roomID,
			"livekit_url":        lkURL,
			"livekit_token":      myTok,
			"livekit_configured": lkConfigured,
		})
		return
	}

	// Solo este jugador ha aceptado; notificar discretamente al otro y esperar su confirmación
	voice.Hub.SendToUser(req.TargetUserID, "voice_pair_waiting", map[string]any{
		"room_id":      roomID,
		"peer_user_id": user.ID,
		"wr_nickname":  displayName,
	})
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":              true,
		"status":          "waiting_peer",
		"mutual_accepted": false,
		"rejected":        false,
	})
}

type createVoiceRoomReq struct {
	TargetUserIDs []uuid.UUID `json:"target_user_ids"`
}

// CreateVoiceRoom crea una sala efímera de voz (2 a 5 jugadores), genera el token LiveKit
// para el host y despacha invitaciones instantáneas por WebSocket (con fallback a FCM).
func CreateVoiceRoom(w http.ResponseWriter, r *http.Request) {
	host, ok := requireUser(w, r)
	if !ok {
		return
	}
	now := time.Now().UTC()
	if isUserVoiceMuted(host, now) {
		http.Error(w, "Tu chat de voz está temporalmente suspendido por moderación", http.StatusForbidden)
		return
	}

	var req createVoiceRoomReq
	if err := decodeJSON(r, &req); err != nil {
		http.Error(w, "JSON inválido", http.StatusBadRequest)
		return
	}
	if len(req.TargetUserIDs) == 0 {
		http.Error(w, "Debes indicar al menos un jugador para invitar", http.StatusBadRequest)
		return
	}

	// Deduplicar y limitar a máximo 4 invitados (total 5 con el host)
	uniqueTargets := make([]uuid.UUID, 0, voiceMaxParticipants-1)
	seen := map[uuid.UUID]bool{host.ID: true}
	for _, id := range req.TargetUserIDs {
		if id == uuid.Nil || seen[id] {
			continue
		}
		seen[id] = true
		uniqueTargets = append(uniqueTargets, id)
		if len(uniqueTargets) >= voiceMaxParticipants-1 {
			break
		}
	}
	if len(uniqueTargets) == 0 {
		http.Error(w, "No hay destinatarios válidos", http.StatusBadRequest)
		return
	}

	db := database.GetDB()
	var targets []models.User
	db.Where("id IN ? AND banned = false AND voice_opt_in = true", uniqueTargets).Find(&targets)

	// Excluir bloqueos mutuos y usuarios silenciados
	var blocks []models.UserBlock
	db.Where(
		"(blocker_id = ? AND blocked_id IN ?) OR (blocker_id IN ? AND blocked_id = ?)",
		host.ID, uniqueTargets, uniqueTargets, host.ID,
	).Find(&blocks)
	blockedSet := map[uuid.UUID]bool{}
	for _, b := range blocks {
		blockedSet[b.BlockerID] = true
		blockedSet[b.BlockedID] = true
	}

	validTargets := make([]models.User, 0, len(targets))
	for _, t := range targets {
		if blockedSet[t.ID] || isUserVoiceMuted(&t, now) {
			continue
		}
		validTargets = append(validTargets, t)
	}
	if len(validTargets) == 0 {
		http.Error(w, "Ninguno de los jugadores seleccionados está disponible para llamadas", http.StatusConflict)
		return
	}

	roomID := uuid.New()
	lkRoomName := fmt.Sprintf("wr_%s", strings.ReplaceAll(roomID.String(), "-", "")[:16])

	room := models.VoiceRoom{
		ID:              roomID,
		LiveKitRoomName: lkRoomName,
		HostUserID:      host.ID,
		Status:          models.VoiceRoomStatusPending,
		MaxParticipants: voiceMaxParticipants,
		CreatedAt:       now,
		UpdatedAt:       now,
	}

	if err := db.Create(&room).Error; err != nil {
		http.Error(w, "Error creando sala de voz", http.StatusInternalServerError)
		return
	}

	participants := make([]models.VoiceRoomParticipant, 0, 1+len(validTargets))
	participants = append(participants, models.VoiceRoomParticipant{
		ID:        uuid.New(),
		RoomID:    room.ID,
		UserID:    host.ID,
		Status:    models.VoiceParticipantJoined,
		JoinedAt:  &now,
		CreatedAt: now,
		UpdatedAt: now,
	})
	for _, t := range validTargets {
		participants = append(participants, models.VoiceRoomParticipant{
			ID:        uuid.New(),
			RoomID:    room.ID,
			UserID:    t.ID,
			Status:    models.VoiceParticipantInvited,
			CreatedAt: now,
			UpdatedAt: now,
		})
	}
	_ = db.Create(&participants).Error

	displayName := host.WRNickname
	if displayName == "" {
		displayName = host.Username
	}
	hostCard := host.VoiceCardColor
	if hostCard == "" {
		hostCard = models.VoiceCardBlue
	}

	lkToken, lkURL, lkConfigured, err := voice.GenerateLiveKitToken(lkRoomName, host.ID.String(), displayName, 2*time.Hour)
	if err != nil {
		http.Error(w, "Error generando token de voz", http.StatusInternalServerError)
		return
	}

	invitePayload := map[string]any{
		"room_id":         room.ID,
		"host_user_id":    host.ID,
		"host_nickname":   displayName,
		"host_tag":        host.WRTag,
		"host_card_color": hostCard,
		"host_pic":        host.ProfilePic,
		"created_at":      now,
	}

	invitedSummary := make([]map[string]any, 0, len(validTargets))
	for _, t := range validTargets {
		deliveredWS := voice.Hub.SendToUser(t.ID, "voice_invite", invitePayload)
		if !deliveredWS && t.FCMToken != "" {
			notifications.SendVoiceInvitePush(t.FCMToken, room.ID.String(), displayName, hostCard)
		}
		invitedSummary = append(invitedSummary, map[string]any{
			"user_id":      t.ID,
			"wr_nickname":  t.WRNickname,
			"card_color":   t.VoiceCardColor,
			"delivered_ws": deliveredWS,
		})
	}

	writeJSON(w, http.StatusCreated, map[string]any{
		"room_id":            room.ID,
		"livekit_room_name":  room.LiveKitRoomName,
		"livekit_url":        lkURL,
		"livekit_token":      lkToken,
		"livekit_configured": lkConfigured,
		"invited_users":      invitedSummary,
	})
}

type respondVoiceInviteReq struct {
	Action string `json:"action"` // "accept" | "decline"
}

// RespondVoiceInvite permite aceptar o rechazar una invitación a sala de voz.
func RespondVoiceInvite(w http.ResponseWriter, r *http.Request) {
	user, ok := requireUser(w, r)
	if !ok {
		return
	}
	roomID, ok := parseUUIDParam(w, r, "room_id", "room_id inválido")
	if !ok {
		return
	}

	var req respondVoiceInviteReq
	if err := decodeJSON(r, &req); err != nil {
		http.Error(w, "JSON inválido", http.StatusBadRequest)
		return
	}
	action := strings.ToLower(strings.TrimSpace(req.Action))
	if action != "accept" && action != "decline" {
		http.Error(w, "action debe ser 'accept' o 'decline'", http.StatusBadRequest)
		return
	}

	db := database.GetDB()
	var room models.VoiceRoom
	if err := db.First(&room, "id = ?", roomID).Error; err != nil {
		http.Error(w, "Sala no encontrada", http.StatusNotFound)
		return
	}
	if room.Status == models.VoiceRoomStatusClosed {
		http.Error(w, "La sala de voz ya fue cerrada", http.StatusGone)
		return
	}

	var participant models.VoiceRoomParticipant
	if err := db.First(&participant, "room_id = ? AND user_id = ?", room.ID, user.ID).Error; err != nil {
		http.Error(w, "No estás invitado a esta sala", http.StatusForbidden)
		return
	}

	now := time.Now().UTC()
	var allParticipants []models.VoiceRoomParticipant
	db.Where("room_id = ?", room.ID).Find(&allParticipants)
	otherIDs := make([]uuid.UUID, 0, len(allParticipants))
	for _, p := range allParticipants {
		if p.UserID != user.ID {
			otherIDs = append(otherIDs, p.UserID)
		}
	}

	displayName := user.WRNickname
	if displayName == "" {
		displayName = user.Username
	}

	if action == "decline" {
		db.Model(&participant).Updates(map[string]any{
			"status":     models.VoiceParticipantDeclined,
			"updated_at": now,
		})
		voice.Hub.BroadcastToUsers(otherIDs, "voice_invite_declined", map[string]any{
			"room_id":     room.ID,
			"user_id":     user.ID,
			"wr_nickname": displayName,
		})
		writeJSON(w, http.StatusOK, map[string]any{"ok": true, "status": models.VoiceParticipantDeclined})
		return
	}

	if isUserVoiceMuted(user, now) {
		http.Error(w, "Tu chat de voz está temporalmente suspendido", http.StatusForbidden)
		return
	}

	db.Model(&participant).Updates(map[string]any{
		"status":     models.VoiceParticipantJoined,
		"joined_at":  &now,
		"updated_at": now,
	})
	if room.Status == models.VoiceRoomStatusPending {
		db.Model(&room).Updates(map[string]any{
			"status":     models.VoiceRoomStatusActive,
			"started_at": &now,
			"updated_at": now,
		})
	}

	lkToken, lkURL, lkConfigured, err := voice.GenerateLiveKitToken(room.LiveKitRoomName, user.ID.String(), displayName, 2*time.Hour)
	if err != nil {
		http.Error(w, "Error generando token de voz", http.StatusInternalServerError)
		return
	}

	voice.Hub.BroadcastToUsers(otherIDs, "voice_participant_joined", map[string]any{
		"room_id":     room.ID,
		"user_id":     user.ID,
		"wr_nickname": displayName,
		"card_color":  user.VoiceCardColor,
	})

	writeJSON(w, http.StatusOK, map[string]any{
		"ok":                 true,
		"room_id":            room.ID,
		"livekit_room_name":  room.LiveKitRoomName,
		"livekit_url":        lkURL,
		"livekit_token":      lkToken,
		"livekit_configured": lkConfigured,
	})
}

type leaveVoiceRoomReq struct {
	Reason       string     `json:"reason"`         // "normal", "remake", "toxic", "noise"
	TargetUserID *uuid.UUID `json:"target_user_id"` // Opcional: si colgó por mal comportamiento de un jugador específico
}

// LeaveVoiceRoom registra la salida de un jugador, mide duración/colgada prematura
// y actualiza el consenso grupal + reputación en la ventana 10/10.
func LeaveVoiceRoom(w http.ResponseWriter, r *http.Request) {
	user, ok := requireUser(w, r)
	if !ok {
		return
	}
	roomID, ok := parseUUIDParam(w, r, "room_id", "room_id inválido")
	if !ok {
		return
	}

	var req leaveVoiceRoomReq
	_ = decodeJSON(r, &req)
	reason := strings.ToLower(strings.TrimSpace(req.Reason))
	if reason == "" {
		reason = "normal"
	}

	db := database.GetDB()
	var participant models.VoiceRoomParticipant
	if err := db.First(&participant, "room_id = ? AND user_id = ?", roomID, user.ID).Error; err != nil {
		http.Error(w, "No eres participante de esta sala", http.StatusNotFound)
		return
	}

	now := time.Now().UTC()
	durationSec := 0
	if participant.JoinedAt != nil {
		durationSec = int(now.Sub(participant.JoinedAt.UTC()).Seconds())
		if durationSec < 0 {
			durationSec = 0
		}
	}

	// Contar cuántos jugadores llegaron a unirse a la sala (tamaño real de la llamada)
	var allParticipants []models.VoiceRoomParticipant
	db.Where("room_id = ?", roomID).Find(&allParticipants)
	joinedCount := 0
	stillActive := 0
	otherIDs := make([]uuid.UUID, 0, len(allParticipants))
	for _, p := range allParticipants {
		if p.JoinedAt != nil {
			joinedCount++
		}
		if p.UserID != user.ID {
			otherIDs = append(otherIDs, p.UserID)
			if p.Status == models.VoiceParticipantJoined {
				stillActive++
			}
		}
	}
	if joinedCount < 2 {
		joinedCount = 2
	}

	// Solo cuenta como colgada prematura si realmente hubo llamada (>=2 conectados) y cortó antes de 2 min
	wasEarly := joinedCount >= 2 && participant.JoinedAt != nil && durationSec < voice.EarlyHangupThresholdSeconds

	db.Model(&participant).Updates(map[string]any{
		"status":                models.VoiceParticipantLeft,
		"left_at":               &now,
		"duration_seconds":      durationSec,
		"was_early_hangup":      wasEarly,
		"hangup_reason":         reason,
		"hangup_target_user_id": req.TargetUserID,
		"updated_at":            now,
	})

	// Registrar o actualizar el registro de reputación del usuario que sale
	pointsDelta := 0
	if participant.JoinedAt != nil {
		var rep models.VoiceMatchReputation
		err := db.First(&rep, "user_id = ? AND room_id = ?", user.ID, roomID).Error
		if err != nil {
			rep = models.VoiceMatchReputation{
				ID:              uuid.New(),
				UserID:          user.ID,
				RoomID:          roomID,
				RoomSize:        joinedCount,
				DurationSeconds: durationSec,
				WasEarlyHangup:  wasEarly,
				CreatedAt:       now,
			}
			voice.EvaluateMatchScore(&rep)
			_ = db.Create(&rep).Error
		} else {
			rep.RoomSize = joinedCount
			rep.DurationSeconds = durationSec
			rep.WasEarlyHangup = wasEarly
			voice.EvaluateMatchScore(&rep)
			_ = db.Save(&rep).Error
		}
		// Partida completada (>= 15 min) sin strikes IA ni colgadas de compañeros -> +1 punto
		// Remake (< 3:30 min) -> 0 cambio
		// Si compañeros ya lo desconectaron (PeersHungUpOnUser > 0), sus -1 ya se descontaron al desconectarlo,
		// así que no recibe +1 ni se duplica la penalización.
		if rep.PeersHungUpOnUser == 0 {
			pointsDelta = voice.CalculateMatchPointsDelta(durationSec, 0, rep.AIModerationStrikes)
			if pointsDelta != 0 {
				adjustUserVoicePoints(db, user.ID, pointsDelta)
			}
		}
	}

	// Si colgó o desconectó a un compañero específico, restar -1 punto al objetivo por cada compañero que lo desconectó
	if req.TargetUserID != nil && *req.TargetUserID != uuid.Nil && *req.TargetUserID != user.ID {
		var targetRep models.VoiceMatchReputation
		err := db.First(&targetRep, "user_id = ? AND room_id = ?", *req.TargetUserID, roomID).Error
		if err != nil {
			targetRep = models.VoiceMatchReputation{
				ID:                uuid.New(),
				UserID:            *req.TargetUserID,
				RoomID:            roomID,
				RoomSize:          joinedCount,
				PeersHungUpOnUser: 1,
				CreatedAt:         now,
			}
			voice.EvaluateMatchScore(&targetRep)
			_ = db.Create(&targetRep).Error
		} else {
			targetRep.RoomSize = joinedCount
			targetRep.PeersHungUpOnUser++
			voice.EvaluateMatchScore(&targetRep)
			_ = db.Save(&targetRep).Error
		}
		// Cada usuario que lo desconecta resta 1 punto (ej. 5 usuarios -> -5 puntos: 83 - 5 = 78)
		adjustUserVoicePoints(db, *req.TargetUserID, -1)
	}

	voice.Hub.BroadcastToUsers(otherIDs, "voice_participant_left", map[string]any{
		"room_id": roomID,
		"user_id": user.ID,
	})

	if stillActive == 0 {
		db.Model(&models.VoiceRoom{}).Where("id = ?", roomID).Updates(map[string]any{
			"status":     models.VoiceRoomStatusClosed,
			"ended_at":   &now,
			"updated_at": now,
		})
		voice.Hub.BroadcastToUsers(otherIDs, "voice_room_closed", map[string]any{"room_id": roomID})
	}

	summary, _ := syncUserPointsAndReputation(db, user.ID)
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":               true,
		"duration_seconds": durationSec,
		"was_early_hangup": wasEarly,
		"points_delta":     pointsDelta,
		"voice_points":     summary.VoicePoints,
		"card_color":       summary.CardColor,
		"reputation":       summary,
	})
}

type disconnectVoicePeerReq struct {
	TargetUserID uuid.UUID `json:"target_user_id"`
	Reason       string    `json:"reason"`
}

// DisconnectVoicePeer permite desconectar/silenciar a UN compañero específico desde tu dispositivo
// sin salirte de la llamada con el resto del equipo. Resta -1 punto al jugador desconectado
// (si los 4–5 lo desconectan, se acumulan sus restas: ej. 83 - 5 = 78).
func DisconnectVoicePeer(w http.ResponseWriter, r *http.Request) {
	user, ok := requireUser(w, r)
	if !ok {
		return
	}
	roomID, ok := parseUUIDParam(w, r, "room_id", "room_id inválido")
	if !ok {
		return
	}

	var req disconnectVoicePeerReq
	if err := decodeJSON(r, &req); err != nil {
		http.Error(w, "JSON inválido", http.StatusBadRequest)
		return
	}
	if req.TargetUserID == uuid.Nil || req.TargetUserID == user.ID {
		http.Error(w, "target_user_id inválido", http.StatusBadRequest)
		return
	}

	db := database.GetDB()
	var count int64
	db.Model(&models.VoiceRoomParticipant{}).
		Where("room_id = ? AND user_id IN ?", roomID, []uuid.UUID{user.ID, req.TargetUserID}).
		Count(&count)
	if count < 2 {
		http.Error(w, "Ambos usuarios deben pertenecer a la sala", http.StatusForbidden)
		return
	}

	// Evitar doble resta del mismo usuario al mismo objetivo en la misma sala
	now := time.Now().UTC()
	var existing models.VoicePeerRating
	err := db.First(&existing, "room_id = ? AND from_user_id = ? AND target_id = ? AND reason = 'peer_disconnect'", roomID, user.ID, req.TargetUserID).Error
	alreadyCounted := err == nil
	if !alreadyCounted {
		rating := models.VoicePeerRating{
			ID:         uuid.New(),
			RoomID:     roomID,
			FromUserID: user.ID,
			TargetID:   req.TargetUserID,
			Sentiment:  "negative",
			Reason:     "peer_disconnect",
			CreatedAt:  now,
		}
		db.Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "room_id"}, {Name: "from_user_id"}, {Name: "target_id"}},
			DoUpdates: clause.AssignmentColumns([]string{"sentiment", "reason"}),
		}).Create(&rating)

		var targetRep models.VoiceMatchReputation
		if repErr := db.First(&targetRep, "user_id = ? AND room_id = ?", req.TargetUserID, roomID).Error; repErr != nil {
			targetRep = models.VoiceMatchReputation{
				ID:                uuid.New(),
				UserID:            req.TargetUserID,
				RoomID:            roomID,
				RoomSize:          2,
				PeersHungUpOnUser: 1,
				CreatedAt:         now,
			}
			voice.EvaluateMatchScore(&targetRep)
			_ = db.Create(&targetRep).Error
		} else {
			targetRep.PeersHungUpOnUser++
			voice.EvaluateMatchScore(&targetRep)
			_ = db.Save(&targetRep).Error
		}
		adjustUserVoicePoints(db, req.TargetUserID, -1)
	}

	// Marcar rechazo bidireccional en memoria y notificar al objetivo por WebSocket para cortar audio en ambos sentidos
	voice.DraftSync.SetPairDecision(roomID, user.ID, req.TargetUserID, "reject", now)
	displayName := user.WRNickname
	if displayName == "" {
		displayName = user.Username
	}
	voice.Hub.SendToUser(req.TargetUserID, "voice_pair_rejected", map[string]any{
		"room_id":      roomID,
		"peer_user_id": user.ID,
		"wr_nickname":  displayName,
		"reason":       "peer_disconnect",
	})

	targetSummary, _ := syncUserPointsAndReputation(db, req.TargetUserID)
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":                  true,
		"already_counted":     alreadyCounted,
		"target_voice_points": targetSummary.VoicePoints,
		"target_card_color":   targetSummary.CardColor,
	})
}

type rateVoicePeerReq struct {
	TargetUserID uuid.UUID `json:"target_user_id"`
	Sentiment    string    `json:"sentiment"` // "positive" | "negative"
	Reason       string    `json:"reason"`    // "toxic", "afk", "noise", "great_comms"
}

// RateVoicePeer permite a los jugadores clasificar el comportamiento de un compañero de llamada.
func RateVoicePeer(w http.ResponseWriter, r *http.Request) {
	user, ok := requireUser(w, r)
	if !ok {
		return
	}
	roomID, ok := parseUUIDParam(w, r, "room_id", "room_id inválido")
	if !ok {
		return
	}

	var req rateVoicePeerReq
	if err := decodeJSON(r, &req); err != nil {
		http.Error(w, "JSON inválido", http.StatusBadRequest)
		return
	}
	if req.TargetUserID == uuid.Nil || req.TargetUserID == user.ID {
		http.Error(w, "target_user_id inválido", http.StatusBadRequest)
		return
	}
	sentiment := strings.ToLower(strings.TrimSpace(req.Sentiment))
	if sentiment != "positive" && sentiment != "negative" {
		http.Error(w, "sentiment debe ser 'positive' o 'negative'", http.StatusBadRequest)
		return
	}

	db := database.GetDB()
	var count int64
	db.Model(&models.VoiceRoomParticipant{}).
		Where("room_id = ? AND user_id IN ?", roomID, []uuid.UUID{user.ID, req.TargetUserID}).
		Count(&count)
	if count < 2 {
		http.Error(w, "Ambos usuarios deben pertenecer a la sala", http.StatusForbidden)
		return
	}

	now := time.Now().UTC()
	var prevRating models.VoicePeerRating
	hadPrev := db.First(&prevRating, "room_id = ? AND from_user_id = ? AND target_id = ?", roomID, user.ID, req.TargetUserID).Error == nil

	rating := models.VoicePeerRating{
		ID:         uuid.New(),
		RoomID:     roomID,
		FromUserID: user.ID,
		TargetID:   req.TargetUserID,
		Sentiment:  sentiment,
		Reason:     strings.TrimSpace(req.Reason),
		CreatedAt:  now,
	}
	db.Clauses(clause.OnConflict{
		Columns:   []clause.Column{{Name: "room_id"}, {Name: "from_user_id"}, {Name: "target_id"}},
		DoUpdates: clause.AssignmentColumns([]string{"sentiment", "reason"}),
	}).Create(&rating)

	// Recontar calificaciones del target en esta sala
	var posCount, negCount int64
	db.Model(&models.VoicePeerRating{}).Where("room_id = ? AND target_id = ? AND sentiment = 'positive'", roomID, req.TargetUserID).Count(&posCount)
	db.Model(&models.VoicePeerRating{}).Where("room_id = ? AND target_id = ? AND sentiment = 'negative'", roomID, req.TargetUserID).Count(&negCount)

	var roomSize int64
	db.Model(&models.VoiceRoomParticipant{}).Where("room_id = ? AND joined_at IS NOT NULL", roomID).Count(&roomSize)
	if roomSize < 2 {
		roomSize = 2
	}

	var targetRep models.VoiceMatchReputation
	err := db.First(&targetRep, "user_id = ? AND room_id = ?", req.TargetUserID, roomID).Error
	if err != nil {
		targetRep = models.VoiceMatchReputation{
			ID:              uuid.New(),
			UserID:          req.TargetUserID,
			RoomID:          roomID,
			RoomSize:        int(roomSize),
			PositiveRatings: int(posCount),
			NegativeRatings: int(negCount),
			CreatedAt:       now,
		}
		voice.EvaluateMatchScore(&targetRep)
		_ = db.Create(&targetRep).Error
	} else {
		targetRep.RoomSize = int(roomSize)
		targetRep.PositiveRatings = int(posCount)
		targetRep.NegativeRatings = int(negCount)
		voice.EvaluateMatchScore(&targetRep)
		_ = db.Save(&targetRep).Error
	}

	// Idempotencia anti-abuso: solo ajustar puntos si es nueva calificación o si cambió de sentimiento
	ratingDelta := 0
	if !hadPrev {
		if sentiment == "positive" {
			ratingDelta = 1
		} else {
			ratingDelta = -1
		}
	} else if prevRating.Sentiment != sentiment {
		if sentiment == "positive" {
			ratingDelta = 2
		} else {
			ratingDelta = -2
		}
	}
	if ratingDelta != 0 {
		adjustUserVoicePoints(db, req.TargetUserID, ratingDelta)
	}
	targetSummary, _ := syncUserPointsAndReputation(db, req.TargetUserID)
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":                  true,
		"target_card_color":   targetSummary.CardColor,
		"target_voice_points": targetSummary.VoicePoints,
	})
}

type voiceModerationStrikeReq struct {
	RoomID            *uuid.UUID `json:"room_id"`
	Category          string     `json:"category"`           // "severe_offensive", "hate_discrimination", "harassment"
	Severity          string     `json:"severity"`           // "low", "medium", "high"
	Confidence        float64    `json:"confidence"`         // 0.0 - 1.0
	TranscriptSnippet string     `json:"transcript_snippet"` // Opcional, máx 240 chars
}

// ReportVoiceModerationStrike recibe strikes silenciosos emitidos por el motor de IA especialista
// (tras filtrar jerga gamer), los corrobora y actualiza reputación/sanciones escalonadas.
func ReportVoiceModerationStrike(w http.ResponseWriter, r *http.Request) {
	user, ok := requireUser(w, r)
	if !ok {
		return
	}

	var req voiceModerationStrikeReq
	if err := decodeJSON(r, &req); err != nil {
		http.Error(w, "JSON inválido", http.StatusBadRequest)
		return
	}

	snippet := strings.TrimSpace(req.TranscriptSnippet)
	if len(snippet) > 240 {
		snippet = snippet[:240]
	}

	serverBlocked := false
	serverCategory := ""
	if snippet != "" {
		if mod := moderation.CheckTextSafety(snippet); mod.Blocked {
			serverBlocked = true
			serverCategory = mod.Category
		}
	}

	// Evitar falsos positivos de baja confianza si el filtro del servidor tampoco lo confirma
	if req.Confidence < 0.70 && !serverBlocked {
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":      true,
			"applied": false,
			"reason":  "low_confidence_ignored",
		})
		return
	}

	category := strings.TrimSpace(req.Category)
	if category == "" {
		if serverCategory != "" {
			category = serverCategory
		} else {
			category = "severe_offensive"
		}
	}
	severity := strings.ToLower(strings.TrimSpace(req.Severity))
	if severity != "low" && severity != "medium" && severity != "high" {
		severity = "medium"
	}

	db := database.GetDB()
	now := time.Now().UTC()

	event := models.VoiceModerationEvent{
		ID:                uuid.New(),
		UserID:            user.ID,
		RoomID:            req.RoomID,
		Category:          category,
		Severity:          severity,
		Confidence:        req.Confidence,
		TranscriptSnippet: snippet,
		Source:            "local_ai",
		CreatedAt:         now,
	}
	_ = db.Create(&event).Error

	// Incrementar strikes acumulados y descontar puntos SIN banear jamás (solo pinta tarjeta de color)
	newStrikes := user.VoiceStrikes + 1
	db.Model(&models.User{}).Where("id = ?", user.ID).Update("voice_strikes", newStrikes)
	penalty := voice.CalculateModerationStrikePenalty(severity)
	adjustUserVoicePoints(db, user.ID, penalty)

	// Reflejar strike en la partida actual de reputación (si hay room_id)
	roomRef := uuid.New()
	if req.RoomID != nil && *req.RoomID != uuid.Nil {
		roomRef = *req.RoomID
	}
	var rep models.VoiceMatchReputation
	err := db.First(&rep, "user_id = ? AND room_id = ?", user.ID, roomRef).Error
	if err != nil {
		rep = models.VoiceMatchReputation{
			ID:                  uuid.New(),
			UserID:              user.ID,
			RoomID:              roomRef,
			RoomSize:            2,
			AIModerationStrikes: 1,
			CreatedAt:           now,
		}
		voice.EvaluateMatchScore(&rep)
		_ = db.Create(&rep).Error
	} else {
		rep.AIModerationStrikes++
		voice.EvaluateMatchScore(&rep)
		_ = db.Save(&rep).Error
	}

	summary, _ := syncUserPointsAndReputation(db, user.ID)
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":            true,
		"applied":       true,
		"voice_strikes": newStrikes,
		"points_delta":  penalty,
		"voice_points":  summary.VoicePoints,
		"card_color":    summary.CardColor,
	})
}
