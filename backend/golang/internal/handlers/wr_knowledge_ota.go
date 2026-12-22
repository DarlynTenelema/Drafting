package handlers

import (
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"

	"backend/internal/config"
	"backend/internal/database"

	"github.com/go-chi/chi/v5"
)

// WrKnowledgeBundleRow almacena en PostgreSQL el paquete OTA vigente de wr_vectors.json + icon_manifest.
type WrKnowledgeBundleRow struct {
	ID               string    `gorm:"primaryKey;type:varchar(32)"`
	PatchVersion     string    `gorm:"type:varchar(64);not null"`
	VectorsJSON      string    `gorm:"type:text;not null"`
	IconManifestJSON string    `gorm:"type:text;not null"`
	Sha256           string    `gorm:"type:varchar(64);not null"`
	UpdatedAt        time.Time `gorm:"autoUpdateTime"`
}

func (WrKnowledgeBundleRow) TableName() string {
	return "wr_knowledge_bundles"
}

// WrKnowledgeIconRow almacena íconos nuevos (.webp/.png) recortados de parches oficiales para servirlos vía OTA.
type WrKnowledgeIconRow struct {
	Category    string    `gorm:"primaryKey;type:varchar(24)"`
	Slug        string    `gorm:"primaryKey;type:varchar(96)"`
	ContentType string    `gorm:"type:varchar(32);not null"`
	Data        []byte    `gorm:"type:bytea;not null"`
	UpdatedAt   time.Time `gorm:"autoUpdateTime"`
}

func (WrKnowledgeIconRow) TableName() string {
	return "wr_knowledge_icons"
}

type otaChampionMiniEntry struct {
	Name       string   `json:"-"`
	Roles      []string `json:"roles"`
	Runes      string   `json:"runes"`
	Items      []string `json:"items"`
	PowerCurve []int    `json:"power_curve"`
}

type otaVectorsParsed struct {
	Version   string                          `json:"version"`
	Champions map[string]otaChampionMiniEntry `json:"champions"`
}

var (
	wrOtaMu         sync.RWMutex
	wrOtaBundle     *WrKnowledgeBundleRow
	wrOtaParsedSha  string
	wrOtaParsed     *otaVectorsParsed
	wrOtaSlugRe     = regexp.MustCompile(`^[a-z0-9_]{1,80}$`)
	wrOtaCategories = map[string]bool{
		"items":     true,
		"runes":     true,
		"champions": true,
	}
)

func powerCurveLabel(pc []int) string {
	if len(pc) != 3 {
		return ""
	}
	lvl := func(v int) string {
		switch v {
		case 3:
			return "Fuerte"
		case 1:
			return "Débil"
		default:
			return "Medio"
		}
	}
	return fmt.Sprintf("Early:%s/Mid:%s/Late:%s", lvl(pc[0]), lvl(pc[1]), lvl(pc[2]))
}

func loadFallbackVectorsFromDisk() (string, string) {
	candidates := []string{
		filepath.Join("..", "json", "wr_vectors.json"),
		filepath.Join("backend", "json", "wr_vectors.json"),
		filepath.Join("json", "wr_vectors.json"),
		filepath.Join("..", "..", "drafting", "assets", "data", "wr_vectors.json"),
	}
	for _, p := range candidates {
		if data, err := os.ReadFile(p); err == nil && len(data) > 5000 {
			sum := sha256.Sum256(data)
			return string(data), hex.EncodeToString(sum[:])
		}
	}
	return "", ""
}

