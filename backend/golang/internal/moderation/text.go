package moderation

import (
	"regexp"
	"strings"
	"unicode"
)

// TextModerationResult describe el veredicto del filtro rápido de texto (0 ms, $0).
type TextModerationResult struct {
	Blocked  bool
	Category string // "hate_discrimination", "nsfw_sexual", "gore_violence", "severe_offensive"
	Reason   string
}

var (
	nonAlnumRe   = regexp.MustCompile(`[^a-z0-9\s]+`)
	multiSpaceRe = regexp.MustCompile(`\s+`)
)

// normalizeForModeration normaliza texto para neutralizar evasiones con tildes,
// mayúsculas, leetspeak (0->o, 1->i, 3->e, 4->a, 5->s, 7->t, @->a, $->s) y letras repetidas.
func normalizeForModeration(input string) (normalized string, collapsed string) {
	lower := strings.ToLower(strings.TrimSpace(input))
	var b strings.Builder
	b.Grow(len(lower))

	for _, r := range lower {
		switch r {
		case 'á', 'à', 'ä', 'â', 'ã', 'å', '@', '4':
			b.WriteByte('a')
		case 'é', 'è', 'ë', 'ê', '3':
			b.WriteByte('e')
		case 'í', 'ì', 'ï', 'î', '1', '!':
			b.WriteByte('i')
		case 'ó', 'ò', 'ö', 'ô', 'õ', '0':
			b.WriteByte('o')
		case 'ú', 'ù', 'ü', 'û':
			b.WriteByte('u')
		case 'ñ':
			b.WriteByte('n')
		case 'ç':
			b.WriteByte('c')
		case '$', '5':
			b.WriteByte('s')
		case '7':
			b.WriteByte('t')
		default:
			if unicode.IsLetter(r) || unicode.IsDigit(r) || unicode.IsSpace(r) {
				b.WriteRune(r)
			} else {
				// Reemplazar signos/puntuación por espacio para separar palabras (p.u.t.o -> p u t o)
				b.WriteByte(' ')
			}
		}
	}

	cleaned := nonAlnumRe.ReplaceAllString(b.String(), " ")
	normalized = strings.TrimSpace(multiSpaceRe.ReplaceAllString(cleaned, " "))

	// Versión colapsada: reduce cualquier letra repetida consecutiva (puuuuto -> puto, niiiigggerrr -> niger)
	var col strings.Builder
	col.Grow(len(normalized))
	var prev byte
	for i := 0; i < len(normalized); i++ {
		c := normalized[i]
		if c != prev || c == ' ' {
			col.WriteByte(c)
			prev = c
		}
	}
	collapsed = col.String()
	return normalized, collapsed
}

// Frases completas (subcadena sobre texto normalizado con espacios)
var blockedHatePhrases = []string{
	"heil hitler",
	"sieg heil",
	"white power",
	"poder blanco",
	"muerte a los",
	"maten a los",
	"kill yourself",
	"kill urself",
	"suicidate",
	"matate",
	"ojala te mueras",
	"ojala mueras",
	"deberias morir",
	"go die",
	"negro de mierda",
	"negros de mierda",
	"indio de mierda",
	"indios de mierda",
	"veneco de mierda",
	"peruano de mierda",
	"mexicano de mierda",
	"boliviano de mierda",
	"argentino de mierda",
	"colombiano de mierda",
	"chileno de mierda",
	"macaco de mierda",
	"puto negro",
	"putos negros",
	"maldito negro",
	"malditos negros",
	"puto gay",
	"puto maricon",
	"maldito maricon",
	"puta gorda",
	"gorda asquerosa",
}

// Palabras individuales de odio/discriminación (coincidencia exacta por palabra para evitar falsos positivos)
var blockedHateTokens = map[string]struct{}{
	"nigger": {}, "niggers": {}, "nigga": {}, "niggas": {}, "niger": {}, "nigers": {},
	"faggot": {}, "faggots": {}, "fagot": {}, "fagots": {},
	"tranny": {}, "trany": {}, "retard": {}, "retarded": {},
	"maricon": {}, "maricones": {}, "marica": {}, "maricas": {}, "maricona": {},
	"joto": {}, "jotos": {}, "puto": {}, "putos": {},
	"sudaca": {}, "sudacas": {}, "veneco": {}, "venecos": {},
	"cholo": {}, "cholos": {}, "mongolico": {}, "mongolica": {}, "subnormal": {},
	"nazi": {}, "nazis": {}, "kkk": {}, "kys": {},
	"viado": {}, "viados": {}, "bicha": {}, "bichas": {},
	"pd": {}, "encule": {}, "sale": {},
}

