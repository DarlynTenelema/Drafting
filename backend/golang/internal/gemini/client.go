package gemini

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"log"
	"os"
	"strings"

	"backend/internal/config"

	"google.golang.org/genai"
)

var aiClient *genai.Client

func InitVertexClient() error {
	ctx := context.Background()

	saJSON := config.GetEnv("GOOGLE_PLAY_SERVICE_ACCOUNT_JSON", "")
	if saJSON == "" {
		return fmt.Errorf("GOOGLE_PLAY_SERVICE_ACCOUNT_JSON is not configured")
	}

	var saData struct {
		ProjectID string `json:"project_id"`
	}
	if err := json.Unmarshal([]byte(saJSON), &saData); err != nil {
		return fmt.Errorf("error leyendo service account json: %w", err)
	}

	tmpFile, err := os.CreateTemp("", "gcp-credentials-*.json")
	if err != nil {
		return fmt.Errorf("error creando archivo temporal: %w", err)
	}

	if _, err := tmpFile.Write([]byte(saJSON)); err != nil {
		return fmt.Errorf("error escribiendo credenciales: %w", err)
	}
	tmpFile.Close()

	os.Setenv("GOOGLE_APPLICATION_CREDENTIALS", tmpFile.Name())

	client, err := genai.NewClient(ctx, &genai.ClientConfig{
		Backend:  genai.BackendEnterprise,
		Project:  saData.ProjectID,
		Location: "us-central1",
	})
	if err != nil {
		return fmt.Errorf("error creando cliente Enterprise: %w", err)
	}

	aiClient = client
	initWRKnowledge()
	log.Println("✅ Cliente Gemini Enterprise Agent Platform inicializado correctamente para Producción.")
	return nil
}

// NormalizeLanguage limpia códigos como "pt_BR", "pt-PT", "en-US", "en_GB", "fr_CA", "es_MX" a "es", "pt", "en", "fr"
func NormalizeLanguage(raw string) string {
	clean := strings.ToLower(strings.TrimSpace(raw))
	if strings.HasPrefix(clean, "pt") {
		return "pt"
	}
	if strings.HasPrefix(clean, "en") {
		return "en"
	}
	if strings.HasPrefix(clean, "fr") {
		return "fr"
	}
	return "es"
}

func buildDraftPrompt(mainRole, secondaryRole, autofillRole, gameMode, otpChampions, lang string, excludeChampions ...string) string {
	isPC := strings.EqualFold(strings.TrimSpace(gameMode), "lol_pc") || strings.EqualFold(strings.TrimSpace(gameMode), "pc")

	excludeList := ""
	if len(excludeChampions) > 0 && strings.TrimSpace(excludeChampions[0]) != "" {
		excludeList = strings.TrimSpace(excludeChampions[0])
	}

	wrCatalog := ""
	if !isPC {
		wrCatalog = GetWildRiftChampionsContext()
	}

	var excludeClauseEs, excludeClausePt, excludeClauseEn, excludeClauseFr string
	if excludeList != "" {
		excludeClauseEs = fmt.Sprintf("\n\nAVISO DE RECONSULTA: El jugador ya vio las siguientes opciones y solicita nuevas alternativas: %s. ESTÁ ESTRICTAMENTE PROHIBIDO repetir cualquiera de esos campeones. Brinda un nuevo PLAN A óptimo diferente y dos recomendaciones similares distintas.", excludeList)
		excludeClausePt = fmt.Sprintf("\n\nAVISO DE ATUALIZAÇÃO: O jogador já viu as seguintes opções e solicita novas alternativas: %s. É ESTRITAMENTE PROIBIDO repetir qualquer um desses campeões. Forneça um novo PLANO A ótimo diferente e duas recomendações semelhantes distintas.", excludeList)
		excludeClauseEn = fmt.Sprintf("\n\nREFRESH NOTICE: The player has already seen these options and requests new alternatives: %s. You are STRICTLY FORBIDDEN from repeating any of these champions. Provide a new, different optimal PLAN A and two different similar recommendations.", excludeList)
		excludeClauseFr = fmt.Sprintf("\n\nAVIS D'ACTUALISATION : Le joueur a déjà vu ces options et demande de nouvelles alternatives : %s. Il est STRICTEMENT INTERDIT de répéter l'un de ces champions. Fournis un nouveau PLAN A optimal différent et deux recommandations similaires distinctes.", excludeList)
	}

	var otpClauseEs, otpClausePt, otpClauseEn, otpClauseFr string
	if cleanOtp := strings.TrimSpace(otpChampions); cleanOtp != "" {
		otpClauseEs = fmt.Sprintf(`

REGLA ESPECIAL DE JUGADOR OTP (%s) Y DETECCIÓN AUTOMÁTICA DE ROL:
- El jugador es especialista / OTP con: %s.
- VIABILIDAD POR ROL Y REGLA DE AUTOFILL:
  1. Si la línea asignada en pantalla es una posición estándar y VIABLE para su OTP (%s) y no está baneado ni elegido, dale máxima prioridad como PLAN A o explica cómo jugarlo en este emparejamiento.
  2. Si la línea asignada NO es viable para su OTP (por ejemplo: Autofill a Soporte, ADC, Jungla o Top donde dicho campeón no cumple el rol), ESTÁ ESTRICTAMENTE PROHIBIDO FORZAR SU OTP. En 'Situación' advierte brevemente: '(Tu OTP %s no es viable en el rol asignado)' y recomienda el mejor campeón counter/meta estándar.`, cleanOtp, cleanOtp, cleanOtp, cleanOtp)

		otpClausePt = fmt.Sprintf(`

REGRA ESPECIAL DE JOGADOR OTP (%s) E DETECÇÃO AUTOMÁTICA DE ROTA:
- O jogador é especialista / OTP com: %s.
- VIABILIDADE POR ROTA:
  1. Se a rota atribuída na tela for VIÁVEL para seu OTP (%s) e ele estiver disponível, dê prioridade máxima como PLANO A.
  2. Se a rota atribuída NÃO for viável para seu OTP, É PROIBIDO FORÇAR SEU OTP. Na linha de 'Situação' alerte brevemente: '(Seu OTP %s não é viável na rota atribuída)' e recomende o melhor campeão ótimo padrão.`, cleanOtp, cleanOtp, cleanOtp, cleanOtp)

		otpClauseEn = fmt.Sprintf(`

SPECIAL OTP PLAYER RULE (%s) & AUTOMATIC ROLE DETECTION:
- The player is a dedicated OTP / specialist on: %s.
- ROLE VIABILITY:
  1. If the assigned lane on screen is a standard and VIABLE role for their OTP champion (%s) and it is available, give it top priority as PLAN A.
  2. If the assigned lane is NOT viable for their OTP champion, DO NOT FORCE THE OTP. In 'Situation', briefly add: '(Your OTP %s is not viable in the assigned role)' and recommend the best optimal standard counter champion.`, cleanOtp, cleanOtp, cleanOtp, cleanOtp)

		otpClauseFr = fmt.Sprintf(`

RÈGLE SPÉCIALE JOUEUR OTP (%s) ET DÉTECTION AUTOMATIQUE DU RÔLE :
- Le joueur est spécialiste / OTP sur : %s.
- VIABILITÉ DU RÔLE :
  1. Si le rôle assigné à l'écran est VIABLE pour son champion OTP (%s) et qu'il est disponible, donne-lui priorité absolue en PLAN A.
  2. Si le rôle assigné N'EST PAS viable pour son champion OTP, IL EST INTERDIT DE FORCER L'OTP. Dans 'Situation', indique brièvement : '(Ton OTP %s n'est pas viable sur ce rôle)' et recommande le meilleur champion adapté.`, cleanOtp, cleanOtp, cleanOtp, cleanOtp)
	}

	gameTitle := "League of Legends: Wild Rift"
	if isPC {
		gameTitle = "League of Legends (PC)"
	}

	switch NormalizeLanguage(lang) {
	case "pt":
		return fmt.Sprintf(`Você é um Analista Mestre e Challenger de %s.
Analise a captura de tela durante a seleção de campeões (draft) detectando AUTOMATICAMENTE:
1) A rota atribuída ao jogador (Baron/Top, Jungle, Mid, Dragon/ADC ou Support)
2) Os campeões banidos (bloqueados)
3) Os campeões já selecionados pelos aliados e inimigos.%s

REGRAS CRÍTICAS DE CONCISÃO E FORMATO (30 SEGUNDOS):
- O jogador tem apenas 30 segundos. Seja direto, tático e conciso.
- PROIBIDO TERMINANTEMENTE recomendar runas ou feitiços nesta resposta (apenas campeões e por que são as melhores opções).
- PROIBIDO escrever introduções, saudações ou usar asteriscos (**). Apenas texto limpo e tópicos com ponto (•).
- SUA RESPOSTA DEVE COMEÇAR DIRETA E IMEDIATAMENTE COM 'Situação:'.
- Na última linha, inclua obrigatoriamente a tag de contexto interno: CONTEXTO_DRAFT: {"role":"...","bans":["..."],"allies":["..."],"enemies":["..."],"suggested":["..."]}

ESTRUTURA EXATA (OBRIGATÓRIA):
Situação: [Rota detectada + diagnóstico breve do que o rival ameaça e do que sua equipe precisa]
Por que esta escolha: [Explicação clara e tática de por que este campeão é a melhor opção para vencer esta partida]

PLANO A: [Nome do Campeão]
• Plano de ação: [Quem focar/anular no time rival e melhor sinergia com sua equipe]

Recomendações semelhantes:
• [Campeão 2]: [Por que é uma excelente alternativa tática nesta partida em 1 linha]
• [Campeão 3]: [Por que é uma excelente alternativa tática nesta partida em 1 linha]%s%s
CONTEXTO_DRAFT: {"role":"RotaDetectada","bans":[],"allies":[],"enemies":[],"suggested":[]}`, gameTitle, wrCatalog, excludeClausePt, otpClausePt)

	case "en":
		return fmt.Sprintf(`You are a Master and Challenger Analyst for %s.
Analyze the champion select (draft) screenshot by AUTOMATICALLY detecting:
1) The player's assigned role (Baron/Top, Jungle, Mid, Dragon/ADC, or Support)
2) Banned champions
3) Allied and enemy selected champions.%s

CRITICAL CONCISENESS & FORMAT RULES (30 SECONDS):
- The player only has 30 seconds. Be sharp, direct, and actionable.
- STRICTLY FORBIDDEN from giving rune or summoner spell advice here (only champions and why they are the best options).
- DO NOT write intros, greetings, or use asterisks (**). Plain text and bullet points (•) only.
- YOUR RESPONSE MUST START DIRECTLY AND IMMEDIATELY WITH 'Situation:'.
- On the very last line, always include the internal context tag: CONTEXTO_DRAFT: {"role":"...","bans":["..."],"allies":["..."],"enemies":["..."],"suggested":["..."]}

EXACT STRUCTURE (MANDATORY):
Situation: [Detected role + brief match analysis: what the enemy threatens and what your team needs]
Why this pick: [Clear tactical explanation of why this champion is the best option to win this match]

PLAN A: [Champion Name]
• Action plan: [Which enemy to counter/target and key synergy with your team]

Similar recommendations:
• [Champion 2]: [Why it is a strong tactical alternative in this match in 1 line]
• [Champion 3]: [Why it is a strong tactical alternative in this match in 1 line]%s%s
CONTEXTO_DRAFT: {"role":"DetectedRole","bans":[],"allies":[],"enemies":[],"suggested":[]}`, gameTitle, wrCatalog, excludeClauseEn, otpClauseEn)

	case "fr":
		return fmt.Sprintf(`Tu es un Analyste Maître et Challenger de %s.
Analyse la capture d'écran de sélection des champions (draft) en détectant AUTOMATIQUEMENT :
1) Le rôle assigné au joueur (Baron/Top, Jungle, Mid, Dragon/ADC ou Support)
2) Les champions bannis
3) Les champions sélectionnés par les alliés et les ennemis.%s

RÈGLES CRITIQUES DE CONCISION ET FORMAT (30 SECONDES) :
- Le joueur n'a que 30 secondes. Sois direct, tactique et concis.
- INTERDICTION STRICTE de donner des conseils sur les runes ou les sorts d'invocateur ici (uniquement les champions et pourquoi ce sont les meilleures options).
- INTERDICTION d'utiliser des astérisques (**) ou d'écrire des introductions. Texte brut et puces (•) uniquement.
- TA RÉPONSE DOIT COMMENCER DIRECTEMENT ET IMMÉDIATEMENT PAR 'Situation :'.
- Sur la toute dernière ligne, inclus obligatoirement : CONTEXTO_DRAFT: {"role":"...","bans":["..."],"allies":["..."],"enemies":["..."],"suggested":["..."]}

STRUCTURE EXACTE (OBLIGATOIRE) :
Situation : [Rôle détecté + bref diagnostic : menaces adverses et besoins de ton équipe]
Pourquoi ce choix : [Explication claire et tactique de pourquoi ce champion est la meilleure option pour gagner]

PLAN A : [Nom du Champion]
• Plan d'action : [Quel ennemi contrer/cibler et meilleure synergie avec ton équipe]

Recommandations similaires :
• [Champion 2] : [Pourquoi c'est une excellente alternative tactique en 1 ligne]
• [Champion 3] : [Pourquoi c'est une excellente alternative tactique en 1 ligne]%s%s
CONTEXTO_DRAFT: {"role":"RoleDetecte","bans":[],"allies":[],"enemies":[],"suggested":[]}`, gameTitle, wrCatalog, excludeClauseFr, otpClauseFr)

	default:
		return fmt.Sprintf(`Eres un Analista Maestro y Challenger de %s.
Analiza la captura de pantalla de selección de campeones (draft) detectando AUTOMÁTICAMENTE:
1) El rol asignado al jugador (Baron/Top, Jungla, Mid, Dragon/ADC o Soporte)
2) Los campeones bloqueados (baneados)
3) Los campeones ya seleccionados por aliados y enemigos.%s

REGLAS CRÍTICAS DE CONCISIÓN Y FORMATO (30 SEGUNDOS):
- El jugador solo tiene 30 segundos. Sé directo, táctico y accionable.
- PROHIBIDO TERMINANTEMENTE dar consejos sobre runas o hechizos de invocador en esta respuesta (solo los campeones y explicando por qué son las mejores opciones).
- PROHIBIDO escribir introducciones como 'Analicemos...', saludar o usar asteriscos (**). Solo texto limpio y viñetas con punto (•).
- TU RESPUESTA DEBE COMENZAR DIRECTA E INMEDIATAMENTE CON LA PALABRA 'Situación:'.
- En la última línea incluye obligatoriamente el resumen estructurado para reconsultas: CONTEXTO_DRAFT: {"role":"...","bans":["..."],"allies":["..."],"enemies":["..."],"suggested":["..."]}

ESTRUCTURA EXACTA (OBLIGATORIA):
Situación: [Rol detectado + análisis breve de qué amenaza el rival y qué necesita tu equipo]
Por qué este pick: [Explicación clara y táctica de por qué recomendamos a este campeón como la mejor opción para ganar]

PLAN A: [Nombre del Campeón]
• Plan de acción: [A qué campeón rival priorizar o contrarrestar y tu mejor sinergia con el equipo]

Recomendaciones similares:
• [Campeón 2]: [Por qué es una excelente opción alternativa para esta partida en 1 línea]
• [Campeón 3]: [Por qué es una excelente opción alternativa para esta partida en 1 línea]%s%s
CONTEXTO_DRAFT: {"role":"RolDetectado","bans":[],"allies":[],"enemies":[],"suggested":[]}`, gameTitle, wrCatalog, excludeClauseEs, otpClauseEs)
	}
}

