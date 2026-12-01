package handlers

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"time"

	"backend/internal/database"
	"backend/internal/middleware"
	"backend/internal/models"
	"backend/internal/moderation"
	"backend/internal/storage"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
)

type PresignUploadRequest struct {
	Filename        string `json:"filename"`
	ContentType     string `json:"content_type"`
	FileSizeBytes   int64  `json:"file_size_bytes"`
	DurationSeconds int    `json:"duration_seconds"`
	IncludeThumb    bool   `json:"include_thumb"`
}

// PresignReelUpload valida límites (2 videos/día, 10-30s, <=15MB) y entrega URL PUT prefirmada si Object Storage está activo
func PresignReelUpload(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	var req PresignUploadRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Cuerpo de petición inválido"}`, http.StatusBadRequest)
		return
	}

	if req.FileSizeBytes > MaxReelUploadBytes {
		http.Error(w, `{"error":"El video comprimido excede el límite máximo permitido (15 MB)"}`, http.StatusBadRequest)
		return
	}

	if req.DurationSeconds > 0 && (req.DurationSeconds < MinReelDurationSeconds || req.DurationSeconds > MaxReelDurationSeconds) {
		http.Error(w, `{"error":"El video debe durar obligatoriamente entre 10 y 30 segundos"}`, http.StatusBadRequest)
		return
	}

	if statusCode, errMsg := checkReelUploadQuotas(user); statusCode != 0 {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, errMsg), statusCode)
		return
	}

	if storage.Instance == nil || !storage.Instance.IsObjectStorageConfigured() {
		_ = json.NewEncoder(w).Encode(map[string]interface{}{
			"use_direct_upload": false,
			"max_size_bytes":    MaxReelUploadBytes,
		})
		return
	}

	filename := strings.TrimSpace(req.Filename)
	if filename == "" {
		filename = "reel.mp4"
	}
	contentType := strings.TrimSpace(req.ContentType)
	if contentType == "" {
		contentType = "video/mp4"
	}

	videoPresign, err := storage.Instance.GeneratePresignedUploadURL("reels", filename, contentType, 10*time.Minute)
	if err != nil {
		http.Error(w, `{"error":"No se pudo generar URL de subida directa"}`, http.StatusInternalServerError)
		return
	}

	resp := map[string]interface{}{
		"use_direct_upload": true,
		"max_size_bytes":    MaxReelUploadBytes,
		"video":             videoPresign,
	}

	if req.IncludeThumb {
		thumbPresign, errThumb := storage.Instance.GeneratePresignedUploadURL("thumbnails", "thumb.jpg", "image/jpeg", 10*time.Minute)
		if errThumb == nil {
			resp["thumbnail"] = thumbPresign
		}
	}

	_ = json.NewEncoder(w).Encode(resp)
}

// UploadReelMedia recibe archivos multimedia multipart (fallback cuando no se usa subida directa prefirmada)
func UploadReelMedia(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")

	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	if statusCode, errMsg := checkReelUploadQuotas(user); statusCode != 0 {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, errMsg), statusCode)
		return
	}

	// Límite estricto de 15 MB para videos 720p comprimidos de 10-30s (+2 MB margen para thumbnail/headers)
	r.Body = http.MaxBytesReader(w, r.Body, MaxReelUploadBytes+(2<<20))
	if err := r.ParseMultipartForm(MaxReelUploadBytes + (2 << 20)); err != nil {
		http.Error(w, `{"error":"El archivo excede el tamaño máximo permitido (15 MB). Comprime el video a 720p."}`, http.StatusBadRequest)
		return
	}

	videoFile, videoHeader, err := r.FormFile("video")
	if err != nil {
		http.Error(w, `{"error":"El archivo de video es requerido"}`, http.StatusBadRequest)
		return
	}
	defer videoFile.Close()

	if videoHeader.Size > MaxReelUploadBytes {
		http.Error(w, `{"error":"El video excede los 15 MB máximos permitidos"}`, http.StatusBadRequest)
		return
	}

	videoURL, videoKey, err := storage.Instance.UploadMedia(videoFile, videoHeader.Filename, videoHeader.Header.Get("Content-Type"))
	if err != nil {
		http.Error(w, fmt.Sprintf(`{"error":"Fallo al subir video: %s"}`, err.Error()), http.StatusInternalServerError)
		return
	}

	thumbnailURL := ""
	thumbFile, thumbHeader, err := r.FormFile("thumbnail")
	if err == nil && thumbHeader != nil {
		defer thumbFile.Close()
		tURL, _, errUpload := storage.Instance.UploadMedia(thumbFile, thumbHeader.Filename, thumbHeader.Header.Get("Content-Type"))
		if errUpload == nil {
			thumbnailURL = tURL
		}
	}

	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"video_url":       videoURL,
		"video_key":       videoKey,
		"thumbnail_url":   thumbnailURL,
		"file_size_bytes": videoHeader.Size,
	})
}

