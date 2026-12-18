package handlers

import (
	"backend/internal/database"
	"backend/internal/middleware"
	"backend/internal/models"
	"backend/internal/utils"
	"encoding/json"
	"net/http"
	"strings"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// writeJSON escribe una respuesta JSON estándar con el código HTTP indicado.
func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	if status != http.StatusOK {
		w.WriteHeader(status)
	}
	_ = json.NewEncoder(w).Encode(payload)
}

// writeJSONError escribe un error JSON estándar {"error": msg} con Content-Type correcto.
func writeJSONError(w http.ResponseWriter, status int, msg string) {
	writeJSON(w, status, map[string]string{"error": msg})
}

// decodeJSON decodifica el cuerpo JSON de una petición en dst.
func decodeJSON(r *http.Request, dst any) error {
	return json.NewDecoder(r.Body).Decode(dst)
}

// decodeJSONLimited aplica un límite máximo de bytes al cuerpo antes de decodificar JSON.
func decodeJSONLimited(w http.ResponseWriter, r *http.Request, dst any, maxBytes int64) error {
	if maxBytes > 0 {
		r.Body = http.MaxBytesReader(w, r.Body, maxBytes)
	}
	return json.NewDecoder(r.Body).Decode(dst)
}

// requireUser obtiene el usuario autenticado del contexto o responde 401.
func requireUser(w http.ResponseWriter, r *http.Request) (*models.User, bool) {
	user, ok := middleware.UserFromContext(r.Context())
	if !ok {
		http.Error(w, "Unauthorized", http.StatusUnauthorized)
		return nil, false
	}
	return user, true
}

// requireAdmin obtiene el usuario autenticado y valida permisos de administrador o responde 401/403.
func requireAdmin(w http.ResponseWriter, r *http.Request) (*models.User, bool) {
	user, ok := requireUser(w, r)
	if !ok {
		return nil, false
	}
	if !middleware.IsAdminUser(user) {
		writeJSONError(w, http.StatusForbidden, "Forbidden: admin access required")
		return nil, false
	}
	return user, true
}

// requireDB obtiene la conexión GORM activa o responde 503 si no está disponible.
func requireDB(w http.ResponseWriter) (*gorm.DB, bool) {
	db := database.GetDB()
	if db == nil {
		writeJSONError(w, http.StatusServiceUnavailable, "Database not initialized")
		return nil, false
	}
	return db, true
}

// parseUUIDParam extrae y valida un parámetro UUID de la ruta chi o responde 400.
func parseUUIDParam(w http.ResponseWriter, r *http.Request, param, errMsg string) (uuid.UUID, bool) {
	id, err := uuid.Parse(chi.URLParam(r, param))
	if err != nil {
		if errMsg == "" {
			errMsg = "ID inválido"
		}
		http.Error(w, errMsg, http.StatusBadRequest)
		return uuid.Nil, false
	}
	return id, true
}

// resolveRequestLanguage normaliza el idioma desde un parámetro explícito, query ?lang= o Accept-Language.
func resolveRequestLanguage(r *http.Request, explicitLang string) string {
	if strings.TrimSpace(explicitLang) != "" {
		return utils.NormalizeLanguage(explicitLang)
	}
	if r != nil {
		if q := strings.TrimSpace(r.URL.Query().Get("lang")); q != "" {
			return utils.NormalizeLanguage(q)
		}
		if hdr := strings.TrimSpace(r.Header.Get("Accept-Language")); hdr != "" {
			return utils.NormalizeLanguage(hdr)
		}
	}
	return "es"
}