func extractTextAndDraftContext(raw string) (string, string) {
	outText := raw
	draftCtx := ""

	if idx := strings.Index(outText, "CONTEXTO_DRAFT:"); idx != -1 {
		draftCtx = strings.TrimSpace(outText[idx+len("CONTEXTO_DRAFT:"):])
		if nl := strings.IndexAny(draftCtx, "\r\n"); nl != -1 {
			draftCtx = strings.TrimSpace(draftCtx[:nl])
		}
		outText = strings.TrimSpace(outText[:idx])
	}

	// Recortar cualquier divagación antes de "Situación:" o "PLAN A:"
	if idx := strings.Index(outText, "Situación:"); idx > 0 {
		outText = outText[idx:]
	} else if idx := strings.Index(outText, "Situacion:"); idx > 0 {
		outText = outText[idx:]
	} else if idx := strings.Index(outText, "Situação:"); idx > 0 {
		outText = outText[idx:]
	} else if idx := strings.Index(outText, "Situation:"); idx > 0 {
		outText = outText[idx:]
	} else if idx := strings.Index(outText, "Situation :"); idx > 0 {
		outText = outText[idx:]
	} else if idx := strings.Index(outText, "PLAN A:"); idx > 0 {
		outText = outText[idx:]
	} else if idx := strings.Index(outText, "PLANO A:"); idx > 0 {
		outText = outText[idx:]
	}

	outText = strings.ReplaceAll(outText, "**", "")
	outText = strings.ReplaceAll(outText, "###", "")
	outText = strings.ReplaceAll(outText, "##", "")
	outText = strings.TrimSpace(outText)

	return outText, draftCtx
}

// DraftAIResult encapsula la salida estructurada de los modelos Classic, Flake 1.0 y Aureon 1.0
type DraftAIResult struct {
	ScreenText   string
	VoiceScript  string
	DraftContext string
	Tokens       int32
}

func buildClassicPrompt(gameMode, otpChampions, lang, excludeList string) string {
	isPC := strings.EqualFold(strings.TrimSpace(gameMode), "lol_pc") || strings.EqualFold(strings.TrimSpace(gameMode), "pc")
	gameTitle := "League of Legends: Wild Rift"
	if isPC {
		gameTitle = "League of Legends (PC)"
	}

	excludeClause := ""
	if excludeList != "" {
		excludeClause = fmt.Sprintf("\nPROHIBIDO repetir estos campeones ya mostrados: %s.", excludeList)
	}
	otpClause := ""
	if cleanOtp := strings.TrimSpace(otpChampions); cleanOtp != "" {
		otpClause = fmt.Sprintf("\nOTP del jugador: %s (úsalo solo si es viable en el rol detectado).", cleanOtp)
	}

	switch NormalizeLanguage(lang) {
	case "pt":
		return fmt.Sprintf(`Você é um assistente rápido de %s (Modelo Classic).
Analise a captura de tela do draft, identifique a rota do jogador e dê uma resposta direta e rápida.
PROIBIDO usar asteriscos (**) ou saudações. Apenas texto limpo e tópicos (•).
Na última linha inclua: CONTEXTO_DRAFT: {"role":"...","bans":[],"allies":[],"enemies":[],"suggested":[]}

ESTRUTURA EXATA:
CAMPEÃO: [Melhor campeão para a rota]
• Runas: [Runa essencial + runas principais]
• Estratégia rápida: [Como jogar a rota em 2 linhas curtas]
Alternativas: [Campeão 2], [Campeão 3]%s%s`, gameTitle, excludeClause, otpClause)

	case "en":
		return fmt.Sprintf(`You are a fast draft assistant for %s (Classic Model).
Analyze the draft screenshot, detect the player's assigned lane, and give a quick, direct answer.
NO asterisks (**) or greetings. Plain text and bullet points (•) only.
On the last line include: CONTEXTO_DRAFT: {"role":"...","bans":[],"allies":[],"enemies":[],"suggested":[]}

EXACT STRUCTURE:
CHAMPION: [Best champion for the lane]
• Runes: [Keystone + core runes]
• Quick strategy: [How to play the lane in 2 short lines]
Alternatives: [Champion 2], [Champion 3]%s%s`, gameTitle, excludeClause, otpClause)

	case "fr":
		return fmt.Sprintf(`Tu es un assistant rapide de %s (Modèle Classic).
Analyse la capture du draft, détecte le rôle assigné et donne une réponse directe et rapide.
PAS d'astérisques (**) ni de salutations. Texte brut et puces (•) uniquement.
Sur la dernière ligne inclus : CONTEXTO_DRAFT: {"role":"...","bans":[],"allies":[],"enemies":[],"suggested":[]}

STRUCTURE EXACTE :
CHAMPION : [Meilleur champion pour la voie]
• Runes : [Rune fondamentale + runes principales]
• Stratégie rapide : [Comment jouer la voie en 2 lignes courtes]
Alternatives : [Champion 2], [Champion 3]%s%s`, gameTitle, excludeClause, otpClause)

	default:
		return fmt.Sprintf(`Eres un asistente rápido de %s (Modelo Classic).
Analiza la captura de pantalla del draft, detecta el rol asignado al jugador y da una respuesta directa y rápida.
PROHIBIDO usar asteriscos (**) ni saludos. Solo texto limpio y viñetas (•).
En la última línea incluye: CONTEXTO_DRAFT: {"role":"...","bans":[],"allies":[],"enemies":[],"suggested":[]}

ESTRUCTURA EXACTA:
CAMPEÓN: [Mejor campeón para la línea]
• Runas: [Runa clave + runas principales]
• Estrategia rápida: [Cómo jugar la línea y ganar en 2 líneas cortas]
Alternativas: [Campeón 2], [Campeón 3]%s%s`, gameTitle, excludeClause, otpClause)
	}
}

func buildFlakePrompt(gameMode, otpChampions, lang, excludeList string) string {
	isPC := strings.EqualFold(strings.TrimSpace(gameMode), "lol_pc") || strings.EqualFold(strings.TrimSpace(gameMode), "pc")
	gameTitle := "League of Legends: Wild Rift"
	wrKnowledge := ""
	if isPC {
		gameTitle = "League of Legends (PC)"
	} else {
		wrKnowledge = GetWildRiftChampionsContext() + "\n" + GetWildRiftChatContext("", "")
	}

	excludeClause := ""
	if excludeList != "" {
		excludeClause = fmt.Sprintf("\nESTRÍCTAMENTE PROHIBIDO repetir estos campeones ya mostrados: %s.", excludeList)
	}
	otpClause := ""
	if cleanOtp := strings.TrimSpace(otpChampions); cleanOtp != "" {
		otpClause = fmt.Sprintf("\nOTP del jugador: %s (priorízalo solo si es viable en el rol asignado; si no, avisa brevemente).", cleanOtp)
	}

	switch NormalizeLanguage(lang) {
	case "pt":
		return fmt.Sprintf(`Você é o Flake 1.0, Analista Tático Challenger de %s.
Analise com precisão a captura de tela do draft detectando: 1) Rota atribuída, 2) Campeões banidos pelo time inimigo, 3) Campeões escolhidos pelos inimigos, 4) Campeões escolhidos pelos aliados.
%s
REGRAS:
- PROIBIDO usar asteriscos (**) ou saudações. Apenas texto limpo e tópicos (•).
- Use exclusivamente campeões e runas reais do banco acima.
- Na última linha inclua: CONTEXTO_DRAFT: {"role":"...","bans":[],"allies":[],"enemies":[],"suggested":[]}

ESTRUTURA EXATA:
Razonamiento: [Explique por que estas escolhas vencem o draft analisando: o que o inimigo baniu (ex. baniu campeão de duelo), o que o inimigo escolheu e o que seus aliados já escolheram]

PLANO A: [Melhor Campeão]
• [Campeão 2]: [Por que encaixa nesta situação em 1 linha]
• [Campeão 3]: [Por que encaixa nesta situação em 1 linha]

Runas recomendadas (PLANO A):
• [1 Runa Essencial + 3 Runas da Árvore Principal + 1 Secundária]%s%s`, gameTitle, wrKnowledge, excludeClause, otpClause)

	case "en":
		return fmt.Sprintf(`You are Flake 1.0, a Challenger Tactical Analyst for %s.
Accurately analyze the draft screenshot detecting: 1) Assigned role, 2) Enemy banned champions, 3) Enemy picked champions, 4) Allied picked champions.
%s
RULES:
- NO asterisks (**) or greetings. Plain text and bullet points (•) only.
- Use ONLY real champions and runes from the database above.
- On the last line include: CONTEXTO_DRAFT: {"role":"...","bans":[],"allies":[],"enemies":[],"suggested":[]}

EXACT STRUCTURE:
Reasoning: [Explain why these picks win the draft based on enemy bans (what they fear), enemy picks, and allied picks]

PLAN A: [Best Champion]
• [Champion 2]: [Why it fits this draft in 1 line]
• [Champion 3]: [Why it fits this draft in 1 line]

Recommended Runes (PLAN A):
• [1 Keystone + 3 Primary Tree Runes + 1 Secondary Rune]%s%s`, gameTitle, wrKnowledge, excludeClause, otpClause)

	case "fr":
		return fmt.Sprintf(`Tu es Flake 1.0, Analyste Tactique Challenger de %s.
Analyse précisément la capture du draft : 1) Rôle assigné, 2) Champions bannis par l'ennemi, 3) Champions pris par l'ennemi, 4) Champions alliés.
%s
RÈGLES :
- PAS d'astérisques (**) ni de salutations. Texte brut et puces (•) uniquement.
- Utilise uniquement les vrais champions et runes de la base ci-dessus.
- Sur la dernière ligne inclus : CONTEXTO_DRAFT: {"role":"...","bans":[],"allies":[],"enemies":[],"suggested":[]}

STRUCTURE EXACTE :
Raisonnement : [Explique pourquoi ces choix gagnent le draft en tenant compte des bans ennemis, des picks ennemis et des picks alliés]

PLAN A : [Meilleur Champion]
• [Champion 2] : [Pourquoi il convient dans cette situation en 1 ligne]
• [Champion 3] : [Pourquoi il convient dans cette situation en 1 ligne]

Runes recommandées (PLAN A) :
• [1 Rune Fondamentale + 3 Runes Principales + 1 Secondaire]%s%s`, gameTitle, wrKnowledge, excludeClause, otpClause)

	default:
		return fmt.Sprintf(`Eres Flake 1.0, Analista Táctico Challenger de %s.
Analiza con máxima precisión la captura de pantalla del draft detectando: 1) Rol asignado, 2) Campeones bloqueados (baneados) por el equipo enemigo, 3) Campeones pickeados por el equipo enemigo, 4) Campeones pickeados por tu equipo aliado.
%s
REGLAS:
- PROHIBIDO usar asteriscos (**) ni saludos. Solo texto limpio y viñetas (•).
- Usa exclusivamente campeones y runas reales de la base de datos de arriba.
- En la última línea incluye: CONTEXTO_DRAFT: {"role":"...","bans":[],"allies":[],"enemies":[],"suggested":[]}

ESTRUCTURA EXACTA:
Razonamiento: [Explica con detalle táctico por qué das estas opciones tomando en cuenta lo que el enemigo bloqueó (ej. si baneó Darius, teme combates extendidos), lo que el enemigo pickeó y lo que tu equipo aliado ya pickeó]

PLAN A: [Mejor Campeón para tu línea]
• [Campeón 2]: [Por qué encaja en esta situación en 1 línea]
• [Campeón 3]: [Por qué encaja en esta situación en 1 línea]

Runas recomendadas (PLAN A):
• [1 Runa Clave + 3 Runas de Rama Principal + 1 Runa Secundaria]%s%s`, gameTitle, wrKnowledge, excludeClause, otpClause)
	}
}