// Frases y tokens de contenido sexual explícito (+18)
var blockedNSFWPhrases = []string{
	"child porn",
	"porno infantil",
	"pack desnuda",
	"packs desnuda",
	"packs 18",
	"videos xxx",
	"sexo explicito",
	"te voy a violar",
	"voy a violar",
	"chupame la verga",
	"chupame el pene",
	"chupa verga",
	"chupapijas",
	"send nudes",
	"manda nudes",
	"manda pack",
}

var blockedNSFWTokens = map[string]struct{}{
	"porno": {}, "porn": {}, "pornografia": {}, "pornography": {},
	"xxx": {}, "xvideos": {}, "pornhub": {}, "xnxx": {}, "onlyfans": {},
	"hentai": {}, "nsfw": {}, "nudes": {}, "desnuda": {}, "desnudo": {}, "desnudos": {},
	"violacion": {}, "violador": {}, "pedofilo": {}, "pedofilia": {}, "zoofilia": {},
	"verga": {}, "pene": {}, "vagina": {}, "pito": {}, "pija": {}, "polla": {}, "chocho": {},
	"follar": {}, "cogerte": {}, "masturbar": {}, "masturbacion": {}, "eyacular": {},
	"blowjob": {}, "handjob": {}, "cumshot": {}, "dildo": {}, "prostituta": {},
	"puta": {}, "putas": {}, "zorra": {}, "zorras": {}, "perra": {}, "ramera": {},
	"whore": {}, "slut": {}, "bitch": {}, "cunt": {}, "dick": {}, "cock": {}, "pussy": {},
	"caralho": {}, "buceta": {}, "porra": {}, "putaria": {},
	"salope": {}, "pute": {}, "connasse": {}, "bite": {}, "chatte": {},
}

// Frases de gore real / amenazas graves de violencia
var blockedGorePhrases = []string{
	"gore real",
	"decapitacion",
	"decapitado",
	"desmembrado",
	"descuartizado",
	"cadaver real",
	"te voy a matar",
	"voy a matarte",
	"te mato en la vida real",
	"voy a tu casa a matarte",
	"i will kill you",
	"im going to kill you",
	"shoot up",
	"masacre escolar",
}

// Insultos muy graves en español/inglés/portugués/francés (permite jerga normal de LoL: manco, troll, feeder, gg ez)
var blockedSevereOffensiveTokens = map[string]struct{}{
	"hijodeputa": {}, "hdp": {}, "hdpta": {}, "hp": {}, "hpta": {},
	"malparido": {}, "malparida": {}, "gonorrea": {},
	"conchetumare": {}, "ctm": {}, "csm": {}, "conchatumadre": {},
	"pendejo": {}, "pendeja": {}, "pendejos": {},
	"cabron": {}, "cabrones": {}, "culero": {}, "culeros": {},
	"imbecil": {}, "estupido": {}, "estupida": {}, "idiota": {},
	"mierda": {}, "bastardo": {}, "bastarda": {},
	"motherfucker": {}, "fucker": {}, "fuck": {}, "fucking": {}, "stfu": {}, "shit": {},
	"asshole": {}, "ashole": {}, "bastard": {},
	"filhodaputa": {}, "fdp": {}, "arrombado": {}, "desgracado": {},
	"connard": {}, "conard": {}, "merde": {}, "batard": {},
}

var blockedSevereOffensivePhrases = []string{
	"hijo de puta",
	"hija de puta",
	"hijos de puta",
	"la concha de tu madre",
	"concha de tu madre",
	"me cago en tu madre",
	"chinga tu madre",
	"vete a la mierda",
	"vete a la verga",
	"comeme los huevos",
	"filho da puta",
	"vai tomar no cu",
	"va te faire foutre",
	"nique ta mere",
	"son of a bitch",
	"fuck you",
	"fuck off",
}