// BuildCoachMiniRAG extrae ÚNICAMENTE los datos oficiales del parche OTA vigente (publicado por MCP)
// para los 1-4 campeones mencionados en la pregunta/captura del jugador (~120-180 tokens máx).
func BuildCoachMiniRAG(userMessage, screenshotContext, playerMemory string) string {
	var rawVectors, sha, patchVer string
	bundle := loadActiveWrBundle()
	if bundle != nil && strings.TrimSpace(bundle.VectorsJSON) != "" {
		rawVectors = bundle.VectorsJSON
		sha = bundle.Sha256
		patchVer = strings.TrimSpace(bundle.PatchVersion)
	} else {
		rawVectors, sha = loadFallbackVectorsFromDisk()
	}
	if strings.TrimSpace(rawVectors) == "" {
		return ""
	}

	wrOtaMu.RLock()
	parsed := wrOtaParsed
	shaMatch := wrOtaParsedSha == sha
	wrOtaMu.RUnlock()

	if parsed == nil || !shaMatch {
		var next otaVectorsParsed
		if err := json.Unmarshal([]byte(rawVectors), &next); err != nil || len(next.Champions) == 0 {
			return ""
		}
		wrOtaMu.Lock()
		wrOtaParsed = &next
		wrOtaParsedSha = sha
		parsed = wrOtaParsed
		wrOtaMu.Unlock()
	}

	haystack := strings.ToLower(userMessage + " " + screenshotContext)
	if strings.TrimSpace(haystack) == "" {
		return ""
	}

	var matched []string
	for name, entry := range parsed.Champions {
		lowerName := strings.ToLower(strings.TrimSpace(name))
		if len(lowerName) < 3 {
			continue
		}
		if strings.Contains(haystack, lowerName) {
			line := fmt.Sprintf("- %s (%s): Runas=[%s] | Core=[%s]",
				name,
				strings.Join(entry.Roles, "/"),
				entry.Runes,
				strings.Join(entry.Items, ", "),
			)
			if pc := powerCurveLabel(entry.PowerCurve); pc != "" {
				line += " | Curva=" + pc
			}
			matched = append(matched, line)
			if len(matched) >= 4 {
				break
			}
		}
	}
	if len(matched) == 0 {
		return ""
	}

	ver := patchVer
	if ver == "" {
		ver = parsed.Version
	}
	return fmt.Sprintf("[DATOS_OFICIALES_MCP_WILD_RIFT parche=%s]\n%s\nUsa estos datos exactos del parche vigente (no inventes builds ni runas de LoL PC).", ver, strings.Join(matched, "\n"))
}

func loadActiveWrBundle() *WrKnowledgeBundleRow {
	wrOtaMu.RLock()
	if wrOtaBundle != nil {
		cp := *wrOtaBundle
		wrOtaMu.RUnlock()
		return &cp
	}
	wrOtaMu.RUnlock()

	db := database.GetDB()
	if db == nil {
		return nil
	}
	var row WrKnowledgeBundleRow
	if err := db.Where("id = ?", "current").First(&row).Error; err != nil {
		return nil
	}

	wrOtaMu.Lock()
	wrOtaBundle = &row
	wrOtaMu.Unlock()
	cp := row
	return &cp
}

func verifyPatchPublishSecret(r *http.Request) bool {
	expected := strings.TrimSpace(config.GetEnv("WR_PATCH_PUBLISH_SECRET", config.GetEnv("ADMIN_SECRET", "")))
	provided := strings.TrimSpace(r.Header.Get("X-Patch-Secret"))
	if provided == "" {
		provided = strings.TrimSpace(r.Header.Get("X-Admin-Secret"))
	}
	if expected == "" || len(provided) != len(expected) {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(provided), []byte(expected)) == 1
}

// GetWrKnowledgeMeta devuelve únicamente la versión y hash SHA-256 vigente (~120 bytes)
// para que la app Flutter sepa si necesita descargar un nuevo parche OTA.
func GetWrKnowledgeMeta(w http.ResponseWriter, r *http.Request) {
	bundle := loadActiveWrBundle()
	if bundle == nil {
		writeJSON(w, http.StatusOK, map[string]any{
			"available": false,
			"version":   "",
			"sha256":    "",
		})
		return
	}
	w.Header().Set("Cache-Control", "public, max-age=300")
	writeJSON(w, http.StatusOK, map[string]any{
		"available":  true,
		"version":    bundle.PatchVersion,
		"sha256":     bundle.Sha256,
		"updated_at": bundle.UpdatedAt.UTC().Format(time.RFC3339),
	})
}

// GetWrKnowledgeVectors entrega el wr_vectors.json vigente (solo lectura, con ETag).
func GetWrKnowledgeVectors(w http.ResponseWriter, r *http.Request) {
	bundle := loadActiveWrBundle()
	if bundle == nil || strings.TrimSpace(bundle.VectorsJSON) == "" {
		http.Error(w, "No OTA vectors published yet", http.StatusNotFound)
		return
	}
	etag := `"` + bundle.Sha256 + `"`
	if match := strings.TrimSpace(r.Header.Get("If-None-Match")); match == etag {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("ETag", etag)
	w.Header().Set("Cache-Control", "public, max-age=3600")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(bundle.VectorsJSON))
}