func buildAureonPrompt(gameMode, otpChampions, lang, excludeList string) string {
	isPC := strings.EqualFold(strings.TrimSpace(gameMode), "lol_pc") || strings.EqualFold(strings.TrimSpace(gameMode), "pc")
	gameTitle := "League of Legends: Wild Rift"
	wrKnowledge := ""
	if isPC {
		gameTitle = "League of Legends (PC)"
	} else {
		wrKnowledge = GetWildRiftChampionsContext() + "\n" + GetWildRiftChatContext("", "")
	}

	excludeClause := ""
	if excludeList != "" {
		excludeClause = fmt.Sprintf("\nESTRICTAMENTE PROHIBIDO repetir estos campeones: %s.", excludeList)
	}
	otpClause := ""
	if cleanOtp := strings.TrimSpace(otpChampions); cleanOtp != "" {
		otpClause = fmt.Sprintf("\nOTP del jugador: %s (inclúyelo si es viable en el rol asignado).", cleanOtp)
	}

	switch NormalizeLanguage(lang) {
	case "pt":
		return fmt.Sprintf(`Você é Aureon 1.0, a IA ultra avançada de Draft para %s.
Analise a captura de tela com precisão absoluta (rota atribuída, bans inimigos, picks inimigos e picks aliados).
%s
REGRAS CRÍTICAS:
- Todos os 3 campeões sugeridos DEVEM compartilhar o MESMO propósito tático na partida (ex: engaje pesado, poke à distância, splitpush ou anti-assassino) para que a explicação de voz cubra todos de forma unificada.
- PROIBIDO usar asteriscos (**).
- Divida sua resposta EXATAMENTE nestes 3 blocos com as tags exatas SCREEN_START, SCREEN_END, VOICE_START, VOICE_END e CONTEXTO_DRAFT:

SCREEN_START
PLANO A: [Campeão 1]
Alternativas (mesmo propósito): [Campeão 2], [Campeão 3]
Runas: [1 Runa Essencial + 3 Principais + 1 Secundária]
SCREEN_END

VOICE_START
[Explicação falada natural, fluida e sem símbolos (máximo 130 palavras, ~700 caracteres) explicando por que esses campeões vencem este Draft considerando bans inimigos, picks rivais e aliados, e qual é o propósito comum que eles cumprem na partida sem explicar campeão por campeão.]
VOICE_END

CONTEXTO_DRAFT: {"role":"...","bans":[],"allies":[],"enemies":[],"suggested":[]}%s%s`, gameTitle, wrKnowledge, excludeClause, otpClause)

	case "en":
		return fmt.Sprintf(`You are Aureon 1.0, the ultra-advanced Draft AI for %s.
Analyze the screenshot with absolute precision (assigned role, enemy bans, enemy picks, and allied picks).
%s
CRITICAL RULES:
- All 3 recommended champions MUST share the SAME tactical purpose in the match so the voice explanation covers all of them cohesively instead of going champion by champion.
- NO asterisks (**).
- Split your output into these EXACT blocks using the exact tags SCREEN_START, SCREEN_END, VOICE_START, VOICE_END, and CONTEXTO_DRAFT:

SCREEN_START
PLAN A: [Champion 1]
Alternatives (same purpose): [Champion 2], [Champion 3]
Runes: [1 Keystone + 3 Primary + 1 Secondary]
SCREEN_END

VOICE_START
[Natural, fluent spoken explanation with no symbols (max 130 words, ~700 characters) explaining why these champions win this Draft considering enemy bans, enemy picks, and allied picks, and the shared tactical purpose they fulfill together.]
VOICE_END

CONTEXTO_DRAFT: {"role":"...","bans":[],"allies":[],"enemies":[],"suggested":[]}%s%s`, gameTitle, wrKnowledge, excludeClause, otpClause)

	case "fr":
		return fmt.Sprintf(`Tu es Aureon 1.0, l'IA de Draft ultra avancée pour %s.
Analyse la capture avec une précision absolue (rôle assigné, bans ennemis, picks ennemis et alliés).
%s
RÈGLES CRITIQUES :
- Les 3 champions recommandés DOIVENT partager le MÊME objectif tactique dans la partie afin que l'explication vocale les couvre ensemble sans détailler champion par champion.
- PAS d'astérisques (**).
- Divise ta réponse EXACTEMENT avec les balises SCREEN_START, SCREEN_END, VOICE_START, VOICE_END et CONTEXTO_DRAFT :

SCREEN_START
PLAN A : [Champion 1]
Alternatives (même objectif) : [Champion 2], [Champion 3]
Runes : [1 Rune Fondamentale + 3 Principales + 1 Secondaire]
SCREEN_END

VOICE_START
[Explication orale naturelle et fluide sans symboles (max 130 mots, ~700 caractères) expliquant pourquoi ces champions gagnent ce Draft selon les bans, les ennemis et les alliés, et leur rôle commun dans la partie.]
VOICE_END

CONTEXTO_DRAFT: {"role":"...","bans":[],"allies":[],"enemies":[],"suggested":[]}%s%s`, gameTitle, wrKnowledge, excludeClause, otpClause)

	default:
		return fmt.Sprintf(`Eres Aureon 1.0, la IA ultra avanzada de Draft para %s.
Analiza la captura de pantalla con precisión absoluta (rol asignado, bans enemigos, picks enemigos y picks aliados).
%s
REGLAS CRÍTICAS:
- Los 3 campeones recomendados DEBEN compartir el MISMO propósito táctico dentro de la partida (ej. combate extendido, iniciación en equipo, anti-asesinos o poke a distancia) para que la explicación de voz abarque a todos de forma unificada sin explicar campeón por campeón.
- PROHIBIDO usar asteriscos (**).
- Divide tu respuesta EXACTAMENTE con las etiquetas SCREEN_START, SCREEN_END, VOICE_START, VOICE_END y CONTEXTO_DRAFT:

SCREEN_START
PLAN A: [Campeón 1]
Alternativas (mismo propósito): [Campeón 2], [Campeón 3]
Runas: [1 Runa Clave + 3 Rama Principal + 1 Secundaria]
SCREEN_END

VOICE_START
[Explicación hablada natural, fluida y sin símbolos ni viñetas (máximo 130 palabras, ~700 caracteres) explicando por qué estos campeones dominan este Draft tomando en cuenta los bans enemigos, los picks rivales y aliados, y el propósito táctico común que cumplen en la partida sin ir campeón por campeón.]
VOICE_END

CONTEXTO_DRAFT: {"role":"...","bans":[],"allies":[],"enemies":[],"suggested":[]}%s%s`, gameTitle, wrKnowledge, excludeClause, otpClause)
	}
}

func parseAureonSections(raw string) (screenText, voiceScript, draftCtx string) {
	working := raw
	if idx := strings.Index(working, "CONTEXTO_DRAFT:"); idx != -1 {
		draftCtx = strings.TrimSpace(working[idx+len("CONTEXTO_DRAFT:"):])
		if nl := strings.IndexAny(draftCtx, "\r\n"); nl != -1 {
			draftCtx = strings.TrimSpace(draftCtx[:nl])
		}
		working = strings.TrimSpace(working[:idx])
	}

	extractTag := func(src, startTag, endTag string) string {
		sIdx := strings.Index(src, startTag)
		if sIdx == -1 {
			return ""
		}
		after := src[sIdx+len(startTag):]
		eIdx := strings.Index(after, endTag)
		if eIdx == -1 {
			return strings.TrimSpace(after)
		}
		return strings.TrimSpace(after[:eIdx])
	}

	screenText = extractTag(working, "SCREEN_START", "SCREEN_END")
	voiceScript = extractTag(working, "VOICE_START", "VOICE_END")

	clean := func(s string) string {
		s = strings.ReplaceAll(s, "**", "")
		s = strings.ReplaceAll(s, "###", "")
		s = strings.ReplaceAll(s, "##", "")
		return strings.TrimSpace(s)
	}

	screenText = clean(screenText)
	voiceScript = clean(voiceScript)

	if screenText == "" {
		fallback, ctx := extractTextAndDraftContext(raw)
		screenText = fallback
		if draftCtx == "" {
			draftCtx = ctx
		}
	}
	if voiceScript == "" {
		voiceScript = screenText
	}
	return screenText, voiceScript, draftCtx
}

// AnalyzeDraftByModel ejecuta el análisis del Draft usando la arquitectura del modelo solicitado:
// - "classic": sin JSONs, respuesta rápida (Campeón + Runas + estrategia), voz local.
// - "flake": con JSONs de Wild Rift, razonamiento de bans/picks aliados y enemigos + runas, voz local.
// - "aureon": con JSONs de Wild Rift, salida dividida (pantalla rápida + guion de voz extendido para WaveNet).
func AnalyzeDraftByModel(ctx context.Context, modelTier string, base64Image string, mainRole, secondaryRole, autofillRole string, gameMode string, otpChampions string, lang string, excludeChampions ...string) (DraftAIResult, error) {
	if aiClient == nil {
		return DraftAIResult{}, fmt.Errorf("el cliente de IA no ha sido inicializado")
	}

	imgData, err := base64.StdEncoding.DecodeString(base64Image)
	if err != nil {
		log.Printf("Error decoding base64 image: %v", err)
		return DraftAIResult{}, fmt.Errorf("invalid image format")
	}

	selectedLang := "es"
	if strings.TrimSpace(lang) != "" {
		selectedLang = NormalizeLanguage(lang)
	}

	excludeList := ""
	if len(excludeChampions) > 0 && strings.TrimSpace(excludeChampions[0]) != "" {
		excludeList = strings.TrimSpace(excludeChampions[0])
	}

	tier := strings.ToLower(strings.TrimSpace(modelTier))
	var prompt string
	var maxTokens int32
	switch tier {
	case "flake":
		prompt = buildFlakePrompt(gameMode, otpChampions, selectedLang, excludeList)
		maxTokens = 1100
	case "aureon":
		prompt = buildAureonPrompt(gameMode, otpChampions, selectedLang, excludeList)
		maxTokens = 1300
	default:
		tier = "classic"
		prompt = buildClassicPrompt(gameMode, otpChampions, selectedLang, excludeList)
		maxTokens = 550
	}

	contents := []*genai.Content{
		{
			Role: "user",
			Parts: []*genai.Part{
				{Text: prompt},
				{InlineData: &genai.Blob{Data: imgData, MIMEType: "image/jpeg"}},
			},
		},
	}

	thinkingBudget := int32(0)
	cfg := &genai.GenerateContentConfig{
		MaxOutputTokens: maxTokens,
		ThinkingConfig: &genai.ThinkingConfig{
			ThinkingBudget: &thinkingBudget,
		},
	}

	resp, err := aiClient.Models.GenerateContent(ctx, "gemini-2.5-flash", contents, cfg)
	if err != nil || resp == nil {
		return DraftAIResult{}, fmt.Errorf("falló generación con modelo %s: %w", tier, err)
	}

	var tokens int32 = 0
	if resp.UsageMetadata != nil {
		tokens = resp.UsageMetadata.TotalTokenCount
		log.Printf("📊 [%s / gemini-2.5-flash] Tokens - Prompt: %d, Salida: %d, Total: %d",
			tier,
			resp.UsageMetadata.PromptTokenCount,
			resp.UsageMetadata.CandidatesTokenCount,
			resp.UsageMetadata.TotalTokenCount,
		)
	}

	rawText := resp.Text()
	if strings.TrimSpace(rawText) == "" {
		return DraftAIResult{ScreenText: "No clear recommendation could be generated.", Tokens: tokens}, nil
	}

	if tier == "aureon" {
		screenText, voiceScript, draftCtx := parseAureonSections(rawText)
		if draftCtx == "" {
			draftCtx = fmt.Sprintf(`{"role":"Auto","summary":%q}`, screenText)
		}
		return DraftAIResult{
			ScreenText:   screenText,
			VoiceScript:  voiceScript,
			DraftContext: draftCtx,
			Tokens:       tokens,
		}, nil
	}

	cleanText, draftCtx := extractTextAndDraftContext(rawText)
	if draftCtx == "" {
		draftCtx = fmt.Sprintf(`{"role":"Auto","summary":%q}`, cleanText)
	}
	return DraftAIResult{
		ScreenText:   cleanText,
		DraftContext: draftCtx,
		Tokens:       tokens,
	}, nil
}

