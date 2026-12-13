package handlers

import (
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"strings"
	"time"

	"backend/internal/database"
	"backend/internal/gemini"
	"backend/internal/middleware"
	"backend/internal/models"

	"gorm.io/gorm"
)

const coachSlotCooldown = 7 * 24 * time.Hour

var validCoachSlots = map[string]string{
	"slot_1":  "Captura libre 1",
	"slot_2":  "Captura libre 2",
	"slot_3":  "Captura libre 3",
	"slot_4":  "Captura libre 4",
	"slot_5":  "Captura libre 5",
	"slot_6":  "Captura libre 6",
	"slot_7":  "Captura libre 7",
	"slot_8":  "Captura libre 8",
	"slot_9":  "Captura libre 9",
	"slot_10": "Captura libre 10",
}

type CoachProfileSlotUpload struct {
	SlotID      string `json:"slot_id"`
	ImageBase64 string `json:"image_base64"`
}

type AnalyzeCoachProfileRequest struct {
	Slots    []CoachProfileSlotUpload `json:"slots"`
	Language string                   `json:"language,omitempty"`
}

type CoachProfileResponse struct {
	VisibleSummary   string            `json:"visible_summary"`
	LocalAiMemory    string            `json:"local_ai_memory"`
	SlotsLockedUntil map[string]string `json:"slots_locked_until"`
	UpdatedAt        string            `json:"updated_at,omitempty"`
}

func parseSlotTimestamps(raw string) map[string]time.Time {
	out := make(map[string]time.Time)
	if strings.TrimSpace(raw) == "" {
		return out
	}
	var strMap map[string]string
	if err := json.Unmarshal([]byte(raw), &strMap); err != nil {
		return out
	}
	for k, v := range strMap {
		if t, err := time.Parse(time.RFC3339, v); err == nil {
			out[k] = t
		}
	}
	return out
}

func buildLockedUntilMap(tsMap map[string]time.Time, now time.Time) map[string]string {
	locked := make(map[string]string)
	for slotID, lastUpdated := range tsMap {
		unlockAt := lastUpdated.Add(coachSlotCooldown)
		if unlockAt.After(now) {
			locked[slotID] = unlockAt.UTC().Format(time.RFC3339)
		}
	}
	return locked
}

func serializeSlotTimestamps(tsMap map[string]time.Time) string {
	strMap := make(map[string]string, len(tsMap))
	for k, t := range tsMap {
		strMap[k] = t.UTC().Format(time.RFC3339)
	}
	b, _ := json.Marshal(strMap)
	return string(b)
}

// GetCoachProfile devuelve el perfil guardado del jugador, la memoria compacta para Aureon Local
// y el estado de bloqueo de 7 días de cada uno de los 10 campos.
func GetCoachProfile(w http.ResponseWriter, r *http.Request) {
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, "User context missing", http.StatusInternalServerError)
		return
	}

	var profile models.CoachPlayerProfile
	err := database.DB.Where("user_id = ?", user.ID).First(&profile).Error
	if err != nil {
		if err == gorm.ErrRecordNotFound {
			w.Header().Set("Content-Type", "application/json")
			json.NewEncoder(w).Encode(CoachProfileResponse{
				VisibleSummary:   "",
				LocalAiMemory:    "",
				SlotsLockedUntil: map[string]string{},
			})
			return
		}
		http.Error(w, "Error consultando perfil", http.StatusInternalServerError)
		return
	}

	now := time.Now().UTC()
	tsMap := parseSlotTimestamps(profile.SlotTimestampsJSON)

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(CoachProfileResponse{
		VisibleSummary:   profile.VisibleSummary,
		LocalAiMemory:    profile.LocalAiMemory,
		SlotsLockedUntil: buildLockedUntilMap(tsMap, now),
		UpdatedAt:        profile.UpdatedAt.UTC().Format(time.RFC3339),
	})
}

