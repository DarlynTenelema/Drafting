package voice

import (
	"strings"
	"unicode"

	"golang.org/x/text/unicode/norm"
)

// ExactWRName limpia únicamente espacios sobrantes al inicio/final y colapsa espacios
// repetidos, preservando EXACTAMENTE mayúsculas, minúsculas, tildes, números y símbolos.
// Cualquier diferencia mínima clasifica al jugador como distinto.
func ExactWRName(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return ""
	}
	var b strings.Builder
	b.Grow(len(trimmed))
	prevSpace := false
	for _, r := range trimmed {
		if unicode.IsSpace(r) {
			if !prevSpace && b.Len() > 0 {
				b.WriteByte(' ')
				prevSpace = true
			}
			continue
		}
		if unicode.IsControl(r) {
			continue
		}
		b.WriteRune(r)
		prevSpace = false
	}
	return strings.TrimSpace(b.String())
}

// ParseExactNicknameAndTag separa "Nickname#TAG" preservando exactamente mayúsculas,
// minúsculas, números y símbolos en el nickname.
func ParseExactNicknameAndTag(raw string) (nickExact string, tagNorm string) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return "", ""
	}
	if idx := strings.LastIndex(raw, "#"); idx > 0 {
		nickPart := raw[:idx]
		tagPart := raw[idx+1:]
		return ExactWRName(nickPart), NormalizeWRTag(tagPart)
	}
	return ExactWRName(raw), ""
}

// NormalizeWRName normaliza un nickname o alias en minúsculas (solo para compatibilidad/índices auxiliares).
func NormalizeWRName(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return ""
	}
	decomposed := norm.NFD.String(strings.ToLower(trimmed))
	var b strings.Builder
	b.Grow(len(decomposed))
	prevSpace := false
	for _, r := range decomposed {
		if unicode.Is(unicode.Mn, r) {
			continue
		}
		if unicode.IsSpace(r) {
			if !prevSpace && b.Len() > 0 {
				b.WriteByte(' ')
				prevSpace = true
			}
			continue
		}
		if unicode.IsLetter(r) || unicode.IsDigit(r) || r == '_' || r == '-' || r == '.' {
			b.WriteRune(r)
			prevSpace = false
		}
	}
	return strings.TrimSpace(b.String())
}

// NormalizeWRTag limpia el código #TAG (sin el '#', en mayúsculas, alfanumérico).
func NormalizeWRTag(raw string) string {
	trimmed := strings.TrimSpace(strings.TrimPrefix(strings.TrimSpace(raw), "#"))
	if trimmed == "" {
		return ""
	}
	var b strings.Builder
	b.Grow(len(trimmed))
	for _, r := range strings.ToUpper(trimmed) {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			b.WriteRune(r)
		}
	}
	out := b.String()
	runes := []rune(out)
	if len(runes) > 16 {
		out = string(runes[:16])
	}
	return out
}

// ParseNicknameAndTag mantiene compatibilidad para llamadas heredadas.
func ParseNicknameAndTag(raw string) (nickNorm string, tagNorm string) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return "", ""
	}
	if idx := strings.LastIndex(raw, "#"); idx > 0 {
		nickPart := raw[:idx]
		tagPart := raw[idx+1:]
		return NormalizeWRName(nickPart), NormalizeWRTag(tagPart)
	}
	return NormalizeWRName(raw), ""
}

// NormalizeRoleLabel unifica los nombres de rol detectados en distintos idiomas a 5 claves estándar.
func NormalizeRoleLabel(raw string) string {
	n := NormalizeWRName(raw)
	switch n {
	case "baron", "solo", "top", "barao", "topo", "calle del baron", "baron lane":
		return "Baron"
	case "jungle", "jungla", "jg", "selva", "cacador":
		return "Jungle"
	case "mid", "medio", "central", "meio", "milieu", "calle central", "mid lane":
		return "Mid"
	case "dragon", "duo", "adc", "bot", "tirador", "atirador", "tireur", "calle del dragon", "dragon lane":
		return "Dragon"
	case "support", "supp", "apoyo", "soporte", "suporte", "soutien":
		return "Support"
	default:
		return ""
	}
}