func AnalyzeDraft(ctx context.Context, base64Image string, mainRole, secondaryRole, autofillRole string, gameMode string, otpChampions string, lang string, excludeChampions ...string) (string, string, int32, error) {
	res, err := AnalyzeDraftByModel(ctx, "classic", base64Image, mainRole, secondaryRole, autofillRole, gameMode, otpChampions, lang, excludeChampions...)
	return res.ScreenText, res.DraftContext, res.Tokens, err
}

// ReconsultDraftFromContext (Puntos 1.2 y 1.6):
// Reconsulta alternativas usando ÚNICAMENTE los datos internos que dejó la primera captura (sin reenviar imagen).
func ReconsultDraftFromContext(ctx context.Context, draftContext string, otpChampions string, gameMode string, lang string, excludeChampions string) (string, string, int32, error) {
	if aiClient == nil {
		return "", "", 0, fmt.Errorf("el cliente de IA no ha sido inicializado")
	}

	selectedLang := NormalizeLanguage(lang)
	isPC := strings.EqualFold(strings.TrimSpace(gameMode), "lol_pc") || strings.EqualFold(strings.TrimSpace(gameMode), "pc")
	gameTitle := "League of Legends: Wild Rift"
	wrCatalog := ""
	if isPC {
		gameTitle = "League of Legends (PC)"
	} else {
		wrCatalog = GetWildRiftChampionsContext()
	}

	var prompt string
	switch selectedLang {
	case "pt":
		prompt = fmt.Sprintf(`Você é um Analista Mestre e Challenger de %s.
Dados extraídos da captura do draft atual: %s
Campeões já sugeridos anteriormente (PROIBIDO REPETIR QUALQUER UM DELES): %s
OTP do jogador (se aplicável): %s
%s
Pense em uma NOVA resposta alternativa com campeões diferentes para a mesma rota e partida.
PROIBIDO incluir runas ou feitiços. Sem asteriscos (**).

ESTRUTURA EXATA:
Situação: [Breve foco tático para esta nova alternativa na mesma rota]
Por que esta escolha: [Por que este novo campeão vence a composição inimiga]

PLANO A: [Novo Campeão Principal]
• Plano de ação: [Quem focar/anular e como jogar a partida]

Recomendações semelhantes:
• [Novo Campeão 2]: [Por que é uma ótima opção alternativa em 1 linha]
• [Novo Campeão 3]: [Por que é uma ótima opção alternativa em 1 linha]`, gameTitle, draftContext, excludeChampions, otpChampions, wrCatalog)

	case "en":
		prompt = fmt.Sprintf(`You are a Master and Challenger Analyst for %s.
Data extracted from the current draft screenshot: %s
Previously suggested champions (STRICTLY FORBIDDEN TO REPEAT ANY OF THESE): %s
Player OTP (if any): %s
%s
Think of a NEW alternative response with different champions for the exact same role and match.
DO NOT include runes or summoner spells. No asterisks (**).

EXACT STRUCTURE:
Situation: [Brief tactical focus for this new alternative in the same role]
Why this pick: [Why this new champion counters the enemy composition]

PLAN A: [New Main Champion]
• Action plan: [Which enemy to target/counter and how to play the match]

Similar recommendations:
• [New Champion 2]: [Why it is a strong alternative in 1 line]
• [New Champion 3]: [Why it is a strong alternative in 1 line]`, gameTitle, draftContext, excludeChampions, otpChampions, wrCatalog)

	case "fr":
		prompt = fmt.Sprintf(`Tu es un Analyste Maître et Challenger de %s.
Données extraites de la capture du draft actuel : %s
Champions déjà suggérés (INTERDICTION STRICTE DE LES RÉPÉTER) : %s
OTP du joueur : %s
%s
Propose une NOUVELLE réponse alternative avec des champions différents pour le même rôle.
INTERDICTION d'inclure des runes ou des sorts. Pas d'astérisques (**).

STRUCTURE EXACTE :
Situation : [Bref angle tactique pour cette nouvelle alternative]
Pourquoi ce choix : [Pourquoi ce nouveau champion gagne contre la composition adverse]

PLAN A : [Nouveau Champion Principal]
• Plan d'action : [Quel ennemi cibler/contrer et comment jouer]

Recommandations similaires :
• [Nouveau Champion 2] : [Pourquoi c'est une bonne alternative en 1 ligne]
• [Nouveau Champion 3] : [Pourquoi c'est une bonne alternative en 1 ligne]`, gameTitle, draftContext, excludeChampions, otpChampions, wrCatalog)

	default:
		prompt = fmt.Sprintf(`Eres un Analista Maestro y Challenger de %s.
Datos extraídos de la captura de pantalla del draft actual: %s
Campeones ya recomendados anteriormente (ESTÁ ESTRICTAMENTE PROHIBIDO REPETIR CUALQUIERA DE ELLOS): %s
OTP del jugador (si aplica): %s
%s
Con estos datos de la partida, piensa en una NUEVA respuesta alternativa con campeones distintos para el mismo rol asignado.
PROHIBIDO dar consejos de runas o hechizos. PROHIBIDO usar asteriscos (**).

ESTRUCTURA EXACTA:
Situación: [Enfoque táctico breve para esta nueva alternativa en el mismo rol]
Por qué este pick: [Explicación clara de por qué este nuevo campeón es excelente opción en esta partida]

PLAN A: [Nuevo Campeón Principal]
• Plan de acción: [A qué rival priorizar o contrarrestar y sinergia con tu equipo]

Recomendaciones similares:
• [Nuevo Campeón 2]: [Por qué es una gran alternativa en 1 línea]
• [Nuevo Campeón 3]: [Por qué es una gran alternativa en 1 línea]`, gameTitle, draftContext, excludeChampions, otpChampions, wrCatalog)
	}

	contents := []*genai.Content{
		{
			Role: "user",
			Parts: []*genai.Part{
				{Text: prompt},
			},
		},
	}

	maxTokens := int32(900)
	thinkingBudget := int32(0)

	cfg := &genai.GenerateContentConfig{
		MaxOutputTokens: maxTokens,
		ThinkingConfig: &genai.ThinkingConfig{
			ThinkingBudget: &thinkingBudget,
		},
	}

	resp, err := aiClient.Models.GenerateContent(ctx, "gemini-2.5-flash", contents, cfg)
	if err != nil || resp == nil {
		return "", draftContext, 0, fmt.Errorf("falló reconsulta IA: %w", err)
	}

	var tokens int32 = 0
	if resp.UsageMetadata != nil {
		tokens = resp.UsageMetadata.TotalTokenCount
		log.Printf("📊 [Reconsulta Sin Imagen] Tokens - Prompt: %d, Salida: %d, Total: %d",
			resp.UsageMetadata.PromptTokenCount,
			resp.UsageMetadata.CandidatesTokenCount,
			resp.UsageMetadata.TotalTokenCount,
		)
	}

	cleanText, _ := extractTextAndDraftContext(resp.Text())
	return cleanText, draftContext, tokens, nil
}

// AnalyzeDraftChat (Puntos 1.8 y 2):
// Chatbot en tiempo real entrenado con los JSONs oficiales de Runas, Objetos y Campeones de Wild Rift.
func AnalyzeDraftChat(ctx context.Context, userMessage string, draftContext string, otpChampions string, gameMode string, lang string) (string, int32, error) {
	if aiClient == nil {
		return "", 0, fmt.Errorf("el cliente de IA no ha sido inicializado")
	}

	selectedLang := NormalizeLanguage(lang)
	isPC := strings.EqualFold(strings.TrimSpace(gameMode), "lol_pc") || strings.EqualFold(strings.TrimSpace(gameMode), "pc")
	gameTitle := "League of Legends: Wild Rift"
	wrKnowledge := ""
	if isPC {
		gameTitle = "League of Legends (PC)"
	} else {
		wrKnowledge = GetWildRiftChatContext(userMessage, draftContext)
	}

	if strings.TrimSpace(draftContext) == "" {
		draftContext = "Sin captura previa activa (consulta directa del jugador)."
	}

	var prompt string
	switch selectedLang {
	case "pt":
		prompt = fmt.Sprintf(`Você é o Coach Tático em tempo real de %s dentro do app Drafting.
Contexto atual da partida (extraído da captura): %s
%s
Pergunta do jogador: "%s"

REGRAS CRÍTICAS:
- Responda de forma direta, ultra concisa (máximo 80-100 palavras) e 100%% fiel ao Wild Rift atual.
- Se o jogador perguntar sobre runas, indique: 1 Runa Essencial + 3 Runas da Árvore Principal + 1 Runa Secundária que realmente existam na base acima.
- Se perguntar sobre itens/build, recomende apenas itens e botas nível 3 reais do Wild Rift.
- PROIBIDO usar asteriscos (**). Use apenas texto limpo e tópicos (•).`, gameTitle, draftContext, wrKnowledge, userMessage)

	case "en":
		prompt = fmt.Sprintf(`You are the real-time Tactical Coach for %s inside the Drafting app.
Current match context (from screenshot): %s
%s
Player question: "%s"

CRITICAL RULES:
- Answer directly, concisely (max 80-100 words), and 100%% accurately for current Wild Rift.
- If asked about runes, specify: 1 Keystone + 3 Primary Tree Runes + 1 Secondary Rune from the official Wild Rift database above.
- If asked about items/builds, only recommend real Wild Rift items and Tier 3 boots.
- DO NOT use asterisks (**). Use plain text and bullet points (•) only.`, gameTitle, draftContext, wrKnowledge, userMessage)

	case "fr":
		prompt = fmt.Sprintf(`Tu es le Coach Tactique en temps réel de %s dans l'application Drafting.
Contexte actuel de la partie : %s
%s
Question du joueur : "%s"

RÈGLES CRITIQUES :
- Réponds directement, de façon très concise (max 80-100 mots) et 100%% fidèle à Wild Rift.
- Si le joueur demande des runes, indique : 1 Rune Fondamentale + 3 Runes Principales + 1 Rune Secondaire existant dans Wild Rift.
- INTERDICTION d'utiliser des astérisques (**). Texte brut et puces (•) uniquement.`, gameTitle, draftContext, wrKnowledge, userMessage)

	default:
		prompt = fmt.Sprintf(`Eres el Entrenador Táctico en tiempo real de %s dentro de Drafting.
Contexto actual de la partida (detectado en la captura): %s
%s
Pregunta del jugador: "%s"

REGLAS CRÍTICAS:
- Responde directo al grano, muy conciso (máximo 80-100 palabras, lectura rápida en partida) y 100%% apegado a lo que existe realmente en Wild Rift (PROHIBIDO mezclar con LoL PC).
- Si pregunta por runas, dale exactamente el formato de Wild Rift: 1 Runa Clave + 3 Runas de Rama Principal + 1 Runa Secundaria usando solo las runas reales de la base de datos.
- Si pregunta por objetos o build, recomienda solo objetos y botas mejoradas reales de Wild Rift.
- PROHIBIDO usar asteriscos (**). Usa solo texto limpio y viñetas con punto (•).`, gameTitle, draftContext, wrKnowledge, userMessage)
	}

	contents := []*genai.Content{
		{
			Role: "user",
			Parts: []*genai.Part{
				{Text: prompt},
			},
		},
	}

	maxTokens := int32(700)
	thinkingBudget := int32(0)

	cfg := &genai.GenerateContentConfig{
		MaxOutputTokens: maxTokens,
		ThinkingConfig: &genai.ThinkingConfig{
			ThinkingBudget: &thinkingBudget,
		},
	}

	resp, err := aiClient.Models.GenerateContent(ctx, "gemini-2.5-flash", contents, cfg)
	if err != nil || resp == nil {
		return "", 0, fmt.Errorf("falló chat IA: %w", err)
	}

	var tokens int32 = 0
	if resp.UsageMetadata != nil {
		tokens = resp.UsageMetadata.TotalTokenCount
		log.Printf("📊 [Chat Tiempo Real] Tokens - Prompt: %d, Salida: %d, Total: %d",
			resp.UsageMetadata.PromptTokenCount,
			resp.UsageMetadata.CandidatesTokenCount,
			resp.UsageMetadata.TotalTokenCount,
		)
	}

	outText := resp.Text()
	outText = strings.ReplaceAll(outText, "**", "")
	outText = strings.ReplaceAll(outText, "###", "")
	outText = strings.ReplaceAll(outText, "##", "")
	outText = strings.TrimSpace(outText)
	return outText, tokens, nil
}

