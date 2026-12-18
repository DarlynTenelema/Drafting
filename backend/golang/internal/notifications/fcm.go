package notifications

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"golang.org/x/oauth2/google"
)

var (
	fcmClient     *http.Client
	fcmProjectID  string
	fcmInitOnce   sync.Once
	fcmInitError  error
)

type serviceAccountJSON struct {
	ProjectID string `json:"project_id"`
}

func initFCMClient() error {
	fcmInitOnce.Do(func() {
		var credentialsBytes []byte

		// 1. Intentar leer desde variable de entorno en bruto (Ideal para Railway)
		rawEnv := strings.TrimSpace(os.Getenv("FIREBASE_CREDENTIALS_JSON"))
		if rawEnv != "" {
			credentialsBytes = []byte(rawEnv)
		}

		// 2. Intentar leer desde archivo especificado en entorno
		if len(credentialsBytes) == 0 {
			filePath := strings.TrimSpace(os.Getenv("FIREBASE_CREDENTIALS_FILE"))
			if filePath != "" {
				if b, err := os.ReadFile(filePath); err == nil {
					credentialsBytes = b
				}
			}
		}

		// 3. Fallbacks de archivos locales ignorados en Git
		if len(credentialsBytes) == 0 {
			candidatePaths := []string{
				"firebase-credentials.json",
				"internal/notifications/firebase-credentials.json",
				"../firebase-credentials.json",
			}
			for _, p := range candidatePaths {
				if b, err := os.ReadFile(p); err == nil {
					credentialsBytes = b
					break
				}
			}
		}

		if len(credentialsBytes) == 0 {
			fcmInitError = fmt.Errorf("no se encontraron credenciales de Firebase (FIREBASE_CREDENTIALS_JSON o firebase-credentials.json)")
			slog.Warn("FCM no configurado aún", "error", fcmInitError)
			return
		}

		var sa serviceAccountJSON
		if err := json.Unmarshal(credentialsBytes, &sa); err != nil || sa.ProjectID == "" {
			fcmInitError = fmt.Errorf("credenciales de Firebase no contienen un project_id válido: %v", err)
			return
		}
		fcmProjectID = sa.ProjectID

		jwtConfig, err := google.JWTConfigFromJSON(credentialsBytes, "https://www.googleapis.com/auth/firebase.messaging")
		if err != nil {
			fcmInitError = fmt.Errorf("error construyendo JWT OAuth2 para FCM: %w", err)
			return
		}

		fcmClient = jwtConfig.Client(context.Background())
		slog.Info("FCM Push Notifications inicializado correctamente", "project_id", fcmProjectID)
	})

	return fcmInitError
}

type fcmPayload struct {
	Message fcmMessage `json:"message"`
}

type fcmMessage struct {
	Topic        string            `json:"topic,omitempty"`
	Token        string            `json:"token,omitempty"`
	Notification *fcmNotification  `json:"notification,omitempty"`
	Data         map[string]string `json:"data,omitempty"`
	Android      *fcmAndroid       `json:"android,omitempty"`
}

type fcmNotification struct {
	Title string `json:"title"`
	Body  string `json:"body"`
}

type fcmAndroid struct {
	Priority     string                 `json:"priority"`
	Notification *fcmAndroidNotification `json:"notification,omitempty"`
}

type fcmAndroidNotification struct {
	ChannelID            string `json:"channel_id"`
	DefaultSound         bool   `json:"default_sound"`
	NotificationPriority string `json:"notification_priority"`
}

// sendFCMMessage centraliza la serialización, timeout y envío HTTP contra Firebase Cloud Messaging v1.
func sendFCMMessage(ctx context.Context, msg fcmMessage, label string) error {
	if err := initFCMClient(); err != nil {
		return err
	}
	if fcmClient == nil || fcmProjectID == "" {
		return fmt.Errorf("FCM client no inicializado")
	}

	if _, hasDeadline := ctx.Deadline(); !hasDeadline {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(ctx, 10*time.Second)
		defer cancel()
	}

	bodyBytes, err := json.Marshal(fcmPayload{Message: msg})
	if err != nil {
		return fmt.Errorf("error codificando payload FCM (%s): %w", label, err)
	}

	endpoint := fmt.Sprintf("https://fcm.googleapis.com/v1/projects/%s/messages:send", fcmProjectID)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(bodyBytes))
	if err != nil {
		return fmt.Errorf("error creando solicitud HTTP FCM (%s): %w", label, err)
	}
	req.Header.Set("Content-Type", "application/json; charset=UTF-8")

	resp, err := fcmClient.Do(req)
	if err != nil {
		return fmt.Errorf("error enviando push FCM (%s): %w", label, err)
	}
	defer resp.Body.Close()

	respBytes, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("FCM (%s) respondió %d: %s", label, resp.StatusCode, string(respBytes))
	}

	slog.Info("Push Notification enviada vía FCM", "label", label, "status", resp.Status)
	return nil
}

