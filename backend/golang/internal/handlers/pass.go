package handlers

import (
	"encoding/json"
	"net/http"
	"strings"
	"time"

	"backend/internal/database"
	"backend/internal/middleware"
	"backend/internal/models"

	"gorm.io/gorm/clause"
)

type StartTrialRequest struct {
	DeviceID string `json:"device_id"`
}

// DraftingPassPlanDTO describe los planes oficiales de Drafting Pass para la tienda estilo Google One.
type DraftingPassPlanDTO struct {
	ID            string  `json:"id"`
	Name          string  `json:"name"`
	BillingPeriod string  `json:"billing_period"` // "monthly" | "annual"
	PriceUSD      float64 `json:"price_usd"`
	SavingsBadge  string  `json:"savings_badge,omitempty"`
	Description   string  `json:"description"`
}

func defaultDraftingPassPlans() []DraftingPassPlanDTO {
	return []DraftingPassPlanDTO{
		{
			ID:            models.PlanPass3Days,
			Name:          "Drafting Pass 3 Días",
			BillingPeriod: "one_time_3d",
			PriceUSD:      0.99,
			SavingsBadge:  "Pago único • 3 días",
			Description:   "Prueba todo Drafting Pass PRO durante 3 días completos sin renovación automática.",
		},
		{
			ID:            models.PlanPassMonthly,
			Name:          "Drafting Pass Mensual",
			BillingPeriod: "monthly",
			PriceUSD:      4.99,
			Description:   "Chat Coach Aureon, Laboratorio 5v5, Asistente de consultas, Videos offline (100/día), Trivia ilimitada, Impulsa tu canal e insignia PRO.",
		},
		{
			ID:            models.PlanPassAnnual,
			Name:          "Drafting Pass Anual",
			BillingPeriod: "annual",
			PriceUSD:      49.99,
			SavingsBadge:  "Ahorra 16%",
			Description:   "Todos los beneficios PRO de Drafting Pass durante 12 meses al mejor precio.",
		},
	}
}

// EnsureAutoLaunchTrial activa automáticamente la prueba gratuita de Drafting Pass
// la primera vez que un usuario entra a la app, sin tarjeta y sin clics:
// - Cuentas nuevas (creadas a partir de SevenDayTrialPolicyStart): 7 días de prueba gratuita.
// - Cuentas existentes (anteriores al cambio): tope máximo hasta las 12:00 AM del 1 de enero (fin del 31 de diciembre).
// Aplica control anti-abuso por cuenta y por device_id (tabla trial_devices).
func EnsureAutoLaunchTrial(user *models.User, now time.Time) bool {
	if user == nil || database.DB == nil {
		return false
	}
	if user.HasUsedFreeTrial || user.HasActivePass(now) {
		return false
	}

	tx := database.DB.Begin()
	if tx.Error != nil {
		return false
	}

	var lockedUser models.User
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("id = ?", user.ID).First(&lockedUser).Error; err != nil {
		tx.Rollback()
		return false
	}

	if lockedUser.HasUsedFreeTrial || lockedUser.HasActivePass(now) {
		tx.Rollback()
		*user = lockedUser
		return false
	}

	deviceID := strings.TrimSpace(lockedUser.DeviceID)
	if deviceID != "" {
		var existingDevice models.TrialDevice
		if err := tx.Where("device_id = ?", deviceID).First(&existingDevice).Error; err == nil {
			// Este dispositivo ya recibió la prueba gratuita en otra cuenta: marcar como usado para no reintentar
			lockedUser.HasUsedFreeTrial = true
			_ = tx.Model(&lockedUser).Update("has_used_free_trial", true).Error
			_ = tx.Commit().Error
			*user = lockedUser
			return false
		}
	}

	isLegacyAccount := !lockedUser.CreatedAt.IsZero() && lockedUser.CreatedAt.Before(models.SevenDayTrialPolicyStart)
	if isLegacyAccount && !now.UTC().Before(models.LegacyTrialPromoCutoff) {
		// La ventana gratuita hasta el 31 de diciembre ya finalizó para cuentas existentes.
		lockedUser.HasUsedFreeTrial = true
		lockedUser.PassStatus = "expired"
		_ = tx.Model(&lockedUser).Updates(map[string]interface{}{
			"has_used_free_trial": true,
			"pass_status":         lockedUser.PassStatus,
		}).Error
		_ = tx.Commit().Error
		*user = lockedUser
		return false
	}

	expiresAt := now.UTC().AddDate(0, 0, models.DraftingPassTrialDays)
	if isLegacyAccount && expiresAt.After(models.LegacyTrialPromoCutoff) {
		expiresAt = models.LegacyTrialPromoCutoff
	}
	lockedUser.PassStatus = models.PlanPassTrial
	lockedUser.PassPlan = models.PlanPassTrial
	lockedUser.PassExpiresAt = &expiresAt
	lockedUser.HasUsedFreeTrial = true

	if err := tx.Model(&lockedUser).Updates(map[string]interface{}{
		"pass_status":         lockedUser.PassStatus,
		"pass_plan":           lockedUser.PassPlan,
		"pass_expires_at":     lockedUser.PassExpiresAt,
		"has_used_free_trial": true,
	}).Error; err != nil {
		tx.Rollback()
		return false
	}

	if deviceID != "" {
		trialDev := models.TrialDevice{
			DeviceID:  deviceID,
			UserID:    lockedUser.ID,
			CreatedAt: now,
		}
		if err := tx.Create(&trialDev).Error; err != nil {
			tx.Rollback()
			return false
		}
	}

	if err := tx.Commit().Error; err != nil {
		return false
	}

	*user = lockedUser
	return true
}

