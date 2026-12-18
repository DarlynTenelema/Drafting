package middleware

import (
	"backend/internal/auth"
	"backend/internal/config"
	"backend/internal/database"
	"backend/internal/models"
	"context"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/google/uuid"
)

type contextKey string

const UserContextKey contextKey = "user"

const defaultAuthorizedAdminEmail = "0805409802d@gmail.com"

// UserFromContext extrae el usuario autenticado adjunto al contexto de la petición.
func UserFromContext(ctx context.Context) (*models.User, bool) {
	user, ok := ctx.Value(UserContextKey).(*models.User)
	if !ok || user == nil {
		return nil, false
	}
	return user, true
}

func GetUserIDFromContext(ctx context.Context) (uuid.UUID, bool) {
	user, ok := UserFromContext(ctx)
	if !ok {
		return uuid.Nil, false
	}
	return user.ID, true
}

// IsAdminEmail valida si el correo pertenece al administrador autorizado (case-insensitive).
func IsAdminEmail(email string) bool {
	adminEmail := strings.TrimSpace(config.GetEnv("ADMIN_EMAIL", defaultAuthorizedAdminEmail))
	if adminEmail == "" {
		adminEmail = defaultAuthorizedAdminEmail
	}
	return strings.EqualFold(strings.TrimSpace(email), adminEmail)
}

// IsAdminUser unifica la verificación de permisos de administrador en toda la API.
func IsAdminUser(user *models.User) bool {
	if user == nil {
		return false
	}
	return IsAdminEmail(user.Email) || strings.EqualFold(strings.TrimSpace(user.Role), "admin")
}

// AuthenticateToken valida un JWT de sesión contra la base de datos y devuelve el usuario activo.
func AuthenticateToken(sessionToken string) (*models.User, int, string) {
	sessionToken = strings.TrimSpace(sessionToken)
	if sessionToken == "" {
		return nil, http.StatusUnauthorized, "Unauthorized"
	}

	sub, jti, err := auth.ValidateJWT(sessionToken)
	if err != nil {
		return nil, http.StatusUnauthorized, "Unauthorized: invalid token"
	}

	db := database.GetDB()
	if db == nil {
		return nil, http.StatusServiceUnavailable, "Service unavailable"
	}

	var user models.User
	var dbErr error
	if _, errUUID := uuid.Parse(sub); errUUID == nil {
		dbErr = db.Where("id = ?", sub).First(&user).Error
	} else {
		dbErr = db.Where("google_id = ?", sub).First(&user).Error
	}
	if dbErr != nil {
		return nil, http.StatusUnauthorized, "Unauthorized or session expired"
	}

	if user.SessionToken != jti {
		return nil, http.StatusUnauthorized, "Session expired or logged in from another device"
	}

	if user.Banned {
		return nil, http.StatusForbidden, "Tu cuenta ha sido bloqueada por violar las normas de la comunidad."
	}

	return &user, http.StatusOK, ""
}

func IsGlobalFreeTrialActive() bool {
	startStr := config.GetEnv("GLOBAL_FREE_TRIAL_START_DATE", "")
	endStr := config.GetEnv("GLOBAL_FREE_TRIAL_END_DATE", "")
	if endStr == "" {
		return false
	}

	end, err := time.Parse(time.RFC3339, endStr)
	if err != nil {
		log.Printf("GLOBAL_FREE_TRIAL_END_DATE invalid: %v", err)
		return false
	}

	now := time.Now()
	if !now.Before(end) {
		return false
	}

	if startStr == "" {
		return true
	}

	start, err := time.Parse(time.RFC3339, startStr)
	if err != nil {
		log.Printf("GLOBAL_FREE_TRIAL_START_DATE invalid: %v", err)
		return false
	}

	if !start.Before(end) {
		log.Printf("GLOBAL_FREE_TRIAL_START_DATE must be before GLOBAL_FREE_TRIAL_END_DATE")
		return false
	}

	return !now.Before(start)
}

// authenticateBearer valida el encabezado Authorization Bearer y devuelve el usuario activo.
func authenticateBearer(r *http.Request) (*models.User, int, string) {
	authHeader := r.Header.Get("Authorization")
	if authHeader == "" || !strings.HasPrefix(authHeader, "Bearer ") {
		return nil, http.StatusUnauthorized, "Unauthorized"
	}
	return AuthenticateToken(strings.TrimPrefix(authHeader, "Bearer "))
}

func Auth(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		user, status, errMsg := authenticateBearer(r)
		if user == nil {
			http.Error(w, errMsg, status)
			return
		}
		ctx := context.WithValue(r.Context(), UserContextKey, user)
		next.ServeHTTP(w, r.WithContext(ctx))
	})
}

// OptionalAuth adjunta el usuario al contexto si viene un Bearer token válido,
// pero permite continuar como anónimo si no hay token o expiró.
func OptionalAuth(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if user, _, _ := authenticateBearer(r); user != nil {
			ctx := context.WithValue(r.Context(), UserContextKey, user)
			next.ServeHTTP(w, r.WithContext(ctx))
			return
		}
		next.ServeHTTP(w, r)
	})
}

// RequireAdmin restringe la ruta al administrador autorizado (debe usarse después de Auth).
func RequireAdmin(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		user, ok := UserFromContext(r.Context())
		if !ok {
			http.Error(w, "Unauthorized", http.StatusUnauthorized)
			return
		}
		if !IsAdminUser(user) {
			http.Error(w, "Forbidden: admin access required", http.StatusForbidden)
			return
		}
		next.ServeHTTP(w, r)
	})
}
