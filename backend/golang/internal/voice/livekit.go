package voice

import (
	"errors"
	"strings"
	"time"

	"backend/internal/config"

	"github.com/golang-jwt/jwt/v5"
)

// LiveKitVideoGrant representa los permisos estándar de sala en LiveKit JWT.
type LiveKitVideoGrant struct {
	RoomJoin       bool   `json:"roomJoin,omitempty"`
	Room           string `json:"room,omitempty"`
	CanPublish     *bool  `json:"canPublish,omitempty"`
	CanSubscribe   *bool  `json:"canSubscribe,omitempty"`
	CanPublishData *bool  `json:"canPublishData,omitempty"`
}

type liveKitClaims struct {
	Name  string            `json:"name,omitempty"`
	Video LiveKitVideoGrant `json:"video"`
	jwt.RegisteredClaims
}

// LiveKitConfig devuelve la configuración de LiveKit leída desde variables de entorno.
func LiveKitConfig() (url, apiKey, apiSecret string, configured bool) {
	url = strings.TrimSpace(config.GetEnv("LIVEKIT_URL", ""))
	apiKey = strings.TrimSpace(config.GetEnv("LIVEKIT_API_KEY", ""))
	apiSecret = strings.TrimSpace(config.GetEnv("LIVEKIT_API_SECRET", ""))
	return url, apiKey, apiSecret, url != "" && apiKey != "" && apiSecret != ""
}

// GenerateLiveKitToken firma un JWT HS256 compatible con LiveKit Cloud / Self-Hosted
// sin requerir dependencias externas adicionales.
func GenerateLiveKitToken(roomName, identity, displayName string, ttl time.Duration) (tokenStr string, serverURL string, configured bool, err error) {
	serverURL, apiKey, apiSecret, configured := LiveKitConfig()
	if !configured {
		return "", serverURL, false, nil
	}
	if strings.TrimSpace(roomName) == "" || strings.TrimSpace(identity) == "" {
		return "", serverURL, true, errors.New("roomName e identity son obligatorios")
	}
	if ttl <= 0 {
		ttl = 2 * time.Hour
	}

	now := time.Now().UTC()
	allow := true
	claims := liveKitClaims{
		Name: displayName,
		Video: LiveKitVideoGrant{
			RoomJoin:       true,
			Room:           roomName,
			CanPublish:     &allow,
			CanSubscribe:   &allow,
			CanPublishData: &allow,
		},
		RegisteredClaims: jwt.RegisteredClaims{
			Issuer:    apiKey,
			Subject:   identity,
			IssuedAt:  jwt.NewNumericDate(now),
			NotBefore: jwt.NewNumericDate(now.Add(-5 * time.Second)),
			ExpiresAt: jwt.NewNumericDate(now.Add(ttl)),
		},
	}

	tok := jwt.NewWithClaims(jwt.SigningMethodHS256, claims)
	signed, err := tok.SignedString([]byte(apiSecret))
	if err != nil {
		return "", serverURL, true, err
	}
	return signed, serverURL, true, nil
}
