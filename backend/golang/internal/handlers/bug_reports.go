package handlers

import (
	"encoding/base64"
	"encoding/json"
	"net/http"
	"strings"
	"time"

	"backend/internal/models"

	"github.com/google/uuid"
)

const (
	maxBugReportImages       = 3
	maxBugReportImageBytes   = 2 * 1024 * 1024 // 2MB por imagen decodificada
	maxBugReportRequestBytes = 9 * 1024 * 1024 // ~9MB total JSON
	maxBugReportsPerDay      = 10
)

type SubmitBugReportRequest struct {
	Phase       string   `json:"phase"`
	Description string   `json:"description"`
	Images      []string `json:"images"`
	AppVersion  string   `json:"app_version,omitempty"`
}

type UpdateBugReportStatusRequest struct {
	Status string `json:"status"`
}

type BugReportSummaryDTO struct {
	ID          uuid.UUID `json:"id"`
	UserID      uuid.UUID `json:"user_id"`
	UserEmail   string    `json:"user_email"`
	UserName    string    `json:"user_name"`
	Phase       string    `json:"phase"`
	Description string    `json:"description"`
	ImageCount  int       `json:"image_count"`
	AppVersion  string    `json:"app_version"`
	Status      string    `json:"status"`
	CreatedAt   time.Time `json:"created_at"`
}

type BugReportDetailDTO struct {
	BugReportSummaryDTO
	Images []string `json:"images"`
}

func cleanBase64Image(raw string) (string, bool) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return "", false
	}
	if idx := strings.Index(trimmed, ","); idx != -1 && strings.HasPrefix(strings.ToLower(trimmed[:idx]), "data:image/") {
		trimmed = strings.TrimSpace(trimmed[idx+1:])
	}
	decoded, err := base64.StdEncoding.DecodeString(trimmed)
	if err != nil || len(decoded) == 0 || len(decoded) > maxBugReportImageBytes {
		return "", false
	}
	return trimmed, true
}

// SubmitSystemBugReport permite a cualquier usuario autenticado enviar de 1 a 3 capturas
// cuando el sistema se equivoca o ocurre algo inesperado durante el draft.
func SubmitSystemBugReport(w http.ResponseWriter, r *http.Request) {
	user, ok := requireUser(w, r)
	if !ok {
		return
	}
	db, ok := requireDB(w)
	if !ok {
		return
	}

	var req SubmitBugReportRequest
	if err := decodeJSONLimited(w, r, &req, maxBugReportRequestBytes); err != nil {
		writeJSONError(w, http.StatusBadRequest, "Formato de reporte inválido o archivos demasiado grandes.")
		return
	}

	if len(req.Images) == 0 {
		writeJSONError(w, http.StatusBadRequest, "Adjunta al menos una captura de pantalla.")
		return
	}
	if len(req.Images) > maxBugReportImages {
		writeJSONError(w, http.StatusBadRequest, "Puedes adjuntar un máximo de 3 capturas por reporte.")
		return
	}

	// Rate limit diario sencillo por usuario para evitar spam
	since := time.Now().UTC().Add(-24 * time.Hour)
	var recentCount int64
	db.Model(&models.SystemBugReport{}).
		Where("user_id = ? AND created_at >= ?", user.ID, since).
		Count(&recentCount)
	if recentCount >= maxBugReportsPerDay {
		writeJSONError(w, http.StatusTooManyRequests, "Has alcanzado el límite diario de reportes. Intenta nuevamente mañana.")
		return
	}

	cleanedImages := make([]string, 0, len(req.Images))
	for _, img := range req.Images {
		cleaned, valid := cleanBase64Image(img)
		if !valid {
			writeJSONError(w, http.StatusBadRequest, "Una de las capturas no es válida o supera los 2MB.")
			return
		}
		cleanedImages = append(cleanedImages, cleaned)
	}

	imagesBytes, err := json.Marshal(cleanedImages)
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, "Error procesando las capturas.")
		return
	}

	phase := strings.TrimSpace(req.Phase)
	if phase == "" {
		phase = "Otro"
	}
	if len(phase) > 80 {
		phase = phase[:80]
	}

	description := strings.TrimSpace(req.Description)
	if len(description) > 1500 {
		description = description[:1500]
	}

	appVersion := strings.TrimSpace(req.AppVersion)
	if len(appVersion) > 40 {
		appVersion = appVersion[:40]
	}

	report := models.SystemBugReport{
		ID:          uuid.New(),
		UserID:      user.ID,
		UserEmail:   user.Email,
		UserName:    user.Username,
		Phase:       phase,
		Description: description,
		ImagesJSON:  string(imagesBytes),
		ImageCount:  len(cleanedImages),
		AppVersion:  appVersion,
		Status:      "pending",
	}

	if err := db.Create(&report).Error; err != nil {
		writeJSONError(w, http.StatusInternalServerError, "No se pudo guardar el reporte. Intenta de nuevo.")
		return
	}

	writeJSON(w, http.StatusCreated, map[string]any{
		"id":      report.ID,
		"status":  report.Status,
		"message": "Reporte enviado correctamente. ¡Gracias por ayudarnos a mejorar Drafting!",
	})
}