// CheckTextSafety evalúa comentarios, títulos y descripciones contra odio/discriminación,
// contenido sexual +18, gore/amenazas y lenguaje ofensivo severo.
func CheckTextSafety(text string) TextModerationResult {
	if strings.TrimSpace(text) == "" {
		return TextModerationResult{Blocked: false}
	}

	norm, col := normalizeForModeration(text)
	if norm == "" {
		return TextModerationResult{Blocked: false}
	}

	// 1. Revisar frases completas primero (en texto normalizado y en texto con letras colapsadas)
	if containsAnyPhrase(norm, col, blockedHatePhrases) {
		return TextModerationResult{
			Blocked:  true,
			Category: "hate_discrimination",
			Reason:   "Tu mensaje contiene discurso de odio, discriminación o incitación al daño y no está permitido.",
		}
	}
	if containsAnyPhrase(norm, col, blockedGorePhrases) {
		return TextModerationResult{
			Blocked:  true,
			Category: "gore_violence",
			Reason:   "Tu mensaje contiene amenazas o referencias a violencia extrema/gore y no está permitido.",
		}
	}
	if containsAnyPhrase(norm, col, blockedNSFWPhrases) {
		return TextModerationResult{
			Blocked:  true,
			Category: "nsfw_sexual",
			Reason:   "No se permite contenido sexual explícito (+18) en Drafting.",
		}
	}
	if containsAnyPhrase(norm, col, blockedSevereOffensivePhrases) {
		return TextModerationResult{
			Blocked:  true,
			Category: "severe_offensive",
			Reason:   "Mantén el respeto en la comunidad: tu mensaje contiene lenguaje ofensivo.",
		}
	}

	// 2. Revisar tokens exactos (evita falsos positivos como "computadora" o "assassin")
	tokensNorm := strings.Fields(norm)
	tokensCol := strings.Fields(col)
	// También juntar letras sueltas consecutivas separadas por espacios (ej: "p u t o" -> "puto")
	squashedSpaced := squashSingleLetterRuns(tokensNorm)

	allTokens := make([]string, 0, len(tokensNorm)+len(tokensCol)+len(squashedSpaced))
	allTokens = append(allTokens, tokensNorm...)
	allTokens = append(allTokens, tokensCol...)
	allTokens = append(allTokens, squashedSpaced...)

	for _, tok := range allTokens {
		// Evitar falso positivo con "sale" en español ("sale partida", "me sale bien")
		if tok == "sale" {
			continue
		}
		if _, bad := blockedHateTokens[tok]; bad {
			return TextModerationResult{
				Blocked:  true,
				Category: "hate_discrimination",
				Reason:   "Tu mensaje contiene lenguaje discriminatorio u ofensivo que no está permitido.",
			}
		}
		if _, bad := blockedNSFWTokens[tok]; bad {
			return TextModerationResult{
				Blocked:  true,
				Category: "nsfw_sexual",
				Reason:   "No se permite contenido sexual explícito (+18) en Drafting.",
			}
		}
		if _, bad := blockedSevereOffensiveTokens[tok]; bad {
			return TextModerationResult{
				Blocked:  true,
				Category: "severe_offensive",
				Reason:   "Mantén el respeto en la comunidad: tu mensaje contiene palabras ofensivas.",
			}
		}
	}

	return TextModerationResult{Blocked: false}
}

func containsAnyPhrase(norm, col string, phrases []string) bool {
	paddedNorm := " " + norm + " "
	paddedCol := " " + col + " "
	for _, phrase := range phrases {
		needle := " " + phrase + " "
		if strings.Contains(paddedNorm, needle) || strings.Contains(paddedCol, needle) {
			return true
		}
	}
	return false
}

// squashSingleLetterRuns une secuencias de letras individuales separadas por espacios (ej. "n i g g e r" -> "nigger").
func squashSingleLetterRuns(tokens []string) []string {
	var out []string
	var buf strings.Builder
	count := 0
	for _, t := range tokens {
		if len(t) == 1 {
			buf.WriteString(t)
			count++
		} else {
			if count >= 3 {
				out = append(out, buf.String())
			}
			buf.Reset()
			count = 0
		}
	}
	if count >= 3 {
		out = append(out, buf.String())
	}
	return out
}
