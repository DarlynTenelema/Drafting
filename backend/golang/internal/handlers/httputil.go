package handlers

import (
	"backend/internal/middleware"
	"backend/internal/models"
	"encoding/json"
	"net/http"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
)

// writeJSON escribe una respuesta JSON estándar con el código HTTP indicado.
func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	if status != http.StatusOK {
		w.WriteHeader(status)
	}
	_ = json.NewEncoder(w).Encode(payload)
}

// decodeJSON decodifica el cuerpo JSON de una petición en dst.
func decodeJSON(r *http.Request, dst any) error {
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
