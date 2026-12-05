package voice

import (
	"math"
	"time"

	"backend/internal/models"
)

const (
	// Sistema de Reputación por Puntos (0 a 100) sin baneos:
	//   Verde:    81..100
	//   Azul:     61..80  (Estándar inicial = 80)
	//   Amarillo: 41..60
	//   Naranja:  21..40
	//   Rojo:      0..20
	VoicePointsMin           = 0
	VoicePointsMax           = 100
	VoicePointsDefault       = 80
	VoicePointsDailyRecovery = 2
	VoicePointsRecoveryCap   = 80 // La ayuda diaria llega hasta Azul estándar; Verde se gana jugando bien.

	// Duraciones calibradas con partidas reales de Wild Rift (15–25 min):
	//   < 3:30 min -> tolerancia por remake (ni suma ni resta)
	//   >= 15:00 min -> partida completada limpiamente (+1 punto)
	RemakeMaxSeconds    = 210
	FullMatchMinSeconds = 900

	// Constantes heredadas mantenidas para compatibilidad de métricas auxiliares.
	ReputationWindowSize        = 10
	EarlyHangupThresholdSeconds = 210
)

// ReputationSummary resume el estado actual de puntos y tarjeta de reputación del jugador.
type ReputationSummary struct {
	VoicePoints      int     `json:"voice_points"`
	CardColor        string  `json:"card_color"`
	WindowMatches    int     `json:"window_matches"`
	EarlyHangupCount int     `json:"early_hangup_count"`
	WindowAIStrikes  int     `json:"window_ai_strikes"`
	CleanRatio       float64 `json:"clean_ratio"`
	DailyRecovery    int     `json:"daily_recovery_applied"`
}

// ClampVoicePoints asegura que los puntos siempre estén en [0, 100].
func ClampVoicePoints(points int) int {
	if points < VoicePointsMin {
		return VoicePointsMin
	}
	if points > VoicePointsMax {
		return VoicePointsMax
	}
	return points
}

// CardColorForPoints clasifica el color de la tarjeta según el puntaje 0–100.
func CardColorForPoints(points int) string {
	p := ClampVoicePoints(points)
	switch {
	case p >= 81:
		return models.VoiceCardGreen
	case p >= 61:
		return models.VoiceCardBlue
	case p >= 41:
		return models.VoiceCardYellow
	case p >= 21:
		return models.VoiceCardOrange
	default:
		return models.VoiceCardRed
	}
}

// ApplyDailyRecovery suma +2 puntos por día transcurrido a usuarios por debajo de 80 (Azul),
// con tope estricto en 80. Desde Azul hacia Verde el usuario debe ganárselo en partida.
func ApplyDailyRecovery(currentPoints int, lastRecoveryAt *time.Time, now time.Time) (newPoints int, recovered int, shouldUpdateTimestamp bool) {
	p := ClampVoicePoints(currentPoints)
	if lastRecoveryAt == nil {
		return p, 0, true
	}
	if p >= VoicePointsRecoveryCap {
		return p, 0, false
	}
	elapsed := now.UTC().Sub(lastRecoveryAt.UTC())
	if elapsed < 24*time.Hour {
		return p, 0, false
	}
	days := int(elapsed / (24 * time.Hour))
	gain := days * VoicePointsDailyRecovery
	target := p + gain
	if target > VoicePointsRecoveryCap {
		target = VoicePointsRecoveryCap
	}
	recovered = target - p
	return target, recovered, recovered > 0
}

// CalculateMatchPointsDelta calcula el cambio de puntos al finalizar o salir de una llamada:
// - Si otros jugadores desconectaron a este usuario -> resta la cantidad de jugadores que lo desconectaron (ej. 83 - 5 = 78).
// - Si la llamada duró < 3:30 min -> remake (0 cambio).
// - Si duró >= 15 min sin strikes de IA ni colgadas de compañeros -> +1 punto.
func CalculateMatchPointsDelta(durationSec int, peersHungUpOnUser int, aiStrikes int) int {
	if peersHungUpOnUser > 0 {
		return -peersHungUpOnUser
	}
	if durationSec < RemakeMaxSeconds {
		return 0
	}
	if durationSec >= FullMatchMinSeconds && aiStrikes == 0 {
		return 1
	}
	return 0
}

// CalculateModerationStrikePenalty devuelve la penalización de puntos por un strike real de IA local.
// El sistema nunca banea: únicamente reduce puntos y pinta la tarjeta de color.
func CalculateModerationStrikePenalty(severity string) int {
	switch severity {
	case "high":
		return -6
	case "low":
		return -2
	default:
		return -4
	}
}

// EvaluateMatchScore calcula el BadScore de una llamada para métricas históricas.
func EvaluateMatchScore(rec *models.VoiceMatchReputation) {
	if rec == nil {
		return
	}
	var score float64
	if rec.PeersHungUpOnUser > 0 {
		score += float64(rec.PeersHungUpOnUser) * 0.5
	}
	if rec.NegativeRatings > 0 {
		score += float64(rec.NegativeRatings) * 0.6
	}
	if rec.AIModerationStrikes > 0 {
		score += float64(rec.AIModerationStrikes) * 1.5
	}
	rec.BadScore = math.Round(score*100) / 100
	rec.IsBadMatch = rec.BadScore >= 1.0
}

// BuildReputationSummary arma el resumen completo combinando el puntaje 0–100 y estadísticas recientes.
func BuildReputationSummary(voicePoints int, records []models.VoiceMatchReputation, dailyRecovered int) ReputationSummary {
	p := ClampVoicePoints(voicePoints)
	summary := ReputationSummary{
		VoicePoints:   p,
		CardColor:     CardColorForPoints(p),
		WindowMatches: len(records),
		CleanRatio:    1.0,
		DailyRecovery: dailyRecovered,
	}
	if len(records) == 0 {
		return summary
	}

	rawBad := 0
	for _, r := range records {
		if r.WasEarlyHangup {
			summary.EarlyHangupCount++
		}
		summary.WindowAIStrikes += r.AIModerationStrikes
		if r.IsBadMatch {
			rawBad++
		}
	}
	clean := float64(len(records)-rawBad) / float64(len(records))
	summary.CleanRatio = math.Round(math.Max(0, clean)*100) / 100
	return summary
}