// GetWrKnowledgeIconManifest devuelve el mapa de íconos remotos OTA (nuevos items/runas/campeones).
func GetWrKnowledgeIconManifest(w http.ResponseWriter, r *http.Request) {
	bundle := loadActiveWrBundle()
	if bundle == nil || strings.TrimSpace(bundle.IconManifestJSON) == "" {
		writeJSON(w, http.StatusOK, map[string]any{
			"items":     map[string]string{},
			"runes":     map[string]string{},
			"champions": map[string]string{},
		})
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "public, max-age=3600")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(bundle.IconManifestJSON))
}

// GetWrKnowledgeIcon sirve los bytes de un ícono nuevo (.webp/.png) con validación estricta anti path-traversal.
func GetWrKnowledgeIcon(w http.ResponseWriter, r *http.Request) {
	category := strings.ToLower(strings.TrimSpace(chi.URLParam(r, "category")))
	slug := strings.ToLower(strings.TrimSpace(chi.URLParam(r, "slug")))
	slug = strings.TrimSuffix(slug, ".webp")
	slug = strings.TrimSuffix(slug, ".png")

	if !wrOtaCategories[category] || !wrOtaSlugRe.MatchString(slug) {
		http.Error(w, "Invalid icon identifier", http.StatusBadRequest)
		return
	}

	db := database.GetDB()
	if db == nil {
		http.Error(w, "Database unavailable", http.StatusServiceUnavailable)
		return
	}
	var icon WrKnowledgeIconRow
	if err := db.Where("category = ? AND slug = ?", category, slug).First(&icon).Error; err != nil {
		http.Error(w, "Icon not found", http.StatusNotFound)
		return
	}

	ct := icon.ContentType
	if ct == "" {
		ct = "image/webp"
	}
	w.Header().Set("Content-Type", ct)
	w.Header().Set("Cache-Control", "public, max-age=86400")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(icon.Data)
}

type publishWrBundleReq struct {
	PatchVersion string          `json:"patch_version"`
	Vectors      json.RawMessage `json:"vectors"`
	IconManifest json.RawMessage `json:"icon_manifest"`
}

// PublishWrKnowledgeBundle (SOLO ADMIN / PIPELINE PRIVADO MCP) valida y publica una nueva versión OTA.
func PublishWrKnowledgeBundle(w http.ResponseWriter, r *http.Request) {
	if !verifyPatchPublishSecret(r) {
		http.Error(w, "Unauthorized", http.StatusUnauthorized)
		return
	}

	limited := io.LimitReader(r.Body, 2*1024*1024) // Máximo 2 MB
	var req publishWrBundleReq
	if err := json.NewDecoder(limited).Decode(&req); err != nil {
		http.Error(w, "Invalid JSON payload", http.StatusBadRequest)
		return
	}

	// Validación estructural estricta para impedir publicar un JSON corrupto
	var parsed map[string]any
	if err := json.Unmarshal(req.Vectors, &parsed); err != nil {
		http.Error(w, "Invalid vectors JSON", http.StatusBadRequest)
		return
	}
	champs, ok := parsed["champions"].(map[string]any)
	if !ok || len(champs) < 100 {
		http.Error(w, "Vectors JSON must include at least 100 champions", http.StatusBadRequest)
		return
	}
	if _, ok := parsed["lanes"].(map[string]any); !ok {
		http.Error(w, "Vectors JSON missing lanes", http.StatusBadRequest)
		return
	}

	version := strings.TrimSpace(req.PatchVersion)
	if version == "" {
		if v, ok := parsed["version"].(string); ok && strings.TrimSpace(v) != "" {
			version = strings.TrimSpace(v)
		} else {
			version = time.Now().UTC().Format("2006.01.02")
		}
	}

	manifestStr := `{"items":{},"runes":{},"champions":{}}`
	if len(req.IconManifest) > 2 {
		var mCheck map[string]any
		if err := json.Unmarshal(req.IconManifest, &mCheck); err == nil {
			manifestStr = string(req.IconManifest)
		}
	}

	sum := sha256.Sum256(req.Vectors)
	shaHex := hex.EncodeToString(sum[:])

	row := WrKnowledgeBundleRow{
		ID:               "current",
		PatchVersion:     version,
		VectorsJSON:      string(req.Vectors),
		IconManifestJSON: manifestStr,
		Sha256:           shaHex,
		UpdatedAt:        time.Now().UTC(),
	}

	db := database.GetDB()
	if db == nil {
		http.Error(w, "Database unavailable", http.StatusServiceUnavailable)
		return
	}
	if err := db.Save(&row).Error; err != nil {
		http.Error(w, "Failed to persist bundle", http.StatusInternalServerError)
		return
	}

	wrOtaMu.Lock()
	wrOtaBundle = &row
	wrOtaMu.Unlock()

	writeJSON(w, http.StatusOK, map[string]any{
		"ok":              true,
		"version":         row.PatchVersion,
		"sha256":          row.Sha256,
		"total_champions": len(champs),
		"updated_at":      row.UpdatedAt.UTC().Format(time.RFC3339),
	})
}