func buildManualDraftPrompt(mainRole, myChampion, enemyChampion, gameMode, lang string, excludeChampions ...string) string {
	isPC := strings.EqualFold(strings.TrimSpace(gameMode), "lol_pc") || strings.EqualFold(strings.TrimSpace(gameMode), "pc")
	gameTitle := "League of Legends: Wild Rift"
	wrContext := ""
	if isPC {
		gameTitle = "League of Legends (PC)"
	} else {
		wrContext = "\n" + GetWildRiftChampionsContext() + "\n" + GetWildRiftChatContext(myChampion+" "+enemyChampion, mainRole)
	}

	excludeList := ""
	if len(excludeChampions) > 0 && strings.TrimSpace(excludeChampions[0]) != "" {
		excludeList = strings.TrimSpace(excludeChampions[0])
	}

	normalizedLang := NormalizeLanguage(lang)
	hasMyChamp := strings.TrimSpace(myChampion) != ""

	switch normalizedLang {
	case "pt":
		if hasMyChamp {
			return fmt.Sprintf(`Você é um Treinador e Analista Mestre/Challenger de %s.
O jogador está na rota '%s' e jogará com '%s' enfrentando '%s' na rota.%s

Forneça um guia tático direto, rápido e acionável para os próximos 30 segundos:
- PROIBIDO USAR ASTERISCOS (**) OU ESTILOS MARKDOWN. Apenas texto limpo e tópicos com ponto (•).

ESTRUTURA EXATA:
Situação: [Diagnóstico em 1 frase curta do confronto %s vs %s]

PLANO DE JOGO:
• Feitiços: [Feitiços de invocador ideais contra este rival]
• Runas: [Runa essencial + 3 runas principais + 1 secundária do Wild Rift]
• Itens e Build: [Primeiros 3 itens prioritários e botas do Wild Rift]
• Tática de Linha: [Como punir o rival, níveis de pico de poder e cuidados principais]`, gameTitle, mainRole, myChampion, enemyChampion, wrContext, myChampion, enemyChampion)
		}
		excludeClause := ""
		if excludeList != "" {
			excludeClause = fmt.Sprintf("\nPROIBIDO sugerir qualquer um destes campeões já visualizados: %s.", excludeList)
		}
		return fmt.Sprintf(`Você é um Treinador e Analista Mestre/Challenger de %s.
O jogador joga na rota '%s' e o adversário direto escolheu '%s'.%s
Recomende o melhor campeão para contra-atacar (Counter) e vencer a rota.%s
- PROIBIDO USAR ASTERISCOS (**) OU ESTILOS MARKDOWN. Apenas texto limpo e tópicos com ponto (•).

ESTRUTURA EXATA:
Situação: [Diagnóstico em 1 frase curta das fraquezas de %s]

PLANO A: [Nome do Melhor Counter na rota %s]
• Por que vence: [Vantagem direta do kit de habilidades sobre %s]
• Feitiços: [Feitiços de invocador recomendados]
• Runas: [Runa essencial e secundárias prioritárias do Wild Rift]
• Itens essenciais: [Primeiros 2 itens recomendados contra %s]
• Tática de Linha: [Como jogar o confronto nos primeiros 5 minutos]

Recomendações semelhantes:
• [Campeão 2]: [Por que é uma boa alternativa contra %s]
• [Campeão 3]: [Por que é uma boa alternativa contra %s]`, gameTitle, mainRole, enemyChampion, wrContext, excludeClause, enemyChampion, mainRole, enemyChampion, enemyChampion, enemyChampion, enemyChampion)

	case "en":
		if hasMyChamp {
			return fmt.Sprintf(`You are a Master and Challenger Coach/Analyst for %s.
The player is in lane '%s' playing as '%s' facing '%s'.%s

Provide a direct, concise, and tactical guide for champion select (under 30s):
- DO NOT USE ASTERISKS (**) OR MARKDOWN STYLES. Plain text and bullet points (•) only.

EXACT STRUCTURE:
Situation: [1 short sentence diagnosing %s vs %s matchup]

TACTICAL PLAN:
• Spells: [Optimal summoner spells against this rival]
• Runes: [Keystone + 3 primary runes + 1 secondary rune from Wild Rift]
• Core Build: [First 3 core items and boots from Wild Rift]
• Lane Strategy: [How to trade, power spikes, and what to watch out for]`, gameTitle, mainRole, myChampion, enemyChampion, wrContext, myChampion, enemyChampion)
		}
		excludeClause := ""
		if excludeList != "" {
			excludeClause = fmt.Sprintf("\nSTRICTLY FORBIDDEN to suggest these champions already shown: %s.", excludeList)
		}
		return fmt.Sprintf(`You are a Master and Challenger Coach/Analyst for %s.
The player plays in '%s' lane and the direct lane opponent picked '%s'.%s
Recommend the optimal counter-pick champion to win lane.%s
- DO NOT USE ASTERISKS (**) OR MARKDOWN STYLES. Plain text and bullet points (•) only.

EXACT STRUCTURE:
Situation: [1 short sentence diagnosing %s's main weaknesses]

PLAN A: [Best Counter Champion for %s lane]
• Why it counters: [Direct kit advantage over %s]
• Spells: [Recommended summoner spells]
• Runes: [Optimal keystone and secondary runes from Wild Rift]
• Core Build: [First 2 items to counter %s]
• Lane Strategy: [How to dominate the matchup early game]

Similar recommendations:
• [Champion 2]: [Why it is a strong alternative against %s]
• [Champion 3]: [Why it is a strong alternative against %s]`, gameTitle, mainRole, enemyChampion, wrContext, excludeClause, enemyChampion, mainRole, enemyChampion, enemyChampion, enemyChampion, enemyChampion)

	case "fr":
		if hasMyChamp {
			return fmt.Sprintf(`Tu es un Coach et Analyste Maître/Challenger de %s.
Le joueur est sur la voie '%s' avec '%s' contre '%s'.%s

Donne un guide tactique direct et clair pour les 30 prochaines secondes :
- INTERDICTION D'UTILISER DES ASTÉRISQUES (**) OU DU MARKDOWN. Texte brut et puces (•) uniquement.

STRUCTURE EXACTE :
Situation : [Diagnostic en 1 phrase courte du match %s vs %s]

PLAN TACTIQUE :
• Sorts : [Sorts d'invocateur idéaux contre ce rival]
• Runes : [Rune fondamentale + runes secondaires de Wild Rift]
• Objets essentiels : [3 premiers objets prioritaires de Wild Rift]
• Tactique de voie : [Comment punir le rival et gérer les pics de puissance]`, gameTitle, mainRole, myChampion, enemyChampion, wrContext, myChampion, enemyChampion)
		}
		excludeClause := ""
		if excludeList != "" {
			excludeClause = fmt.Sprintf("\nINTERDICTION de suggérer ces champions déjà vus : %s.", excludeList)
		}
		return fmt.Sprintf(`Tu es un Coach et Analyste Maître/Challenger de %s.
Le joueur joue sur la voie '%s' et l'adversaire direct a choisi '%s'.%s
Recommande le meilleur champion pour contrer (Counter) et remporter la voie.%s
- INTERDICTION D'UTILISER DES ASTÉRISQUES (**) OU DU MARKDOWN. Texte brut et puces (•) uniquement.

STRUCTURE EXACTE :
Situation : [Diagnostic en 1 phrase courte des faiblesses de %s]

PLAN A : [Meilleur Champion Counter sur la voie %s]
• Pourquoi il gagne : [Avantage direct du kit contre %s]
• Sorts : [Sorts d'invocateur recommandés]
• Runes : [Rune fondamentale et secondaires prioritaires de Wild Rift]
• Objets essentiels : [2 premiers objets recommandés contre %s]
• Tactique de voie : [Comment dominer le face-à-face]

Recommandations similaires :
• [Champion 2] : [Pourquoi c'est une bonne alternative contre %s]
• [Champion 3] : [Pourquoi c'est une bonne alternative contre %s]`, gameTitle, mainRole, enemyChampion, wrContext, excludeClause, enemyChampion, mainRole, enemyChampion, enemyChampion, enemyChampion, enemyChampion)

	default: // "es"
		if hasMyChamp {
			return fmt.Sprintf(`Eres un Entrenador y Analista Maestro/Challenger de %s.
El jugador va en la línea '%s' jugando con '%s' contra '%s'.%s

Genera una guía táctica directa, clara y accionable para los 30 segundos del draft:
- FORMATO OBLIGATORIO: PROHIBIDO USAR ASTERISCOS (**) O ESTILOS MARKDOWN. Solo texto limpio y viñetas con punto (•).

ESTRUCTURA EXACTA:
Situación: [Diagnóstico en 1 frase corta del matchup %s vs %s]

PLAN TÁCTICO:
• Hechizos: [Hechizos de invocador óptimos de Wild Rift contra este rival]
• Runas: [1 Runa clave + 3 de rama principal + 1 secundaria reales de Wild Rift]
• Build de Objetos: [Primeros 3 objetos prioritarios y botas reales de Wild Rift]
• Táctica de Línea: [Cómo tradear, niveles de ventaja y principales precauciones]`, gameTitle, mainRole, myChampion, enemyChampion, wrContext, myChampion, enemyChampion)
		}
		excludeClause := ""
		if excludeList != "" {
			excludeClause = fmt.Sprintf("\nPROHIBIDO sugerir cualquiera de estos campeones ya visualizados: %s.", excludeList)
		}
		return fmt.Sprintf(`Eres un Entrenador y Analista Maestro/Challenger de %s.
El jugador va en la línea '%s' y el rival directo ya seleccionó a '%s'.%s
Recomienda el mejor contra-pick (Counter) para ganar la línea.%s
- FORMATO OBLIGATORIO: PROHIBIDO USAR ASTERISCOS (**) O ESTILOS MARKDOWN. Solo texto limpio y viñetas con punto (•).

ESTRUCTURA EXACTA:
Situación: [Diagnóstico en 1 frase corta de las debilidades de %s]

PLAN A: [Mejor Campeón Counter en %s]
• Por qué le gana: [Ventaja directa de habilidades sobre %s explicada con sencillez]
• Hechizos: [Hechizos de invocador recomendados en Wild Rift]
• Runas: [1 Runa clave + 3 principales + 1 secundaria reales de Wild Rift]
• Build clave: [Primeros 2 objetos y botas recomendados en Wild Rift contra %s]
• Táctica de Línea: [Cómo castigarlo en los primeros niveles]

Recomendaciones similares:
• [Campeón 2]: [Por qué funciona bien contra %s]
• [Campeón 3]: [Por qué funciona bien contra %s]`, gameTitle, mainRole, enemyChampion, wrContext, excludeClause, enemyChampion, mainRole, enemyChampion, enemyChampion, enemyChampion, enemyChampion)
	}
}

func AnalyzeManualDraft(ctx context.Context, mainRole, myChampion, enemyChampion, gameMode, lang string, excludeChampions ...string) (string, int32, error) {
	if aiClient == nil {
		return "", 0, fmt.Errorf("el cliente de IA no ha sido inicializado")
	}

	selectedLang := "es"
	if strings.TrimSpace(lang) != "" {
		selectedLang = NormalizeLanguage(lang)
	}

	prompt := buildManualDraftPrompt(mainRole, myChampion, enemyChampion, gameMode, selectedLang, excludeChampions...)

	contents := []*genai.Content{
		{
			Role: "user",
			Parts: []*genai.Part{
				{Text: prompt},
			},
		},
	}

	maxTokens := int32(1800)
	thinkingBudget := int32(0)

	models := []string{"gemini-2.5-flash"}
	var lastErr error
	var resp *genai.GenerateContentResponse
	var usedModel string

	for _, model := range models {
		cfg := &genai.GenerateContentConfig{
			MaxOutputTokens: maxTokens,
		}
		if strings.Contains(model, "2.5") {
			cfg.ThinkingConfig = &genai.ThinkingConfig{
				ThinkingBudget: &thinkingBudget,
			}
		}

		resp, lastErr = aiClient.Models.GenerateContent(ctx, model, contents, cfg)
		if lastErr == nil && resp != nil {
			usedModel = model
			log.Printf("✅ Análisis manual generado exitosamente con modelo: %s (lang=%s)", usedModel, selectedLang)
			break
		}
		log.Printf("⚠️ Modelo '%s' falló en manual draft: %v. Intentando siguiente modelo...", model, lastErr)
	}

	if lastErr != nil || resp == nil {
		return "", 0, fmt.Errorf("falló generación manual con modelos IA: %w", lastErr)
	}

	if resp.Text() != "" {
		var tokens int32 = 0
		if resp.UsageMetadata != nil {
			tokens = resp.UsageMetadata.TotalTokenCount
			log.Printf("📊 [Manual %s] Tokens - Prompt: %d, Salida: %d, Total: %d",
				usedModel,
				resp.UsageMetadata.PromptTokenCount,
				resp.UsageMetadata.CandidatesTokenCount,
				resp.UsageMetadata.TotalTokenCount,
			)
		}
		outText := resp.Text()
		outText = strings.ReplaceAll(outText, "**", "")
		outText = strings.ReplaceAll(outText, "###", "")
		outText = strings.ReplaceAll(outText, "##", "")
		outText = strings.TrimSpace(outText)
		return outText, tokens, nil
	}

	return "No se pudo generar recomendación manual.", 0, nil
}