// AnalyzeCoachProfile recibe de 1 a 10 imágenes en campos no bloqueados (cooldown de 7 días por campo),
// las analiza con Gemini 2.5 Flash y devuelve el diagnóstico visual + memoria compacta para Aureon Local.
func AnalyzeCoachProfile(w http.ResponseWriter, r *http.Request) {
	var req AnalyzeCoachProfileRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, "Invalid request body", http.StatusBadRequest)
		return
	}
	if len(req.Slots) == 0 || len(req.Slots) > 10 {
		http.Error(w, "Debes enviar entre 1 y 10 imágenes.", http.StatusBadRequest)
		return
	}

	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, "User context missing", http.StatusInternalServerError)
		return
	}

	now := time.Now().UTC()
	var profile models.CoachPlayerProfile
	isNew := false
	if err := database.DB.Where("user_id = ?", user.ID).First(&profile).Error; err != nil {
		if err == gorm.ErrRecordNotFound {
			isNew = true
			profile = models.CoachPlayerProfile{UserID: user.ID}
		} else {
			http.Error(w, "Error consultando perfil", http.StatusInternalServerError)
			return
		}
	}

	tsMap := parseSlotTimestamps(profile.SlotTimestampsJSON)
	seenSlots := make(map[string]bool)
	geminiInputs := make([]gemini.CoachProfileImageInput, 0, len(req.Slots))

	for _, s := range req.Slots {
		slotID := strings.TrimSpace(s.SlotID)
		label, valid := validCoachSlots[slotID]
		if !valid {
			http.Error(w, fmt.Sprintf("Campo inválido: %s", slotID), http.StatusBadRequest)
			return
		}
		if seenSlots[slotID] {
			continue
		}
		if strings.TrimSpace(s.ImageBase64) == "" {
			http.Error(w, fmt.Sprintf("Imagen vacía en campo %s", slotID), http.StatusBadRequest)
			return
		}
		if lastUp, exists := tsMap[slotID]; exists {
			unlockAt := lastUp.Add(coachSlotCooldown)
			if unlockAt.After(now) {
				rem := unlockAt.Sub(now)
				days := int(rem.Hours()) / 24
				hours := int(rem.Hours()) % 24
				http.Error(
					w,
					fmt.Sprintf("El campo '%s' solo puede actualizarse cada 7 días (disponible en %dd %dh).", label, days, hours),
					http.StatusTooManyRequests,
				)
				return
			}
		}
		seenSlots[slotID] = true
		geminiInputs = append(geminiInputs, gemini.CoachProfileImageInput{
			SlotID:      slotID,
			SlotLabel:   label,
			ImageBase64: s.ImageBase64,
		})
	}

	lang := strings.TrimSpace(req.Language)
	if lang == "" {
		lang = strings.TrimSpace(r.Header.Get("Accept-Language"))
	}
	lang = gemini.NormalizeLanguage(lang)

	aiRes, err := gemini.AnalyzeCoachProfileImages(r.Context(), geminiInputs, profile.LocalAiMemory, lang)
	if err != nil {
		log.Printf("AnalyzeCoachProfile Error: %v", err)
		http.Error(w, fmt.Sprintf("Error analizando estadísticas: %v", err), http.StatusInternalServerError)
		return
	}

	for _, inp := range geminiInputs {
		tsMap[inp.SlotID] = now
	}
	profile.VisibleSummary = aiRes.VisibleSummary
	profile.LocalAiMemory = aiRes.LocalAiMemory
	profile.SlotTimestampsJSON = serializeSlotTimestamps(tsMap)
	profile.UpdatedAt = now

	if isNew {
		if err := database.DB.Create(&profile).Error; err != nil {
			http.Error(w, "Error guardando perfil", http.StatusInternalServerError)
			return
		}
	} else {
		if err := database.DB.Save(&profile).Error; err != nil {
			http.Error(w, "Error actualizando perfil", http.StatusInternalServerError)
			return
		}
	}

	recordDraftApiUsage(user, aiRes.TokensUsed)

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(CoachProfileResponse{
		VisibleSummary:   profile.VisibleSummary,
		LocalAiMemory:    profile.LocalAiMemory,
		SlotsLockedUntil: buildLockedUntilMap(tsMap, now),
		UpdatedAt:        profile.UpdatedAt.UTC().Format(time.RFC3339),
	})
}