// CreateReelRequest estructura para crear un reel
type CreateReelRequest struct {
	Title           string   `json:"title"`
	Description     string   `json:"description"`
	Tags            []string `json:"tags"`
	VideoURL        string   `json:"video_url"`
	VideoKey        string   `json:"video_key"`
	ThumbnailURL    string   `json:"thumbnail_url"`
	DurationSeconds int      `json:"duration_seconds"`
	FileSizeBytes   int64    `json:"file_size_bytes"`
	Width           int      `json:"width"`
	Height          int      `json:"height"`
	Orientation     string   `json:"orientation"`
	GameMode        string   `json:"game_mode"`
	Category        string   `json:"category"`
	Language        string   `json:"language"`
	ChampionName    string   `json:"champion_name"`
}

// CreateReel registra un nuevo reel aplicando reglas obligatorias: 10-30s y máx. 2 videos/día por creador
func CreateReel(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	var req CreateReelRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Cuerpo de petición inválido"}`, http.StatusBadRequest)
		return
	}

	req.Title = strings.TrimSpace(req.Title)
	if len(req.Title) < 3 || len(req.Title) > 180 {
		http.Error(w, `{"error":"El título debe tener entre 3 y 180 caracteres"}`, http.StatusBadRequest)
		return
	}

	req.VideoURL = strings.TrimSpace(req.VideoURL)
	req.VideoKey = strings.TrimSpace(req.VideoKey)
	if req.VideoURL == "" && req.VideoKey != "" && storage.Instance != nil {
		req.VideoURL = storage.Instance.PublicURLForKey(req.VideoKey)
	}
	if req.VideoURL == "" {
		http.Error(w, `{"error":"La URL del video es requerida"}`, http.StatusBadRequest)
		return
	}

	// Regla obligatoria: duración estricta entre 10 y 30 segundos
	if req.DurationSeconds < MinReelDurationSeconds || req.DurationSeconds > MaxReelDurationSeconds {
		http.Error(w, `{"error":"El video debe durar entre 10 y 30 segundos"}`, http.StatusBadRequest)
		return
	}

	if req.FileSizeBytes > MaxReelUploadBytes {
		http.Error(w, `{"error":"El video excede el límite máximo de 15 MB"}`, http.StatusBadRequest)
		return
	}

	// Regla obligatoria: cuotas diaria, semanal y tope global anti-picos
	if statusCode, errMsg := checkReelUploadQuotas(user); statusCode != 0 {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, errMsg), statusCode)
		return
	}

	lang := strings.ToLower(strings.TrimSpace(req.Language))
	if lang == "" || (lang != "es" && lang != "en" && lang != "fr" && lang != "pt" && lang != "universal") {
		lang = "universal"
	}

	cat := strings.ToLower(strings.TrimSpace(req.Category))
	if cat == "" {
		cat = "jugadas"
	}

	mode := strings.ToLower(strings.TrimSpace(req.GameMode))
	if mode != "lol_pc" {
		mode = "wild_rift"
	}

	desc := strings.TrimSpace(req.Description)
	if desc == "" && len(req.Tags) > 0 {
		cleanTags := make([]string, 0, len(req.Tags))
		for _, t := range req.Tags {
			ct := strings.TrimSpace(strings.TrimPrefix(strings.ToLower(t), "#"))
			if ct != "" {
				cleanTags = append(cleanTags, "#"+ct)
			}
		}
		desc = strings.Join(cleanTags, " ")
	}
	orientation := detectVideoOrientation(req.Width, req.Height, req.Orientation)

	// Filtro rápido de texto (0 ms, $0): rechaza títulos/etiquetas con odio, discriminación, +18 o amenazas
	if textCheck := moderation.CheckTextSafety(req.Title + " " + desc); textCheck.Blocked {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, textCheck.Reason), http.StatusBadRequest)
		return
	}

	isAdmin := isReelAdmin(user)
	initialActive := isAdmin
	initialModStatus := ModerationStatusPendingScan
	if isAdmin {
		initialModStatus = ModerationStatusApproved
	}

	reel := models.Reel{
		CreatorID:        user.ID,
		Title:            req.Title,
		Description:      desc,
		VideoURL:         req.VideoURL,
		VideoKey:         req.VideoKey,
		ThumbnailURL:     strings.TrimSpace(req.ThumbnailURL),
		DurationSeconds:  req.DurationSeconds,
		FileSizeBytes:    req.FileSizeBytes,
		Width:            req.Width,
		Height:           req.Height,
		Orientation:      orientation,
		GameMode:         mode,
		Category:         cat,
		Language:         lang,
		ChampionName:     strings.TrimSpace(req.ChampionName),
		TrendScore:       10.0, // Impulso inicial para aparecer en el feed
		Active:           initialActive,
		ModerationStatus: initialModStatus,
	}

	if err := database.DB.Create(&reel).Error; err != nil {
		http.Error(w, `{"error":"Error al guardar el reel en la base de datos"}`, http.StatusInternalServerError)
		return
	}

	// Escaneo proactivo asíncrono de fotogramas + dHash + Gemini Flash antes de aparecer en el feed público
	if !isAdmin {
		RunProactiveReelModeration(reel.ID)
	} else {
		invalidateReelsFeedCache()
	}

	resolveReelMediaURLs(&reel)
	reel.CreatorUsername = user.Username
	reel.CreatorAvatar = user.ProfilePic
	reel.CreatorIsPro = user.HasActivePass(time.Now().UTC())

	w.WriteHeader(http.StatusCreated)
	_ = json.NewEncoder(w).Encode(reel)
}