type uploadWrIconReq struct {
	Category   string `json:"category"`
	Slug       string `json:"slug"`
	DataBase64 string `json:"data_base64"`
}

// UploadWrKnowledgeIcon (SOLO ADMIN / PIPELINE PRIVADO MCP) guarda un ícono WebP/PNG nuevo (máx. 256 KB).
func UploadWrKnowledgeIcon(w http.ResponseWriter, r *http.Request) {
	if !verifyPatchPublishSecret(r) {
		http.Error(w, "Unauthorized", http.StatusUnauthorized)
		return
	}

	limited := io.LimitReader(r.Body, 400*1024)
	var req uploadWrIconReq
	if err := json.NewDecoder(limited).Decode(&req); err != nil {
		http.Error(w, "Invalid payload", http.StatusBadRequest)
		return
	}

	category := strings.ToLower(strings.TrimSpace(req.Category))
	slug := strings.ToLower(strings.TrimSpace(req.Slug))
	if !wrOtaCategories[category] || !wrOtaSlugRe.MatchString(slug) {
		http.Error(w, "Invalid category or slug", http.StatusBadRequest)
		return
	}

	rawBytes, err := base64.StdEncoding.DecodeString(strings.TrimSpace(req.DataBase64))
	if err != nil || len(rawBytes) < 16 || len(rawBytes) > 256*1024 {
		http.Error(w, "Invalid icon binary (must be 16B..256KB)", http.StatusBadRequest)
		return
	}

	// Validar firma real de imagen (magic bytes WebP o PNG) para bloquear archivos maliciosos
	contentType := ""
	if len(rawBytes) >= 12 && string(rawBytes[0:4]) == "RIFF" && string(rawBytes[8:12]) == "WEBP" {
		contentType = "image/webp"
	} else if len(rawBytes) >= 8 && rawBytes[0] == 0x89 && rawBytes[1] == 0x50 && rawBytes[2] == 0x4E && rawBytes[3] == 0x47 {
		contentType = "image/png"
	} else {
		http.Error(w, "Only valid WebP or PNG images are allowed", http.StatusBadRequest)
		return
	}

	db := database.GetDB()
	if db == nil {
		http.Error(w, "Database unavailable", http.StatusServiceUnavailable)
		return
	}

	row := WrKnowledgeIconRow{
		Category:    category,
		Slug:        slug,
		ContentType: contentType,
		Data:        rawBytes,
		UpdatedAt:   time.Now().UTC(),
	}
	if err := db.Save(&row).Error; err != nil {
		http.Error(w, "Failed to persist icon", http.StatusInternalServerError)
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"ok":           true,
		"category":     category,
		"slug":         slug,
		"content_type": contentType,
		"size_bytes":   len(rawBytes),
		"url":          "/wr-data/icons/" + category + "/" + slug,
	})
}

var (
	v4DirOnce       sync.Once
	v4ResolvedDir   string
	v4PatchBriefMu  sync.Once
	v4PatchBriefStr string
)

type v4PatchMetaDoc struct {
	Patch                  string   `json:"patch"`
	SeasonTheme            string   `json:"season_theme"`
	ObjectivePriorityOrder []string `json:"objective_priority_order"`
	MacroRules             []string `json:"macro_rules"`
	ActiveMetaShifts       []string `json:"active_meta_shifts"`
}