// DraftVisionState representa el contrato DraftVisionJSON (Tarea 0.1) extraído de una captura de Wild Rift.
type DraftVisionState struct {
	ScreenType  string            `json:"screen_type"` // "pre_select" | "draft_picking" | "picked_in_draft" | "preparation_phase" | "loading_screen"
	Role        string            `json:"role"`
	DraftPhase  string            `json:"draft_phase"` // "first_pick" | "mid_draft" | "last_pick" | "full_locked"
	MySlot      int               `json:"my_slot"`     // 1..5 (slot/columna del jugador local)
	MyPick      string            `json:"my_pick"`
	Bans        []string          `json:"bans"`
	Allies      []string          `json:"allies"`
	Enemies     []string          `json:"enemies"`
	EnemyByRole map[string]string `json:"enemy_by_role,omitempty"`
}

func normalizeVisionRole(raw string, fallbackRole ...string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "baron", "barón", "top", "solo":
		return "Baron"
	case "jungle", "jungla", "jg":
		return "Jungle"
	case "dragon", "dragón", "adc", "bot", "duo", "dúo":
		return "Dragon"
	case "support", "soporte", "apoyo", "supp", "sup":
		return "Support"
	case "mid", "medio", "central":
		return "Mid"
	}
	if len(fallbackRole) > 0 && strings.TrimSpace(fallbackRole[0]) != "" && !strings.EqualFold(strings.TrimSpace(fallbackRole[0]), "auto") {
		return normalizeVisionRole(fallbackRole[0])
	}
	return "Mid"
}

func normalizeVisionScreenType(raw string, myPick string, allies, enemies, bans []string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "pre_select", "preselect", "pre_pick", "prepick":
		return "pre_select"
	case "draft_picking", "picking", "draft":
		return "draft_picking"
	case "picked_in_draft", "locked_in_draft":
		return "picked_in_draft"
	case "preparation_phase", "preparation", "prep":
		return "preparation_phase"
	case "loading_screen", "loading":
		return "loading_screen"
	}
	if strings.TrimSpace(myPick) != "" {
		return "picked_in_draft"
	}
	if len(allies) == 0 && len(enemies) == 0 && len(bans) == 0 {
		return "pre_select"
	}
	return "draft_picking"
}

func dedupVisionChampions(items []string, exclude ...string) []string {
	blocked := make(map[string]struct{}, len(exclude))
	for _, ex := range exclude {
		if k := strings.ToLower(strings.TrimSpace(ex)); k != "" {
			blocked[k] = struct{}{}
		}
	}
	seen := make(map[string]struct{}, len(items))
	out := make([]string, 0, len(items))
	for _, raw := range items {
		clean := strings.TrimSpace(raw)
		if clean == "" {
			continue
		}
		key := strings.ToLower(clean)
		if _, isBlocked := blocked[key]; isBlocked {
			continue
		}
		if _, exists := seen[key]; exists {
			continue
		}
		seen[key] = struct{}{}
		out = append(out, clean)
	}
	return out
}

func inferVisionPhase(rawPhase string, myPick string, mySlot int, allies []string, enemies []string) string {
	p := strings.ToLower(strings.TrimSpace(rawPhase))
	if strings.TrimSpace(myPick) != "" || p == "full_locked" || p == "locked" || (len(allies) >= 4 && len(enemies) >= 5) {
		return "full_locked"
	}
	if len(enemies) == 0 || p == "first_pick" {
		return "first_pick"
	}
	if mySlot >= 5 || len(enemies) >= 4 || p == "last_pick" {
		return "last_pick"
	}
	return "mid_draft"
}

func parseDraftVisionJSON(raw string, fallbackRole ...string) (DraftVisionState, error) {
	cleaned := strings.TrimSpace(raw)
	cleaned = strings.TrimPrefix(cleaned, "```json")
	cleaned = strings.TrimPrefix(cleaned, "```")
	cleaned = strings.TrimSuffix(cleaned, "```")
	cleaned = strings.TrimSpace(cleaned)

	if start := strings.Index(cleaned, "{"); start != -1 {
		if end := strings.LastIndex(cleaned, "}"); end > start {
			cleaned = cleaned[start : end+1]
		}
	}

	var state DraftVisionState
	if err := json.Unmarshal([]byte(cleaned), &state); err != nil {
		return DraftVisionState{}, err
	}
	state.Role = normalizeVisionRole(state.Role, fallbackRole...)
	state.MyPick = strings.TrimSpace(state.MyPick)
	state.Enemies = dedupVisionChampions(state.Enemies)

	// Nunca permitir que my_pick sea un campeón del equipo enemigo
	for _, en := range state.Enemies {
		if strings.EqualFold(en, state.MyPick) {
			state.MyPick = ""
			break
		}
	}

	allyExcludes := make([]string, 0, len(state.Enemies)+1)
	allyExcludes = append(allyExcludes, state.Enemies...)
	if state.MyPick != "" {
		allyExcludes = append(allyExcludes, state.MyPick)
	}
	state.Allies = dedupVisionChampions(state.Allies, allyExcludes...)

	state.ScreenType = normalizeVisionScreenType(state.ScreenType, state.MyPick, state.Allies, state.Enemies, state.Bans)
	if state.ScreenType == "pre_select" || state.ScreenType == "preparation_phase" || state.ScreenType == "loading_screen" {
		state.Bans = []string{}
	} else {
		banExcludes := make([]string, 0, len(state.Allies)+len(state.Enemies)+1)
		banExcludes = append(banExcludes, state.Allies...)
		banExcludes = append(banExcludes, state.Enemies...)
		if state.MyPick != "" {
			banExcludes = append(banExcludes, state.MyPick)
		}
		state.Bans = dedupVisionChampions(state.Bans, banExcludes...)
	}

	if len(state.EnemyByRole) > 0 {
		normMap := make(map[string]string, len(state.EnemyByRole))
		for k, v := range state.EnemyByRole {
			cleanVal := strings.TrimSpace(v)
			if cleanVal == "" {
				continue
			}
			normMap[normalizeVisionRole(k)] = cleanVal
		}
		state.EnemyByRole = normMap
	}

	if state.ScreenType == "preparation_phase" || state.ScreenType == "loading_screen" || state.ScreenType == "picked_in_draft" {
		state.DraftPhase = "full_locked"
	} else {
		state.DraftPhase = inferVisionPhase(state.DraftPhase, state.MyPick, state.MySlot, state.Allies, state.Enemies)
	}
	return state, nil
}

// ExtractDraftVision extrae únicamente el JSON compacto del estado del draft desde una captura de Wild Rift
// usando Gemini 2.5 Flash sin thinking (thinkingBudget=0) para máxima precisión y costo mínimo.
func ExtractDraftVision(ctx context.Context, base64Image string, fallbackRole ...string) (DraftVisionState, int32, error) {
	if aiClient == nil {
		return DraftVisionState{}, 0, fmt.Errorf("el cliente de IA no ha sido inicializado")
	}

	imgData, err := base64.StdEncoding.DecodeString(base64Image)
	if err != nil {
		return DraftVisionState{}, 0, fmt.Errorf("invalid image format")
	}

	const visionPrompt = `Extract the exact League of Legends: Wild Rift draft/loading state from this screenshot.
Return ONLY valid JSON matching this schema:
{"screen_type":"pre_select|draft_picking|picked_in_draft|preparation_phase|loading_screen","role":"Baron|Jungle|Mid|Dragon|Support","draft_phase":"first_pick|mid_draft|last_pick|full_locked","my_slot":0,"my_pick":"","bans":[],"allies":[],"enemies":[],"enemy_by_role":{}}

SCREEN TYPES & EXACT UI LAYOUTS:
1. "pre_select" ("¡PRESELECCIONA A UN CAMPEÓN!" / Pre-pick): Left blue column shows roles only, right red column shows empty "Jugador 1..5", no bans yet. Return bans:[], allies:[], enemies:[], my_pick:"", plus role & my_slot from the GOLD highlight.
2. "draft_picking" ("¡ELIGE TU CAMPEÓN!" / center 5x4 champion grid + CONFIRMAR/CONFIRM button):
   - bans: up to 10 banned champion icons across top-left (5) and top-right (5).
   - allies: locked/picked champions in LEFT BLUE column (excluding my_pick).
   - enemies: locked or hovered champions in RIGHT RED column (read text names AND clearly visible circular portraits).
   - Local player has a GOLD/ORANGE vertical bar + GOLD circle + GOLD role/nickname on the LEFT column. If showing a role name (e.g. "CALLE DEL BARÓN") or hovering before confirming, my_pick="".
3. "picked_in_draft" (e.g. "LOS OPONENTES ESTÁN ELIGIENDO", 3D champion in center, left & right columns still visible):
   - bans: top-left (5) + top-right (5) ban icons.
   - my_pick: champion name in the GOLD/ORANGE highlighted LEFT slot (also shown below the 3D model).
   - allies: other picked champions in LEFT BLUE column (excluding my_pick).
   - enemies: champions in RIGHT RED column (read BOTH uppercase text names AND hovered portraits with no text yet, e.g. Vel'Koz).
4. "preparation_phase" ("FASE DE PREPARACIÓN" / 5 allied 3D models standing in a row):
   - bans MUST be [] (there are NO bans shown here).
   - Top-left 5 blue-ring circles = 5 ALLIES. Top-right 5 red-ring circles = 5 ENEMIES (identify all 5 enemy portraits carefully!).
   - Bottom 5 nameplates = 5 ALLIES; the local player's champion name AND nickname are painted GOLD/ORANGE (others are white/gray). Put that champion in my_pick and the other 4 in allies.
5. "loading_screen" (2 rows of 5 vertical champion cards with % / mastery):
   - bans MUST be [].
   - Top 5 cards = ALLIES ordered left-to-right as Baron, Jungle, Mid, Dragon, Support. The local player's nickname is painted GOLD/ORANGE -> set my_slot (1..5), role from that column position, my_pick = that card's base champion, allies = other 4 top cards.
   - Bottom 5 cards = ENEMIES ordered left-to-right as Baron, Jungle, Mid, Dragon, Support -> fill enemies (5) and enemy_by_role ({"Baron":"...","Jungle":"...","Mid":"...","Dragon":"...","Support":"..."}).

STRICT ACCURACY RULES:
- BLUE team = allies + my_pick. RED team = enemies. NEVER mix teams.
- GOLD/YELLOW-ORANGE highlight ALWAYS identifies the local player (role, my_slot, my_pick).
- NEVER confuse a player's username/nickname (printed below the champion or role, e.g. "Sett Zed y Zeri") with a champion name.
- ALWAYS strip skin titles and return only the official base Wild Rift champion name (e.g. "Sett dragón de obsidiana" -> "Sett", "Evelynn K/DA HEATBRINGER de prestigio" -> "Evelynn", "Kai'Sa ángel de las balas" -> "Kai'Sa").
- Official Wild Rift champion names only. No explanations.`

	contents := []*genai.Content{
		{
			Role: "user",
			Parts: []*genai.Part{
				{Text: visionPrompt},
				{InlineData: &genai.Blob{Data: imgData, MIMEType: "image/jpeg"}},
			},
		},
	}

	thinkingBudget := int32(0)
	temp := float32(0.0)
	models := []string{"gemini-2.5-flash"}
	var resp *genai.GenerateContentResponse
	var lastErr error
	var usedModel string

	for attempt, m := range models {
		cfg := &genai.GenerateContentConfig{
			Temperature:      &temp,
			MaxOutputTokens:  320,
			ResponseMIMEType: "application/json",
			ThinkingConfig: &genai.ThinkingConfig{
				ThinkingBudget: &thinkingBudget,
			},
		}

		resp, lastErr = aiClient.Models.GenerateContent(ctx, m, contents, cfg)
		if lastErr == nil && resp != nil && strings.TrimSpace(resp.Text()) != "" {
			usedModel = m
			break
		}
		log.Printf("⚠️ [extract-vision intento %d] %s falló: %v", attempt+1, m, lastErr)
	}

	if lastErr != nil || resp == nil {
		return DraftVisionState{}, 0, fmt.Errorf("falló extracción de visión: %w", lastErr)
	}

	var tokens int32 = 0
	if resp.UsageMetadata != nil {
		tokens = resp.UsageMetadata.TotalTokenCount
		log.Printf("📊 [extract-vision / %s] Tokens - Prompt: %d, Salida: %d, Total: %d",
			usedModel,
			resp.UsageMetadata.PromptTokenCount,
			resp.UsageMetadata.CandidatesTokenCount,
			resp.UsageMetadata.TotalTokenCount,
		)
	}

	rawText := resp.Text()
	state, err := parseDraftVisionJSON(rawText, fallbackRole...)
	if err != nil {
		log.Printf("⚠️ [extract-vision] JSON inválido recibido de %s: %q | err=%v", usedModel, rawText, err)
		return DraftVisionState{}, tokens, fmt.Errorf("JSON de visión inválido: %w", err)
	}
	return state, tokens, nil
}