// ToggleLikeReel añade o quita el me gusta atómicamente
func DeleteMyReel(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	user, ok := r.Context().Value(middleware.UserContextKey).(*models.User)
	if !ok || user == nil {
		http.Error(w, `{"error":"No autorizado"}`, http.StatusUnauthorized)
		return
	}

	reelID, err := uuid.Parse(chi.URLParam(r, "id"))
	if err != nil {
		http.Error(w, `{"error":"ID de reel inválido"}`, http.StatusBadRequest)
		return
	}

	var reel models.Reel
	if err := database.DB.First(&reel, "id = ?", reelID).Error; err != nil {
		http.Error(w, `{"error":"Reel no encontrado"}`, http.StatusNotFound)
		return
	}

	if reel.CreatorID != user.ID && !isReelAdmin(user) {
		http.Error(w, `{"error":"Solo puedes eliminar tus propios reels"}`, http.StatusForbidden)
		return
	}

	if err := database.DB.Delete(&reel).Error; err != nil {
		http.Error(w, `{"error":"Error al eliminar reel"}`, http.StatusInternalServerError)
		return
	}

	invalidateReelsFeedCache()
	invalidateReelMeta(reel.ID)
	cleanupReelStorageFiles(&reel)

	_ = json.NewEncoder(w).Encode(map[string]string{"status": "deleted"})
}
