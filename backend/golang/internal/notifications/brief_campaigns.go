package notifications

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"
)

// BriefCampaignNotification representa una notificación push de Brief (recurrente mensual o reto semanal).
type BriefCampaignNotification struct {
	Type           string `json:"type"`            // "brief_challenge" | "brief_upload"
	Kind           string `json:"kind"`            // "weekly_challenge" | "monthly_recurring"
	Title          string `json:"title"`
	Body           string `json:"body"`
	ChallengeID    string `json:"challenge_id,omitempty"`
	ChallengeTag   string `json:"challenge_tag,omitempty"`
	ChallengeTitle string `json:"challenge_title,omitempty"`
}

// MonthlyRecurringBriefNotifications se repiten todos los meses (monetización, tráfico a redes, viralidad).
var MonthlyRecurringBriefNotifications = []BriefCampaignNotification{
	{
		Type:  "brief_upload",
		Kind:  "monthly_recurring",
		Title: "🚀 Sube tu primer video en Drafting",
		Body:  "Comparte una jugada corta o un momento de tu día en Brief y empieza a hacerte notar.",
	},
	{
		Type:  "brief_upload",
		Kind:  "monthly_recurring",
		Title: "📣 Haz que más gente te conozca",
		Body:  "Vincula tu TikTok, Twitch o YouTube: ponemos un botón directo a tu canal en cada Brief.",
	},
	{
		Type:  "brief_upload",
		Kind:  "monthly_recurring",
		Title: "💰 Gana $1.00 USD por cada 1,000 visualizaciones en Brief",
		Body:  "Tus jugadas cortas pueden hacerse virales y generar dinero real dentro de Drafting.",
	},
	{
		Type:  "brief_upload",
		Kind:  "monthly_recurring",
		Title: "🔥 ¿Tu jugada puede ser tendencia hoy?",
		Body:  "Miles de invocadores ven Brief cada semana. Sube un clip de 5 a 60s y destaca.",
	},
}

// WeeklyChallengeBriefNotifications rota por semana del mes para mantener tendencia fresca.
var WeeklyChallengeBriefNotifications = []BriefCampaignNotification{
	{
		Type:           "brief_challenge",
		Kind:           "weekly_challenge",
		Title:          "🐉 Reto de hoy: La mejor robada de Barón",
		Body:           "¿Tienes un smite imposible? Súbelo a Brief y hazte viral.",
		ChallengeID:    "w1_d1_baron",
		ChallengeTag:   "robodebaron",
		ChallengeTitle: "La mejor robada de Barón que has tenido",
	},
	{
		Type:           "brief_challenge",
		Kind:           "weekly_challenge",
		Title:          "🔄 Reto de hoy: ¿Remontada épica?",
		Body:           "Cuando el nexo estaba a 1 golpe y ganaron. Muéstrala en Brief.",
		ChallengeID:    "w1_d2_comeback",
		ChallengeTag:   "remontada",
		ChallengeTitle: "¿Remontada épica?",
	},
	{
		Type:           "brief_challenge",
		Kind:           "weekly_challenge",
		Title:          "🎥 Reto de hoy: Un día como jugador de LoL",
		Body:           "Grábate 15s de tu día jugando, súbelo a Brief y aumenta tus seguidores en redes.",
		ChallengeID:    "w1_d3_day_in_life",
		ChallengeTag:   "undiacomololero",
		ChallengeTitle: "Un día como jugador de LoL",
	},
	{
		Type:           "brief_challenge",
		Kind:           "weekly_challenge",
		Title:          "⚡ Reto de hoy: Tu mejor outplay 1v2 o 1v3",
		Body:           "Presume tus mecánicas cuando te gankearon y saliste vivo.",
		ChallengeID:    "w1_d4_outplay",
		ChallengeTag:   "outplay",
		ChallengeTitle: "Tu mejor outplay 1v2 o 1v3",
	},
	{
		Type:           "brief_challenge",
		Kind:           "weekly_challenge",
		Title:          "🖥️ Reto de hoy: ¿Dónde juegas? Muestra tu setup",
		Body:           "Graba tu rincón gamer y conecta tu TikTok o Twitch en Brief.",
		ChallengeID:    "w1_d6_setup",
		ChallengeTag:   "misetup",
		ChallengeTitle: "¿Dónde juegas? Muestra tu setup",
	},
}