// VoiceDraftSlot representa un jugador aliado extraído por Gemini 2.5 Flash desde el recorte 1:1.
type VoiceDraftSlot struct {
	Nickname string `json:"nickname"`
	Champion string `json:"champion,omitempty"`
}

type voiceRosterResponse struct {
	Players []VoiceDraftSlot `json:"players"`
}

// ExtractVoiceDraftRoster usa Gemini 2.5 Flash estándar (sin thinking) sobre un recorte 1:1
// de la columna izquierda del draft de Wild Rift para extraer los nicknames EXACTOS
// (cualquier alfabeto: latino, ruso, chino, japonés, coreano, símbolos, mayúsculas/minúsculas)
// y el campeón seleccionado (solo informativo para la tarjeta).
func ExtractVoiceDraftRoster(ctx context.Context, base64Image string, mimeType string) ([]VoiceDraftSlot, int32, error) {
	if aiClient == nil {
		return nil, 0, fmt.Errorf("el cliente de IA no ha sido inicializado")
	}

	rawB64 := strings.TrimSpace(base64Image)
	if idx := strings.Index(rawB64, ","); idx >= 0 && strings.HasPrefix(rawB64, "data:") {
		rawB64 = rawB64[idx+1:]
	}
	imgData, err := base64.StdEncoding.DecodeString(rawB64)
	if err != nil || len(imgData) == 0 {
		return nil, 0, fmt.Errorf("formato de imagen inválido")
	}

	mime := strings.TrimSpace(strings.ToLower(mimeType))
	if mime != "image/png" && mime != "image/jpeg" && mime != "image/webp" {
		mime = "image/png"
	}

	const rosterPrompt = `You are an ultra-precise OCR engine for League of Legends: Wild Rift champion select.
This image is a 1:1 unscaled crop of the LEFT allied team column (up to 5 rows, top to bottom).
Each row shows:
- Optional UPPERCASE champion name on top (e.g. LEE SIN, GALIO, KAI'SA, RENEKTON) or a status like "Seleccionando..."
- The player's EXACT nickname directly below the champion name (sometimes wrapped onto 2 lines if long).

Return ONLY valid JSON with this exact schema:
{"players":[{"nickname":"ExactPlayerName","champion":"ChampionNameOrEmpty"}]}

STRICT RULES:
1. Preserve EVERY character of each nickname EXACTLY as rendered: uppercase, lowercase, spaces, numbers, symbols, accents, Cyrillic, Chinese, Japanese, Korean, etc.
2. If a long nickname wraps across 2 lines in the same row (for example "Sett Zed y Zeri" + "s" directly underneath), join it into the single nickname without adding stray characters.
3. NEVER put champion names, lane/role names (Baron, Jungle, Mid, Dragon, Support, Barón, Jungla, Central, Apoyo), or UI labels ("Seleccionando", "Picking", "Nivel de maestría") inside "nickname".
4. "champion" is optional display metadata: use the champion name in title case (e.g. "Lee Sin", "Kai'Sa") or "" if not picked yet.
5. Output up to 5 players in top-to-bottom order. No explanations.`

	contents := []*genai.Content{
		{
			Role: "user",
			Parts: []*genai.Part{
				{Text: rosterPrompt},
				{InlineData: &genai.Blob{Data: imgData, MIMEType: mime}},
			},
		},
	}

	thinkingBudget := int32(0)
	temp := float32(0.0)
	cfg := &genai.GenerateContentConfig{
		Temperature:      &temp,
		MaxOutputTokens:  256,
		ResponseMIMEType: "application/json",
		ThinkingConfig: &genai.ThinkingConfig{
			ThinkingBudget: &thinkingBudget,
		},
	}

	resp, err := aiClient.Models.GenerateContent(ctx, "gemini-2.5-flash", contents, cfg)
	if err != nil || resp == nil {
		return nil, 0, fmt.Errorf("falló lectura de nicknames con Gemini 2.5 Flash: %w", err)
	}

	var tokens int32
	if resp.UsageMetadata != nil {
		tokens = resp.UsageMetadata.TotalTokenCount
		log.Printf("📊 [voice-roster / gemini-2.5-flash] Tokens - Prompt: %d, Salida: %d, Total: %d",
			resp.UsageMetadata.PromptTokenCount,
			resp.UsageMetadata.CandidatesTokenCount,
			resp.UsageMetadata.TotalTokenCount,
		)
	}

	cleanJSON := strings.TrimSpace(resp.Text())
	cleanJSON = strings.TrimPrefix(cleanJSON, "```json")
	cleanJSON = strings.TrimPrefix(cleanJSON, "```")
	cleanJSON = strings.TrimSuffix(cleanJSON, "```")
	cleanJSON = strings.TrimSpace(cleanJSON)

	var parsed voiceRosterResponse
	if err := json.Unmarshal([]byte(cleanJSON), &parsed); err != nil {
		log.Printf("⚠️ [voice-roster] JSON inválido de gemini-2.5-flash: %q | err=%v", cleanJSON, err)
		return nil, tokens, fmt.Errorf("JSON de roster inválido: %w", err)
	}

	out := make([]VoiceDraftSlot, 0, 5)
	for _, p := range parsed.Players {
		nick := strings.TrimSpace(p.Nickname)
		if len([]rune(nick)) < 2 {
			continue
		}
		out = append(out, VoiceDraftSlot{
			Nickname: nick,
			Champion: strings.TrimSpace(p.Champion),
		})
		if len(out) >= 5 {
			break
		}
	}
	return out, tokens, nil
}

// GenerateDraftStrategyGuide genera la Mini-Guía Estratega para Botón 2 (solo texto/JSON, sin imagen).
func GenerateDraftStrategyGuide(
	ctx context.Context,
	myPick string,
	role string,
	allies []string,
	enemies []string,
	bans []string,
	lang string,
) (string, string, int32, error) {
	if aiClient == nil {
		return "", "", 0, fmt.Errorf("el cliente de IA no ha sido inicializado")
	}

	selectedLang := NormalizeLanguage(lang)
	alliesStr := strings.Join(allies, ", ")
	if alliesStr == "" {
		alliesStr = "desconocidos"
	}
	enemiesStr := strings.Join(enemies, ", ")
	if enemiesStr == "" {
		enemiesStr = "desconocidos"
	}
	bansStr := strings.Join(bans, ", ")
	if bansStr == "" {
		bansStr = "ninguno"
	}

	var prompt string
	switch selectedLang {
	case "en":
		prompt = fmt.Sprintf(`You are a Challenger Wild Rift strategic coach.
My champion: %s (Role: %s) | Allies: %s | Enemies: %s | Bans: %s
Write a concise mini-guide (NO asterisks **, NO #, NO rune/item lists since icons are already shown):
WHERE %s SHINES:
[1-2 concrete sentences]
TARGET & HELP:
• Focus: [Enemy to target and why]
• Help: [Ally to protect/play with and how]
EARLY GAME:
[2 concise sentences]
MID / LATE GAME:
[2 concise sentences]`, myPick, role, alliesStr, enemiesStr, bansStr, strings.ToUpper(myPick))
	case "pt":
		prompt = fmt.Sprintf(`Você é um coach estratégico Challenger de Wild Rift.
Meu campeão: %s (Rota: %s) | Aliados: %s | Inimigos: %s | Bans: %s
Escreva um mini-guia direto (SEM asteriscos **, SEM #, SEM listar runas ou itens):
ONDE %s BRILHA:
[1-2 frases concretas]
QUEM ATACAR E AJUDAR:
• Foco: [Qual inimigo atacar e por quê]
• Ajudar: [Qual aliado proteger/apoiar e como]
EARLY GAME:
[2 frases objetivas]
MID / LATE GAME:
[2 frases objetivas]`, myPick, role, alliesStr, enemiesStr, bansStr, strings.ToUpper(myPick))
	case "fr":
		prompt = fmt.Sprintf(`Tu es un coach stratégique Challenger de Wild Rift.
Mon champion : %s (Rôle : %s) | Alliés : %s | Ennemis : %s | Bans : %s
Écris un mini-guide concret (SANS astérisques **, SANS #, SANS lister runes ni objets) :
OÙ %s BRILLE :
[1-2 phrases concrètes]
QUI CIBLER ET AIDER :
• Cible : [Ennemi à viser et pourquoi]
• Aider : [Allié à protéger/aider et comment]
EARLY GAME :
[2 phrases directes]
MID / LATE GAME :
[2 phrases directes]`, myPick, role, alliesStr, enemiesStr, bansStr, strings.ToUpper(myPick))
	default:
		prompt = fmt.Sprintf(`Eres un coach estratégico Challenger de League of Legends: Wild Rift.
Mi campeón: %s (Rol: %s) | Aliados: %s | Enemigos: %s | Baneados: %s
Escribe una mini-guía directa y concreta (SIN asteriscos **, SIN #, SIN mencionar runas ni objetos porque el jugador ya los ve en imágenes):
DÓNDE BRILLA %s:
[1-2 frases concretas de lo que mejor hace tu campeón en ESTA partida]
A QUIÉN ATACAR Y AYUDAR:
• Atacar: [A qué enemigo concreto focusear/anular y por qué]
• Ayudar: [A qué aliado concreto ayudar o proteger y cómo]
EARLY GAME:
[2 frases concretas de fase de líneas y primeros objetivos]
MID / LATE GAME:
[2 frases concretas de peleas 5v5 y cierre de partida]`, myPick, role, alliesStr, enemiesStr, bansStr, strings.ToUpper(myPick))
	}

	contents := []*genai.Content{{Role: "user", Parts: []*genai.Part{{Text: prompt}}}}
	thinkingBudget := int32(0)
	modelsToTry := []string{"gemini-2.5-flash"}
	var resp *genai.GenerateContentResponse
	var lastErr error
	for _, m := range modelsToTry {
		cfg := &genai.GenerateContentConfig{MaxOutputTokens: 450}
		if m == "gemini-2.5-flash" {
			cfg.ThinkingConfig = &genai.ThinkingConfig{ThinkingBudget: &thinkingBudget}
		}
		resp, lastErr = aiClient.Models.GenerateContent(ctx, m, contents, cfg)
		if lastErr == nil && resp != nil && strings.TrimSpace(resp.Text()) != "" {
			break
		}
	}
	if lastErr != nil || resp == nil {
		return "", "", 0, fmt.Errorf("falló generación de mini-guía: %w", lastErr)
	}

	var tokens int32 = 0
	if resp.UsageMetadata != nil {
		tokens = resp.UsageMetadata.TotalTokenCount
	}
	clean := strings.TrimSpace(strings.ReplaceAll(strings.ReplaceAll(strings.ReplaceAll(resp.Text(), "**", ""), "###", ""), "##", ""))
	voiceScript := strings.ReplaceAll(strings.ReplaceAll(clean, "•", ""), "\n", ". ")
	return clean, voiceScript, tokens, nil
}

type CoachProfileImageInput struct {
	SlotID      string
	SlotLabel   string
	ImageBase64 string
}

const (
	Gemini25FlashInputCostPerMillion  = 0.30
	Gemini25FlashOutputCostPerMillion = 2.50
)

// EstimateGemini25FlashCostUSD calcula el costo real en USD de una llamada a gemini-2.5-flash.
func EstimateGemini25FlashCostUSD(promptTokens, outputTokens int32) float64 {
	inCost := (float64(promptTokens) / 1_000_000.0) * Gemini25FlashInputCostPerMillion
	outCost := (float64(outputTokens) / 1_000_000.0) * Gemini25FlashOutputCostPerMillion
	return inCost + outCost
}

type CoachProfileAnalysisResult struct {
	VisibleSummary string
	LocalAiMemory  string
	TokensUsed     int32
	CostUSD        float64
}

