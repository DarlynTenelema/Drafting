package voice

import (
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

func TestGenerateLiveKitToken(t *testing.T) {
	t.Setenv("LIVEKIT_URL", "wss://example.livekit.cloud")
	t.Setenv("LIVEKIT_API_KEY", "APIkey123")
	t.Setenv("LIVEKIT_API_SECRET", "super-secret-livekit-key-32chars-min")

	tokStr, url, configured, err := GenerateLiveKitToken("wr_room_abc", "user-123", "Sett o no Zed", time.Hour)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if !configured || url != "wss://example.livekit.cloud" || tokStr == "" {
		t.Fatalf("expected valid configured token, got configured=%v url=%q tok=%q", configured, url, tokStr)
	}

	parsed, err := jwt.ParseWithClaims(tokStr, &liveKitClaims{}, func(token *jwt.Token) (any, error) {
		return []byte("super-secret-livekit-key-32chars-min"), nil
	})
	if err != nil || !parsed.Valid {
		t.Fatalf("token failed verification: %v", err)
	}
	claims, ok := parsed.Claims.(*liveKitClaims)
	if !ok {
		t.Fatalf("invalid claims type")
	}
	if claims.Issuer != "APIkey123" || claims.Subject != "user-123" || claims.Name != "Sett o no Zed" {
		t.Fatalf("unexpected standard claims: %+v", claims)
	}
	if !claims.Video.RoomJoin || claims.Video.Room != "wr_room_abc" {
		t.Fatalf("unexpected video grant: %+v", claims.Video)
	}
}