// IsBriefNotificationAllowedDay valida la regla de producción:
// Solo Lunes, Miércoles y Viernes (Sábado y Domingo de descanso total).
func IsBriefNotificationAllowedDay(t time.Time) bool {
	switch t.Weekday() {
	case time.Monday, time.Wednesday, time.Friday:
		return true
	default:
		return false
	}
}

// SundayReplacementBriefNotifications son las notificaciones reservadas de Domingo
// que entran como reemplazo cuando la cola principal ya completó su rotación.
var SundayReplacementBriefNotifications = []BriefCampaignNotification{
	{
		Type:           "brief_challenge",
		Kind:           "sunday_replacement",
		Title:          "🏆 Reto especial: Pentakill o jugada de la semana",
		Body:           "Sube el clip del que más orgulloso estés y compite por hacerte viral en Brief.",
		ChallengeID:    "w1_d7_pentakill",
		ChallengeTag:   "pentakill",
		ChallengeTitle: "Pentakill o jugada de la semana",
	},
	{
		Type:           "brief_challenge",
		Kind:           "sunday_replacement",
		Title:          "🎙️ Reto especial: Convénceme de jugar tu main en 15s",
		Body:           "Habla a cámara o muestra una jugada explicando por qué tu main está roto.",
		ChallengeID:    "w2_d7_main_pitch",
		ChallengeTag:   "mimain",
		ChallengeTitle: "Convénceme de jugar tu main en 15s",
	},
	{
		Type:           "brief_challenge",
		Kind:           "sunday_replacement",
		Title:          "🌟 Reto especial: Tu clip más viral del mes",
		Body:           "Sube tu mejor jugada, lleva tráfico directo a tus redes y gana $1.00 USD por cada 1,000 vistas.",
		ChallengeID:    "w3_d7_highlight",
		ChallengeTag:   "tendencia",
		ChallengeTitle: "Tu clip más viral del mes",
	},
	{
		Type:           "brief_challenge",
		Kind:           "sunday_replacement",
		Title:          "🚀 Reto especial: Preséntate a la comunidad de Drafting",
		Body:           "Di qué rol juegas, vincula tu canal y suma nuevos seguidores hoy en Brief.",
		ChallengeID:    "w4_d7_showcase",
		ChallengeTag:   "comunidad",
		ChallengeTitle: "Preséntate a la comunidad de Drafting",
	},
}

// SendBriefCampaignToAllUsers envía una notificación de campaña Brief (reto o recurrente) al tópico all_users.
func SendBriefCampaignToAllUsers(campaign BriefCampaignNotification) error {
	if err := initFCMClient(); err != nil {
		return err
	}

	msgType := strings.TrimSpace(campaign.Type)
	if msgType == "" {
		msgType = "brief_challenge"
	}

	data := map[string]string{
		"type":            msgType,
		"kind":            campaign.Kind,
		"title":           campaign.Title,
		"body":            campaign.Body,
		"challenge_id":    campaign.ChallengeID,
		"challenge_tag":   campaign.ChallengeTag,
		"challenge_title": campaign.ChallengeTitle,
		"open_upload":     "true",
		"timestamp":       time.Now().UTC().Format(time.RFC3339),
	}

	payload := fcmPayload{
		Message: fcmMessage{
			Topic: "all_users",
			Notification: &fcmNotification{
				Title: campaign.Title,
				Body:  campaign.Body,
			},
			Data: data,
			Android: &fcmAndroid{
				Priority: "high",
				Notification: &fcmAndroidNotification{
					ChannelID:            "DraftingLiveEventsChannel",
					DefaultSound:         true,
					NotificationPriority: "PRIORITY_MAX",
				},
			},
		},
	}

	bodyBytes, err := json.Marshal(payload)
	if err != nil {
		return err
	}

	endpoint := fmt.Sprintf("https://fcm.googleapis.com/v1/projects/%s/messages:send", fcmProjectID)
	req, err := http.NewRequest(http.MethodPost, endpoint, bytes.NewReader(bodyBytes))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json; charset=UTF-8")

	resp, err := fcmClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		respBytes, _ := io.ReadAll(resp.Body)
		return fmt.Errorf("FCM Brief campaign error (%d): %s", resp.StatusCode, string(respBytes))
	}

	slog.Info("Notificación Brief enviada a all_users", "kind", campaign.Kind, "title", campaign.Title)
	return nil
}
