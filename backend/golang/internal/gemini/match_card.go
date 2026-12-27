package gemini

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"log"
	"strings"

	"google.golang.org/genai"
)

// MatchCardAnalysis representa el resultado estructurado y sencillo del análisis
// de 1 captura de Wild Rift (scoreboard, estadísticas, runas o perfil).
type MatchCardAnalysis struct {
	Valid               bool     `json:"valid"`
	ScreenType          string   `json:"screen_type"`           // scoreboard | match_stats | runes | profile | invalid
	PlayerChampionSlug  string   `json:"player_champion_slug"`  // ej. "ksante", "ahri", "" si es perfil
	ChampionDisplayName string   `json:"champion_display_name"` // ej. "K'Sante", "Ahri", ""
	Grade               string   `json:"grade"`                 // S+, S, A, B, C
	Headline            string   `json:"headline"`              // Título corto llamativo (máx 5 palabras)
	ResultLabel         string   `json:"result_label"`          // Ej. "DERROTA · 2/4/9" o "MAESTRO II · 52.1% WR"
	Verdict             string   `json:"verdict"`               // Resumen directo de 1-2 frases
	Tips                []string `json:"tips"`                  // Exactamente 2 consejos cortos y accionables
}

func buildMatchCardPrompt(lang string) string {
	langInstruction := "Responde TODO en español claro, cercano y natural de jugador de Wild Rift (sin jerga técnica ni markdown)."
	switch NormalizeLanguage(lang) {
	case "pt":
		langInstruction = "Responda TUDO em português claro e direto de jogador de Wild Rift (sem jargão técnico nem markdown)."
	case "en":
		langInstruction = "Respond EVERYTHING in clear, friendly Wild Rift player English (no technical jargon, no markdown)."
	}

	return fmt.Sprintf(`Eres un coach experto de League of Legends: Wild Rift.
Analiza la imagen enviada. SOLO son válidas estas 4 pantallas oficiales de League of Legends: Wild Rift:
1. "scoreboard": Pantalla de historial/objetos al final de partida (10 campeones, KDA, oro, ítems, Victoria/Derrota).
2. "match_stats": Pantalla de comparación de estadísticas de partida (pestaña DATOS: daño infligido, recibido, curación, participación, oro).
3. "runes": Pantalla de estadísticas de runas de partida (pestaña RUNA: runas equipadas del campeón seleccionado y sus números).
4. "profile": Pantalla de perfil / estadísticas generales del jugador (Elo, total de partidas, %% de victorias, MVP/S/A, gráfico radar).

Si la imagen NO corresponde claramente a una de esas 4 pantallas de League of Legends: Wild Rift (por ejemplo: selfie, meme, chat, otro juego, pantalla borrosa o ilegible), devuelve EXACTAMENTE:
{"valid":false,"screen_type":"invalid","player_champion_slug":"","champion_display_name":"","grade":"","headline":"","result_label":"","verdict":"","tips":[]}

Si la imagen SÍ es válida:
- Identifica al jugador principal (el que está resaltado/seleccionado; en "profile" no hay campeón de partida, deja player_champion_slug vacío).
- Para "player_champion_slug" devuelve el nombre del campeón en minúsculas, sin espacios ni apóstrofes ni acentos (ej: "ksante", "leesin", "missfortune", "drmundo", "ahri", "malphite", "aurelionsol", "jarvaniv", "masteryi", "twistedfate", "xinzhao").
- Evalúa su desempeño con honestidad y tono amigable (como un amigo que sabe jugar).
- %s

Devuelve ÚNICAMENTE un JSON válido con este esquema exacto:
{
  "valid": true,
  "screen_type": "scoreboard|match_stats|runes|profile",
  "player_champion_slug": "ksante",
  "champion_display_name": "K'Sante",
  "grade": "S+|S|A|B|C",
  "headline": "Título corto con gancho (máx 4-5 palabras)",
  "result_label": "Dato corto clave ej: DERROTA · 2/4/9 o MAESTRO II · 52.1%% WR",
  "verdict": "Explicación directa de máximo 2 frases sobre qué destacó o qué falló.",
  "tips": [
    "Consejo 1 súper concreto y fácil de aplicar en la siguiente partida (máx 18 palabras).",
    "Consejo 2 súper concreto y fácil de aplicar en la siguiente partida (máx 18 palabras)."
  ]
}`, langInstruction)
}