// AnalyzeCoachProfileImages analiza de 1 a 5 capturas de estadísticas de Wild Rift en una sola llamada
// a gemini-2.5-flash y genera:
//  1. visible_summary: diagnóstico claro y estructurado para mostrar en pantalla al jugador.
//  2. local_ai_memory: ficha compacta (~180-250 tokens) para inyectar en Aureon Chat
//     con el contexto real del usuario.
func AnalyzeCoachProfileImages(
	ctx context.Context,
	images []CoachProfileImageInput,
	previousMemory string,
	lang string,
) (CoachProfileAnalysisResult, error) {
	if aiClient == nil {
		return CoachProfileAnalysisResult{}, fmt.Errorf("el cliente de IA no ha sido inicializado")
	}
	if len(images) == 0 {
		return CoachProfileAnalysisResult{}, fmt.Errorf("se requiere al menos 1 imagen")
	}

	selectedLang := NormalizeLanguage(lang)
	var slotDesc strings.Builder
	parts := make([]*genai.Part, 0, len(images)+1)

	for i, img := range images {
		rawB64 := strings.TrimSpace(img.ImageBase64)
		if idx := strings.Index(rawB64, ","); idx != -1 {
			rawB64 = rawB64[idx+1:]
		}
		decoded, err := base64.StdEncoding.DecodeString(rawB64)
		if err != nil || len(decoded) == 0 {
			return CoachProfileAnalysisResult{}, fmt.Errorf("imagen inválida en campo %s", img.SlotID)
		}
		slotDesc.WriteString(fmt.Sprintf("%d) %s (%s)\n", i+1, img.SlotLabel, img.SlotID))
		parts = append(parts, &genai.Part{
			InlineData: &genai.Blob{Data: decoded, MIMEType: "image/jpeg"},
		})
	}

	prevBlock := ""
	if strings.TrimSpace(previousMemory) != "" {
		prevBlock = fmt.Sprintf("\nMEMORIA PREVIA DEL JUGADOR (intégrala y actualízala con las nuevas capturas sin perder datos válidos):\n%s\n", strings.TrimSpace(previousMemory))
	}

	langInstr := "Responde en español claro."
	switch selectedLang {
	case "en":
		langInstr = "Reply in clear English."
	case "pt":
		langInstr = "Responda em português do Brasil claro."
	case "fr":
		langInstr = "Réponds en français clair."
	}

	prompt := fmt.Sprintf(`Eres un Analista Challenger de League of Legends: Wild Rift.
El usuario subió libremente %d captura(s) de sus estadísticas personales en cualquier orden (pueden ser perfil general/radar, campeones masterizados, historial de partidas con objetos/KDA, datos de daño, impacto de runas, gráfica de oro o progreso de línea).
Identifica automáticamente qué muestra cada imagen.
%s%s
%s
Analiza con precisión todo lo que veas: rango, rol principal (niveles de calle), campeones más jugados/dominados y su winrate, gráfico radar (oro, daño, supervivencia, participación, objetivos), builds/objetos usados en partidas, daño de runas y patrones de victorias/derrotas.

Devuelve ÚNICAMENTE un JSON válido (sin markdown, sin bloques de código, sin asteriscos **) con estas 2 claves exactas:
{
  "visible_summary": "Diagnóstico estructurado para el jugador (máx 180 palabras): Rango y Rol fuerte, Campeones clave, 2 Fortalezas reales y 2 Debilidades concretas a corregir.",
  "local_ai_memory": "Ficha ultra-compacta de máximo 180 palabras con hechos numéricos exactos (rango, rol, pool, WR, builds, errores recurrentes y prioridades de mejora) lista para que un coach local pequeño responda preguntas personalizadas sobre este jugador."
}`, len(images), slotDesc.String(), prevBlock, langInstr)

	allParts := make([]*genai.Part, 0, len(parts)+1)
	allParts = append(allParts, &genai.Part{Text: prompt})
	allParts = append(allParts, parts...)

	contents := []*genai.Content{{Role: "user", Parts: allParts}}
	thinkingBudget := int32(0)
	cfg := &genai.GenerateContentConfig{
		MaxOutputTokens:  1100,
		ResponseMIMEType: "application/json",
		ThinkingConfig:   &genai.ThinkingConfig{ThinkingBudget: &thinkingBudget},
	}

	resp, err := aiClient.Models.GenerateContent(ctx, "gemini-2.5-flash", contents, cfg)
	if err != nil || resp == nil {
		return CoachProfileAnalysisResult{}, fmt.Errorf("falló análisis de perfil con Gemini: %w", err)
	}

	var tokens int32 = 0
	var costUSD float64 = 0
	if resp.UsageMetadata != nil {
		tokens = resp.UsageMetadata.TotalTokenCount
		outTokens := resp.UsageMetadata.CandidatesTokenCount + resp.UsageMetadata.ThoughtsTokenCount
		costUSD = EstimateGemini25FlashCostUSD(resp.UsageMetadata.PromptTokenCount, outTokens)
		log.Printf("📊 [coach-profile / gemini-2.5-flash] Images=%d | Prompt=%d | Output=%d | Total=%d | Cost=$%.5f",
			len(images),
			resp.UsageMetadata.PromptTokenCount,
			outTokens,
			resp.UsageMetadata.TotalTokenCount,
			costUSD,
		)
	} else {
		// Fallback conservador si no viene UsageMetadata
		costUSD = EstimateGemini25FlashCostUSD(int32(len(images)*1100+500), 600)
	}

	raw := strings.TrimSpace(resp.Text())
	raw = strings.TrimPrefix(raw, "```json")
	raw = strings.TrimPrefix(raw, "```")
	raw = strings.TrimSuffix(raw, "```")
	raw = strings.TrimSpace(raw)

	var parsed struct {
		VisibleSummary string `json:"visible_summary"`
		LocalAiMemory  string `json:"local_ai_memory"`
	}
	if err := json.Unmarshal([]byte(raw), &parsed); err != nil {
		cleanFallback := strings.ReplaceAll(raw, "**", "")
		return CoachProfileAnalysisResult{
			VisibleSummary: cleanFallback,
			LocalAiMemory:  cleanFallback,
			TokensUsed:     tokens,
			CostUSD:        costUSD,
		}, nil
	}

	return CoachProfileAnalysisResult{
		VisibleSummary: strings.TrimSpace(strings.ReplaceAll(parsed.VisibleSummary, "**", "")),
		LocalAiMemory:  strings.TrimSpace(strings.ReplaceAll(parsed.LocalAiMemory, "**", "")),
		TokensUsed:     tokens,
		CostUSD:        costUSD,
	}, nil
}

type CoachChatTurn struct {
	Role    string `json:"role"`
	Content string `json:"content"`
}

type CoachChatResult struct {
	Text         string
	PromptTokens int32
	OutputTokens int32
	TokensUsed   int32
	CostUSD      float64
}

// CoachChatReply genera la respuesta conversacional de Aureon Coach usando gemini-2.5-flash estándar
// (con ThinkingBudget=0 y MaxOutputTokens calibrado para respuestas útiles y ligeramente extensas
// en un rango de ~$0.001 a $0.002 por consulta).
func CoachChatReply(
	ctx context.Context,
	message string,
	history []CoachChatTurn,
	playerMemory string,
	screenshotContext string,
	lang string,
	mcpPatchContext ...string,
) (CoachChatResult, error) {
	if aiClient == nil {
		return CoachChatResult{}, fmt.Errorf("el cliente de IA no ha sido inicializado")
	}
	msg := strings.TrimSpace(message)
	if msg == "" {
		return CoachChatResult{}, fmt.Errorf("el mensaje no puede estar vacío")
	}

	selectedLang := NormalizeLanguage(lang)
	langInstr := "Responde siempre en español natural, cercano y claro."
	switch selectedLang {
	case "en":
		langInstr = "Always reply in natural, warm, clear English."
	case "pt":
		langInstr = "Responda sempre em português do Brasil natural, amigável e claro."
	case "fr":
		langInstr = "Réponds toujours en français naturel, bienveillant et clair."
	}

	var sysBuilder strings.Builder
	sysBuilder.WriteString("Eres Aureon, el Coach experto y amigo de League of Legends: Wild Rift dentro de la app Drafting.\n")
	sysBuilder.WriteString("Tu objetivo es ayudar al jugador a reflexionar sobre sus partidas, detectar errores concretos, mejorar su toma de decisiones (macro, oleadas, objetivos, builds, runas, matchups) y mantener una mentalidad sólida sin tilt.\n")
	sysBuilder.WriteString(langInstr + "\n")
	sysBuilder.WriteString("Reglas estrictas:\n")
	sysBuilder.WriteString("- Usa SOLO datos reales de Wild Rift (no confundas ítems de LoL PC; recuerda que en Wild Rift actual Reloj de arena de Zhonya y Cimitarra mercurial son objetos completos y las botas evolucionan a Nivel 3; jamás confundas objetos de tienda con runas).\n")
	sysBuilder.WriteString("- Sé conciso, directo y completo: responde en 120 a 200 palabras máximo (nunca te extiendas demasiado), siempre cerrando tus ideas por completo.\n")
	sysBuilder.WriteString("- Formato limpio: usa encabezados cortos (###), viñetas ÚNICAMENTE con guion (- ) y **negritas** para resaltar nombres o ideas clave. NO uses asteriscos simples (*) para listas ni cursivas.\n")
	sysBuilder.WriteString("- Cierra con 1 pregunta breve o mini-misión práctica para ayudar al jugador a reflexionar sobre su próxima partida.\n")

	if mem := strings.TrimSpace(playerMemory); mem != "" {
		if len(mem) > 1200 {
			mem = mem[:1200]
		}
		sysBuilder.WriteString("\n[PERFIL_DEL_JUGADOR]\n")
		sysBuilder.WriteString(mem)
		sysBuilder.WriteString("\nUsa este perfil de forma natural cuando sea relevante para personalizar tus consejos.\n")
	}

	if len(mcpPatchContext) > 0 {
		if rag := strings.TrimSpace(mcpPatchContext[0]); rag != "" {
			if len(rag) > 1400 {
				rag = rag[:1400]
			}
			sysBuilder.WriteString("\n")
			sysBuilder.WriteString(rag)
			sysBuilder.WriteString("\n")
		}
	}

	// Mantener solo los últimos 6 turnos (3 intercambios) truncados para acotar el costo de input
	const maxHistoryTurns = 6
	const maxTurnChars = 600
	startIdx := 0
	if len(history) > maxHistoryTurns {
		startIdx = len(history) - maxHistoryTurns
	}

	contents := make([]*genai.Content, 0, (len(history)-startIdx)+1)
	for _, h := range history[startIdx:] {
		c := strings.TrimSpace(h.Content)
		if c == "" {
			continue
		}
		if len(c) > maxTurnChars {
			c = c[:maxTurnChars] + "..."
		}
		role := "user"
		if strings.EqualFold(h.Role, "assistant") || strings.EqualFold(h.Role, "model") {
			role = "model"
		}
		// Garantizar alternancia estricta user/model (Gemini rechaza turnos consecutivos del mismo rol)
		if len(contents) == 0 && role == "model" {
			continue
		}
		if len(contents) > 0 && contents[len(contents)-1].Role == role {
			contents[len(contents)-1].Parts[0].Text += "\n" + c
			continue
		}
		contents = append(contents, &genai.Content{
			Role:  role,
			Parts: []*genai.Part{{Text: c}},
		})
	}

	var userPrompt strings.Builder
	if shot := strings.TrimSpace(screenshotContext); shot != "" {
		if len(shot) > 1600 {
			shot = shot[:1600]
		}
		userPrompt.WriteString("[DATOS_DE_CAPTURAS_OCR]\n")
		userPrompt.WriteString(shot)
		userPrompt.WriteString("\n\n")
	}
	userPrompt.WriteString(msg)

	if len(contents) > 0 && contents[len(contents)-1].Role == "user" {
		contents[len(contents)-1].Parts[0].Text += "\n" + userPrompt.String()
	} else {
		contents = append(contents, &genai.Content{
			Role:  "user",
			Parts: []*genai.Part{{Text: userPrompt.String()}},
		})
	}

	thinkingBudget := int32(0)
	temp := float32(0.45)
	cfg := &genai.GenerateContentConfig{
		SystemInstruction: &genai.Content{
			Parts: []*genai.Part{{Text: sysBuilder.String()}},
		},
		Temperature:     &temp,
		MaxOutputTokens: 650,
		ThinkingConfig:  &genai.ThinkingConfig{ThinkingBudget: &thinkingBudget},
	}

	resp, err := aiClient.Models.GenerateContent(ctx, "gemini-2.5-flash", contents, cfg)
	if err != nil || resp == nil {
		return CoachChatResult{}, fmt.Errorf("error generando respuesta de Aureon: %w", err)
	}

	var promptTok, outTok, totalTok int32
	var costUSD float64
	if resp.UsageMetadata != nil {
		promptTok = resp.UsageMetadata.PromptTokenCount
		outTok = resp.UsageMetadata.CandidatesTokenCount + resp.UsageMetadata.ThoughtsTokenCount
		totalTok = resp.UsageMetadata.TotalTokenCount
		costUSD = EstimateGemini25FlashCostUSD(promptTok, outTok)
		log.Printf("📊 [coach-chat / gemini-2.5-flash] Prompt=%d | Output=%d | Total=%d | Cost=$%.5f",
			promptTok, outTok, totalTok, costUSD,
		)
	} else {
		costUSD = 0.0015
	}

	replyText := strings.TrimSpace(resp.Text())
	if replyText == "" {
		return CoachChatResult{}, fmt.Errorf("Aureon devolvió una respuesta vacía")
	}
	replyText = trimIncompleteCoachEnding(replyText)

	return CoachChatResult{
		Text:         replyText,
		PromptTokens: promptTok,
		OutputTokens: outTok,
		TokensUsed:   totalTok,
		CostUSD:      costUSD,
	}, nil
}

// trimIncompleteCoachEnding evita que una respuesta se muestre cortada a mitad de palabra/oración
// si alguna vez llega al techo de MaxOutputTokens.
func trimIncompleteCoachEnding(text string) string {
	t := strings.TrimSpace(text)
	if t == "" {
		return t
	}
	last := t[len(t)-1]
	if last == '.' || last == '!' || last == '?' || last == ')' || last == '*' {
		return t
	}
	lastPunct := max(strings.LastIndex(t, "."), max(strings.LastIndex(t, "!"), strings.LastIndex(t, "?")))
	if lastPunct > int(float64(len(t))*0.55) {
		return strings.TrimSpace(t[:lastPunct+1])
	}
	return t
}