// GetV4FirstTurnPatchBrief lee una sola vez (en caché RAM) `world/patch_meta.json` del árbol V4
// y construye una ficha compacta (~160-190 tokens) para inyectar ÚNICAMENTE en el primer turno
// de cada conversación nueva de Aureon Chat, evitando confusiones con LoL PC a costo mínimo.
func GetV4FirstTurnPatchBrief() string {
	v4PatchBriefMu.Do(func() {
		baseDir := resolveV4DataDir()
		if baseDir == "" {
			return
		}
		raw, err := os.ReadFile(filepath.Join(baseDir, "world", "patch_meta.json"))
		if err != nil || len(raw) == 0 {
			return
		}
		var doc v4PatchMetaDoc
		if err := json.Unmarshal(raw, &doc); err != nil {
			return
		}
		var sb strings.Builder
		patch := strings.TrimSpace(doc.Patch)
		if patch == "" {
			patch = "actual"
		}
		sb.WriteString(fmt.Sprintf("[CONTEXTO_OFICIAL_WILD_RIFT parche=%s]\n", patch))
		if t := strings.TrimSpace(doc.SeasonTheme); t != "" {
			sb.WriteString("Tema vigente: " + t + ".\n")
		}
		if len(doc.ObjectivePriorityOrder) > 0 {
			objs := make([]string, 0, len(doc.ObjectivePriorityOrder))
			for _, o := range doc.ObjectivePriorityOrder {
				objs = append(objs, strings.ReplaceAll(o, "_", " "))
			}
			sb.WriteString("Prioridad de objetivos: " + strings.Join(objs, " > ") + ".\n")
		}
		if len(doc.ActiveMetaShifts) > 0 {
			sb.WriteString("Novedades del parche: " + strings.Join(doc.ActiveMetaShifts, " ") + "\n")
		}
		if len(doc.MacroRules) > 0 {
			limit := len(doc.MacroRules)
			if limit > 3 {
				limit = 3
			}
			sb.WriteString("Reglas reales de Wild Rift: " + strings.Join(doc.MacroRules[:limit], " "))
		}
		v4PatchBriefStr = strings.TrimSpace(sb.String())
	})
	return v4PatchBriefStr
}

func resolveV4DataDir() string {
	v4DirOnce.Do(func() {
		candidates := []string{
			strings.TrimSpace(config.GetEnv("V4_DATA_DIR", "")),
			filepath.Join("v4_data"),
			filepath.Join(".", "v4_data"),
			filepath.Join("..", "..", "website", "data", "v4"),
			filepath.Join("..", "website", "data", "v4"),
			filepath.Join("website", "data", "v4"),
		}
		for _, c := range candidates {
			if c == "" {
				continue
			}
			if st, err := os.Stat(filepath.Join(c, "manifest.json")); err == nil && !st.IsDir() {
				if abs, err := filepath.Abs(c); err == nil {
					v4ResolvedDir = abs
					return
				}
				v4ResolvedDir = c
				return
			}
		}
	})
	return v4ResolvedDir
}

// ServeV4KnowledgeFile sirve de forma segura el árbol estático V4 (`/data/v4/*`)
// directamente desde Railway/Go, sin necesidad de desplegar un sitio web aparte.
func ServeV4KnowledgeFile(w http.ResponseWriter, r *http.Request) {
	baseDir := resolveV4DataDir()
	if baseDir == "" {
		http.Error(w, "V4 knowledge tree not available on server", http.StatusNotFound)
		return
	}

	rawRel := strings.TrimPrefix(chi.URLParam(r, "*"), "/")
	if rawRel == "" || strings.Contains(rawRel, "..") || strings.Contains(rawRel, "\\") {
		http.Error(w, "Invalid path", http.StatusBadRequest)
		return
	}

	cleanRel := filepath.Clean(filepath.FromSlash(rawRel))
	if strings.HasPrefix(cleanRel, "..") || filepath.IsAbs(cleanRel) {
		http.Error(w, "Invalid path", http.StatusBadRequest)
		return
	}

	ext := strings.ToLower(filepath.Ext(cleanRel))
	switch ext {
	case ".json", ".bin", ".webp", ".png", ".jpg":
	default:
		http.Error(w, "Unsupported file type", http.StatusForbidden)
		return
	}

	fullPath := filepath.Join(baseDir, cleanRel)
	absFull, err := filepath.Abs(fullPath)
	if err != nil || !strings.HasPrefix(absFull, baseDir) {
		http.Error(w, "Forbidden", http.StatusForbidden)
		return
	}

	info, err := os.Stat(absFull)
	if err != nil || info.IsDir() {
		http.Error(w, "File not found", http.StatusNotFound)
		return
	}

	w.Header().Set("X-Content-Type-Options", "nosniff")
	if strings.EqualFold(cleanRel, "manifest.json") {
		w.Header().Set("Cache-Control", "public, max-age=300")
	} else {
		w.Header().Set("Cache-Control", "public, max-age=3600")
	}
	http.ServeFile(w, r, absFull)
}