// AnalyzeWildRiftMatchImage analiza 1 captura de Wild Rift usando gemini-2.5-flash en modo JSON.
func AnalyzeWildRiftMatchImage(ctx context.Context, base64Image, mimeType, lang string) (MatchCardAnalysis, int32, float64, error) {
	if aiClient == nil {
		return MatchCardAnalysis{}, 0, 0, fmt.Errorf("vertex AI client not initialized")
	}

	cleanB64 := strings.TrimSpace(base64Image)
	if idx := strings.Index(cleanB64, ","); idx != -1 && strings.HasPrefix(cleanB64, "data:") {
		cleanB64 = cleanB64[idx+1:]
	}
	imgBytes, err := base64.StdEncoding.DecodeString(cleanB64)
	if err != nil || len(imgBytes) < 100 {
		return MatchCardAnalysis{}, 0, 0, fmt.Errorf("invalid image payload")
	}

	if strings.TrimSpace(mimeType) == "" {
		mimeType = "image/jpeg"
	}

	temp := float32(0.25)
	thinkingBudget := int32(0)
	cfg := &genai.GenerateContentConfig{
		Temperature:      &temp,
		MaxOutputTokens:  900,
		ResponseMIMEType: "application/json",
		ThinkingConfig:   &genai.ThinkingConfig{ThinkingBudget: &thinkingBudget},
	}

	contents := []*genai.Content{
		genai.NewContentFromParts([]*genai.Part{
			genai.NewPartFromText(buildMatchCardPrompt(lang)),
			genai.NewPartFromBytes(imgBytes, mimeType),
		}, genai.RoleUser),
	}

	resp, err := aiClient.Models.GenerateContent(ctx, "gemini-2.5-flash", contents, cfg)
	if err != nil {
		return MatchCardAnalysis{}, 0, 0, fmt.Errorf("gemini match card error: %w", err)
	}

	var promptTokens, outputTokens, totalTokens int32
	if resp.UsageMetadata != nil {
		promptTokens = resp.UsageMetadata.PromptTokenCount
		outputTokens = resp.UsageMetadata.CandidatesTokenCount + resp.UsageMetadata.ThoughtsTokenCount
		totalTokens = resp.UsageMetadata.TotalTokenCount
	}
	costUSD := EstimateGemini25FlashCostUSD(promptTokens, outputTokens)
	log.Printf("📊 [match-card / gemini-2.5-flash] Prompt=%d Output=%d Total=%d Cost=$%.5f",
		promptTokens, outputTokens, totalTokens, costUSD)

	rawText := strings.TrimSpace(resp.Text())
	rawText = strings.TrimPrefix(rawText, "```json")
	rawText = strings.TrimPrefix(rawText, "```")
	rawText = strings.TrimSuffix(rawText, "```")
	rawText = strings.TrimSpace(rawText)

	var parsed MatchCardAnalysis
	if err := json.Unmarshal([]byte(rawText), &parsed); err != nil {
		log.Printf("⚠️ [match-card] JSON inválido de Gemini: %q | err=%v", rawText, err)
		return MatchCardAnalysis{Valid: false, ScreenType: "invalid"}, totalTokens, costUSD, nil
	}

	parsed.ScreenType = strings.ToLower(strings.TrimSpace(parsed.ScreenType))
	switch parsed.ScreenType {
	case "scoreboard", "match_stats", "runes", "profile":
		// válido
	default:
		parsed.Valid = false
		parsed.ScreenType = "invalid"
	}

	if !parsed.Valid {
		return MatchCardAnalysis{Valid: false, ScreenType: "invalid"}, totalTokens, costUSD, nil
	}

	parsed.PlayerChampionSlug = sanitizeChampionSlug(parsed.PlayerChampionSlug)
	if parsed.Grade == "" {
		parsed.Grade = "A"
	}
	if len(parsed.Tips) > 2 {
		parsed.Tips = parsed.Tips[:2]
	}

	return parsed, totalTokens, costUSD, nil
}

func sanitizeChampionSlug(raw string) string {
	s := strings.ToLower(strings.TrimSpace(raw))
	var b strings.Builder
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
		}
	}
	slug := b.String()
	switch slug {
	case "masteryi":
		return "maestroyi"
	case "nunu", "nunuwillump", "nunuandwillump":
		return "nunuywillump"
	case "monkeyking":
		return "wukong"
	}
	return slug
}
