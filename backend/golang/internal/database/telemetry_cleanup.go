package database

import (
	"context"
	"log"
	"time"

	"backend/internal/config"
	"backend/internal/models"

	"gorm.io/gorm"
)

// PurgeExpiredTelemetry elimina eventos crudos de telemetría con más de retentionDays días
// para mantener el consumo de almacenamiento controlado en Supabase Free (500 MB).
func PurgeExpiredTelemetry(db *gorm.DB, retentionDays int) (int64, error) {
	if db == nil {
		return 0, nil
	}
	if retentionDays <= 0 {
		retentionDays = models.DefaultTelemetryRetentionDays
	}
	cutoff := time.Now().UTC().AddDate(0, 0, -retentionDays)
	res := db.Where("created_at < ?", cutoff).Delete(&models.TelemetryEvent{})
	return res.RowsAffected, res.Error
}

// RefreshEngagementChurnRisk recalcula el estado de riesgo de abandono (churn_risk) y resetea
// rachas vencidas (> 1 día completo sin actividad) para que las métricas estén siempre al día.
func RefreshEngagementChurnRisk(db *gorm.DB) (int64, error) {
	if db == nil {
		return 0, nil
	}
	now := time.Now().UTC()
	yesterday := now.AddDate(0, 0, -1).Format("2006-01-02")

	// 1. Resetear rachas vencidas (último día activo anterior a ayer)
	_ = db.Exec(`
		UPDATE user_engagement_stats
		SET current_streak_days = 0, updated_at = NOW()
		WHERE current_streak_days > 0
		  AND last_active_date <> ''
		  AND last_active_date < ?
	`, yesterday).Error

	// 2. Actualizar clasificación de riesgo de abandono
	res := db.Exec(`
		UPDATE user_engagement_stats
		SET churn_risk = CASE
				WHEN last_seen_at >= NOW() - INTERVAL '2 days' THEN 'active'
				WHEN last_seen_at >= NOW() - INTERVAL '4 days' THEN 'cooling'
				WHEN last_seen_at >= NOW() - INTERVAL '14 days' THEN 'at_risk'
				ELSE 'dormant'
			END,
			updated_at = NOW()
		WHERE churn_risk IS DISTINCT FROM (
			CASE
				WHEN last_seen_at >= NOW() - INTERVAL '2 days' THEN 'active'
				WHEN last_seen_at >= NOW() - INTERVAL '4 days' THEN 'cooling'
				WHEN last_seen_at >= NOW() - INTERVAL '14 days' THEN 'at_risk'
				ELSE 'dormant'
			END
		)
	`)
	return res.RowsAffected, res.Error
}

// StartTelemetryMaintenanceWorker ejecuta la purga de telemetría (>45 días) y refresco de churn
// una vez al arrancar (con retraso inicial de 30s) y luego cada 24 horas.
func StartTelemetryMaintenanceWorker(ctx context.Context) {
	retentionDays := config.GetEnvInt("TELEMETRY_RETENTION_DAYS", models.DefaultTelemetryRetentionDays, 7, 180)

	runOnce := func() {
		if DB == nil {
			return
		}
		if deleted, err := PurgeExpiredTelemetry(DB, retentionDays); err != nil {
			log.Printf("⚠️ [TelemetryWorker] Error purgando telemetry_events (>%dd): %v", retentionDays, err)
		} else if deleted > 0 {
			log.Printf("🧹 [TelemetryWorker] Purgados %d eventos de telemetría (>%dd)", deleted, retentionDays)
		}

		if updated, err := RefreshEngagementChurnRisk(DB); err != nil {
			log.Printf("⚠️ [TelemetryWorker] Error actualizando churn_risk: %v", err)
		} else if updated > 0 {
			log.Printf("📊 [TelemetryWorker] Actualizado churn_risk en %d usuarios", updated)
		}
	}

	go func() {
		initialTimer := time.NewTimer(30 * time.Second)
		defer initialTimer.Stop()

		select {
		case <-ctx.Done():
			return
		case <-initialTimer.C:
			runOnce()
		}

		ticker := time.NewTicker(24 * time.Hour)
		defer ticker.Stop()

		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				runOnce()
			}
		}
	}()
}