// AdminListBugReports lista los reportes más recientes (sin payload pesado de imágenes) para el desarrollador.
func AdminListBugReports(w http.ResponseWriter, r *http.Request) {
	if _, ok := requireAdmin(w, r); !ok {
		return
	}
	db, ok := requireDB(w)
	if !ok {
		return
	}

	statusFilter := strings.TrimSpace(r.URL.Query().Get("status"))
	query := db.Model(&models.SystemBugReport{}).
		Select("id, user_id, user_email, user_name, phase, description, image_count, app_version, status, created_at").
		Order("created_at DESC").
		Limit(60)

	if statusFilter != "" && statusFilter != "all" {
		query = query.Where("status = ?", statusFilter)
	}

	var reports []models.SystemBugReport
	if err := query.Find(&reports).Error; err != nil {
		writeJSONError(w, http.StatusInternalServerError, "Error cargando reportes.")
		return
	}

	out := make([]BugReportSummaryDTO, 0, len(reports))
	for _, rep := range reports {
		out = append(out, BugReportSummaryDTO{
			ID:          rep.ID,
			UserID:      rep.UserID,
			UserEmail:   rep.UserEmail,
			UserName:    rep.UserName,
			Phase:       rep.Phase,
			Description: rep.Description,
			ImageCount:  rep.ImageCount,
			AppVersion:  rep.AppVersion,
			Status:      rep.Status,
			CreatedAt:   rep.CreatedAt,
		})
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"reports": out,
	})
}

// AdminGetBugReportDetail devuelve un reporte completo incluyendo sus capturas en base64.
func AdminGetBugReportDetail(w http.ResponseWriter, r *http.Request) {
	if _, ok := requireAdmin(w, r); !ok {
		return
	}
	db, ok := requireDB(w)
	if !ok {
		return
	}
	id, ok := parseUUIDParam(w, r, "id", "ID de reporte inválido")
	if !ok {
		return
	}

	var rep models.SystemBugReport
	if err := db.Where("id = ?", id).First(&rep).Error; err != nil {
		writeJSONError(w, http.StatusNotFound, "Reporte no encontrado.")
		return
	}

	var images []string
	if strings.TrimSpace(rep.ImagesJSON) != "" {
		_ = json.Unmarshal([]byte(rep.ImagesJSON), &images)
	}

	writeJSON(w, http.StatusOK, BugReportDetailDTO{
		BugReportSummaryDTO: BugReportSummaryDTO{
			ID:          rep.ID,
			UserID:      rep.UserID,
			UserEmail:   rep.UserEmail,
			UserName:    rep.UserName,
			Phase:       rep.Phase,
			Description: rep.Description,
			ImageCount:  rep.ImageCount,
			AppVersion:  rep.AppVersion,
			Status:      rep.Status,
			CreatedAt:   rep.CreatedAt,
		},
		Images: images,
	})
}

// AdminUpdateBugReportStatus actualiza el estado de un reporte (pending, reviewed, resolved).
func AdminUpdateBugReportStatus(w http.ResponseWriter, r *http.Request) {
	if _, ok := requireAdmin(w, r); !ok {
		return
	}
	db, ok := requireDB(w)
	if !ok {
		return
	}
	id, ok := parseUUIDParam(w, r, "id", "ID de reporte inválido")
	if !ok {
		return
	}

	var req UpdateBugReportStatusRequest
	if err := decodeJSON(r, &req); err != nil {
		writeJSONError(w, http.StatusBadRequest, "Solicitud inválida.")
		return
	}

	status := strings.ToLower(strings.TrimSpace(req.Status))
	if status != "pending" && status != "reviewed" && status != "resolved" {
		writeJSONError(w, http.StatusBadRequest, "Estado inválido (usa pending, reviewed o resolved).")
		return
	}

	res := db.Model(&models.SystemBugReport{}).Where("id = ?", id).Update("status", status)
	if res.Error != nil {
		writeJSONError(w, http.StatusInternalServerError, "No se pudo actualizar el estado.")
		return
	}
	if res.RowsAffected == 0 {
		writeJSONError(w, http.StatusNotFound, "Reporte no encontrado.")
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"id":     id,
		"status": status,
	})
}

// AdminDeleteBugReport elimina un reporte y sus capturas de la base de datos.
func AdminDeleteBugReport(w http.ResponseWriter, r *http.Request) {
	if _, ok := requireAdmin(w, r); !ok {
		return
	}
	db, ok := requireDB(w)
	if !ok {
		return
	}
	id, ok := parseUUIDParam(w, r, "id", "ID de reporte inválido")
	if !ok {
		return
	}

	if err := db.Where("id = ?", id).Delete(&models.SystemBugReport{}).Error; err != nil {
		writeJSONError(w, http.StatusInternalServerError, "No se pudo eliminar el reporte.")
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"deleted": true,
		"id":      id,
	})
}