// SendLiveStreamPush despacha un mensaje push masivo e instantáneo al tópico 'live_events'
func SendLiveStreamPush(title, body, actionURL, platform string, isLive bool) error {
	if title == "" {
		title = "🔴 ¡Drafting está en Directo!"
	}
	if body == "" {
		body = "Toca para unirte a la transmisión en vivo ahora mismo."
	}

	msg := fcmMessage{
		Topic: "live_events",
		Notification: &fcmNotification{
			Title: title,
			Body:  body,
		},
		Data: map[string]string{
			"title":      title,
			"subtitle":   body,
			"action_url": actionURL,
			"platform":   platform,
			"is_live":    fmt.Sprintf("%t", isLive),
		},
		Android: &fcmAndroid{
			Priority: "HIGH",
			Notification: &fcmAndroidNotification{
				ChannelID:            "DraftingLiveEventsChannel",
				DefaultSound:         true,
				NotificationPriority: "PRIORITY_MAX",
			},
		},
	}

	go func() {
		if err := sendFCMMessage(context.Background(), msg, "live_events"); err != nil {
			slog.Warn("FCM SendLiveStreamPush falló", "error", err)
		}
	}()
	return nil
}

// SendIosLaunchCampaignPush envía una notificación push de campaña "Salida a iOS"
// únicamente al tópico 'ios_launch_campaign' (usuarios que aún no han donado).
func SendIosLaunchCampaignPush(title, body string) error {
	if title == "" {
		title = "🚀 Ayúdanos a llevar Drafting a iOS"
	}
	if body == "" {
		body = "Apoya con solo $0.99 y llévate 2 meses gratis + Aro Azul Brillante al instante."
	}

	msg := fcmMessage{
		Topic: "ios_launch_campaign",
		Notification: &fcmNotification{
			Title: title,
			Body:  body,
		},
		Data: map[string]string{
			"type":  "ios_launch_campaign",
			"title": title,
			"body":  body,
		},
		Android: &fcmAndroid{
			Priority: "HIGH",
			Notification: &fcmAndroidNotification{
				ChannelID:            "DraftingLiveEventsChannel",
				DefaultSound:         true,
				NotificationPriority: "PRIORITY_MAX",
			},
		},
	}

	go func() {
		if err := sendFCMMessage(context.Background(), msg, "ios_launch_campaign"); err != nil {
			slog.Warn("FCM SendIosLaunchCampaignPush falló", "error", err)
		}
	}()
	return nil
}

// SendVoiceInvitePush envía una notificación push de alta prioridad a un dispositivo específico
// cuando un compañero de draft lo invita a una llamada de voz y no tiene el WebSocket abierto.
func SendVoiceInvitePush(deviceToken, roomID, hostNickname, hostCardColor string) {
	deviceToken = strings.TrimSpace(deviceToken)
	if deviceToken == "" {
		return
	}

	msg := fcmMessage{
		Token: deviceToken,
		Notification: &fcmNotification{
			Title: "🎙️ Invitación de Voz en Draft",
			Body:  fmt.Sprintf("%s quiere coordinar la partida por voz contigo.", hostNickname),
		},
		Data: map[string]string{
			"type":            "voice_invite",
			"room_id":         roomID,
			"host_nickname":   hostNickname,
			"host_card_color": hostCardColor,
		},
		Android: &fcmAndroid{
			Priority: "HIGH",
			Notification: &fcmAndroidNotification{
				ChannelID:            "DraftingVoicePingChannel",
				DefaultSound:         true,
				NotificationPriority: "PRIORITY_MAX",
			},
		},
	}

	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		if err := sendFCMMessage(ctx, msg, "voice_invite"); err != nil {
			slog.Warn("Error enviando push de invitación de voz", "error", err)
		}
	}()
}

// SendBriefInteractionPush envía una notificación push inteligente a un dispositivo específico
// por interacciones en Brief (like, comentario, respuesta, guardado, seguidor o hito de vistas).
func SendBriefInteractionPush(deviceToken, interactionType, title, body, reelID, actorID string) {
	deviceToken = strings.TrimSpace(deviceToken)
	if deviceToken == "" {
		return
	}

	msg := fcmMessage{
		Token: deviceToken,
		Notification: &fcmNotification{
			Title: title,
			Body:  body,
		},
		Data: map[string]string{
			"type":             "brief_interaction",
			"interaction_type": interactionType,
			"reel_id":          reelID,
			"actor_id":         actorID,
			"title":            title,
			"body":             body,
		},
		Android: &fcmAndroid{
			Priority: "HIGH",
			Notification: &fcmAndroidNotification{
				ChannelID:            "DraftingBriefTrendsChannel",
				DefaultSound:         true,
				NotificationPriority: "PRIORITY_HIGH",
			},
		},
	}

	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		if err := sendFCMMessage(ctx, msg, "brief_interaction"); err != nil {
			slog.Warn("Error enviando push de interacción Brief", "error", err)
		}
	}()
}


