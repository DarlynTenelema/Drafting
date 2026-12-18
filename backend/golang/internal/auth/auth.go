package auth

import (
	"context"
	"errors"
	"fmt"
	"time"

	"backend/internal/config"
	"backend/internal/utils"

	jwt "github.com/golang-jwt/jwt/v5"
	"github.com/google/uuid"
	"google.golang.org/api/idtoken"
)

const jwtIssuer = "drafting-api"

type GoogleClaims struct {
	GoogleID string
	Email    string
	Name     string
	Picture  string
}

// TokenService define el contrato para verificación de tokens externos y emisión/validación de JWT.
type TokenService interface {
	VerifyGoogleToken(ctx context.Context, token string) (*GoogleClaims, error)
	GenerateJWT(subject string, ttl time.Duration) (string, string, error)
	ValidateJWT(tokenStr string) (string, string, error)
}

// Service implementa TokenService leyendo configuración desde variables de entorno.
type Service struct{}

// DefaultService es la instancia por defecto reutilizada por los helpers de paquete.
var DefaultService TokenService = &Service{}

func (s *Service) VerifyGoogleToken(ctx context.Context, token string) (*GoogleClaims, error) {
	clientID := config.GetEnv("GOOGLE_CLIENT_ID", "")
	if clientID == "" {
		return nil, errors.New("GOOGLE_CLIENT_ID is not configured")
	}

	payload, err := idtoken.Validate(ctx, token, clientID)
	if err != nil {
		return nil, err
	}

	claims := &GoogleClaims{
		GoogleID: payload.Subject,
	}

	if email, ok := payload.Claims["email"].(string); ok {
		claims.Email = email
	}
	if name, ok := payload.Claims["name"].(string); ok {
		claims.Name = name
	}
	if picture, ok := payload.Claims["picture"].(string); ok {
		claims.Picture = utils.TruncateRunes(picture, 255)
	}

	return claims, nil
}

// GenerateJWT creates a signed JWT for the given subject and returns the token and jti.
func (s *Service) GenerateJWT(subject string, ttl time.Duration) (string, string, error) {
	secret := config.GetEnv("JWT_SECRET", "")
	if secret == "" {
		return "", "", fmt.Errorf("JWT_SECRET is not configured")
	}

	jti := uuid.New().String()
	now := time.Now()
	claims := jwt.MapClaims{
		"sub": subject,
		"jti": jti,
		"iat": now.Unix(),
		"exp": now.Add(ttl).Unix(),
		"iss": jwtIssuer,
	}

	token := jwt.NewWithClaims(jwt.SigningMethodHS256, claims)
	signed, err := token.SignedString([]byte(secret))
	if err != nil {
		return "", "", err
	}
	return signed, jti, nil
}

// ValidateJWT parses and validates a JWT, returning the subject and jti.
func (s *Service) ValidateJWT(tokenStr string) (string, string, error) {
	secret := config.GetEnv("JWT_SECRET", "")
	if secret == "" {
		return "", "", fmt.Errorf("JWT_SECRET is not configured")
	}

	token, err := jwt.Parse(tokenStr, func(t *jwt.Token) (interface{}, error) {
		if _, ok := t.Method.(*jwt.SigningMethodHMAC); !ok {
			return nil, fmt.Errorf("unexpected signing method: %v", t.Header["alg"])
		}
		return []byte(secret), nil
	}, jwt.WithIssuer(jwtIssuer))
	if err != nil {
		return "", "", err
	}

	if claims, ok := token.Claims.(jwt.MapClaims); ok && token.Valid {
		sub, _ := claims["sub"].(string)
		jti, _ := claims["jti"].(string)
		if sub == "" {
			return "", "", fmt.Errorf("invalid token: missing subject")
		}
		return sub, jti, nil
	}
	return "", "", fmt.Errorf("invalid token")
}

// Wrappers de compatibilidad hacia atrás para los llamadores existentes.
func VerifyGoogleToken(ctx context.Context, token string) (*GoogleClaims, error) {
	return DefaultService.VerifyGoogleToken(ctx, token)
}

func GenerateJWT(googleID string, ttl time.Duration) (string, string, error) {
	return DefaultService.GenerateJWT(googleID, ttl)
}

func ValidateJWT(tokenStr string) (string, string, error) {
	return DefaultService.ValidateJWT(tokenStr)
}