func buildPassStatusPayload(user *models.User, now time.Time) map[string]interface{} {
	active := user.HasActivePass(now)
	daysLeft := user.PassDaysRemaining(now)
	canStartTrial := !active && !user.HasUsedFreeTrial

	var paidSubCount int64
	if database.DB != nil {
		database.DB.Model(&models.Transaction{}).
			Where("user_id = ? AND type = 'subscription' AND status = 'completed'", user.ID).
			Count(&paidSubCount)
	}

	return map[string]interface{}{
		"has_active_pass":          active,
		"has_paid_pass":            user.HasPaidPass(now),
		"pass_status":              user.PassStatus,
		"pass_plan":                user.PassPlan,
		"pass_expires_at":          user.PassExpiresAt,
		"days_remaining":           daysLeft,
		"has_used_free_trial":      user.HasUsedFreeTrial,
		"can_start_trial":          canStartTrial,
		"eligible_for_intro_offer": paidSubCount == 0,
		"intro_price_usd":          2.99,
		"trial_days":               models.DraftingPassTrialDays,
		"plans":                    defaultDraftingPassPlans(),
	}
}

// GetPassStatus devuelve el estado actual de Drafting Pass y los planes disponibles.
func GetPassStatus(w http.ResponseWriter, r *http.Request) {
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, "Unauthorized", http.StatusUnauthorized)
		return
	}

	now := time.Now().UTC()
	EnsureAutoLaunchTrial(user, now)
	cutoffChanged := user.EnforceLegacyTrialCutoff(now)
	statusChanged := user.SyncPassStatus(now)
	if cutoffChanged || statusChanged {
		database.DB.Model(user).Updates(map[string]interface{}{
			"pass_status":     user.PassStatus,
			"pass_expires_at": user.PassExpiresAt,
		})
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(buildPassStatusPayload(user, now))
}

// StartFreeTrial activa la prueba gratuita de 7 días de Drafting Pass SIN tarjeta de crédito.
// Aplica control anti-abuso por cuenta y por device_id (tabla trial_devices).
func StartFreeTrial(w http.ResponseWriter, r *http.Request) {
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, "Unauthorized", http.StatusUnauthorized)
		return
	}

	var req StartTrialRequest
	_ = json.NewDecoder(r.Body).Decode(&req)
	deviceID := strings.TrimSpace(req.DeviceID)
	if deviceID == "" {
		deviceID = strings.TrimSpace(user.DeviceID)
	}

	tx := database.DB.Begin()
	if tx.Error != nil {
		http.Error(w, "Error iniciando transacción", http.StatusInternalServerError)
		return
	}

	var lockedUser models.User
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("id = ?", user.ID).First(&lockedUser).Error; err != nil {
		tx.Rollback()
		http.Error(w, "Usuario no encontrado", http.StatusNotFound)
		return
	}

	now := time.Now().UTC()
	if lockedUser.HasActivePass(now) {
		tx.Rollback()
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusConflict)
		json.NewEncoder(w).Encode(map[string]interface{}{
			"success": false,
			"error":   "already_active",
			"message": "Ya tienes Drafting Pass activo en tu cuenta.",
		})
		return
	}

	if lockedUser.HasUsedFreeTrial {
		tx.Rollback()
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusConflict)
		json.NewEncoder(w).Encode(map[string]interface{}{
			"success": false,
			"error":   "trial_already_used",
			"message": "Tu cuenta ya utilizó la prueba gratuita de 7 días.",
		})
		return
	}

	if deviceID != "" {
		var existingDevice models.TrialDevice
		if err := tx.Where("device_id = ?", deviceID).First(&existingDevice).Error; err == nil {
			tx.Rollback()
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusConflict)
			json.NewEncoder(w).Encode(map[string]interface{}{
				"success": false,
				"error":   "device_trial_used",
				"message": "Este dispositivo ya utilizó la prueba gratuita de 7 días.",
			})
			return
		}
	}

	expiresAt := now.AddDate(0, 0, models.DraftingPassTrialDays)
	lockedUser.PassStatus = models.PlanPassTrial
	lockedUser.PassPlan = models.PlanPassTrial
	lockedUser.PassExpiresAt = &expiresAt
	lockedUser.HasUsedFreeTrial = true

	if err := tx.Model(&lockedUser).Updates(map[string]interface{}{
		"pass_status":         lockedUser.PassStatus,
		"pass_plan":           lockedUser.PassPlan,
		"pass_expires_at":     lockedUser.PassExpiresAt,
		"has_used_free_trial": true,
	}).Error; err != nil {
		tx.Rollback()
		http.Error(w, "Error activando prueba gratuita", http.StatusInternalServerError)
		return
	}

	if deviceID != "" {
		trialDev := models.TrialDevice{
			DeviceID:  deviceID,
			UserID:    lockedUser.ID,
			CreatedAt: now,
		}
		if err := tx.Create(&trialDev).Error; err != nil {
			tx.Rollback()
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusConflict)
			json.NewEncoder(w).Encode(map[string]interface{}{
				"success": false,
				"error":   "device_trial_used",
				"message": "Este dispositivo ya utilizó la prueba gratuita de 7 días.",
			})
			return
		}
	}

	if err := tx.Commit().Error; err != nil {
		http.Error(w, "Error confirmando prueba gratuita", http.StatusInternalServerError)
		return
	}

	*user = lockedUser

	resp := buildPassStatusPayload(&lockedUser, now)
	resp["success"] = true
	resp["message"] = "¡Prueba de 7 días de Drafting Pass activada! Disfruta todos los beneficios sin tarjeta."

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(resp)
}
