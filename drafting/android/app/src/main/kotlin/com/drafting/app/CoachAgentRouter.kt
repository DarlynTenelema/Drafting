package com.drafting.app

import java.text.Normalizer

/**
 * Enrutador Multi-Agente Especializado para Aureon Coach V3.
 *
 * Clasifica cada consulta en <1 ms en uno de 5 agentes minuciosamente especializados:
 *  1. COUNTERS      -> Counters por línea exacta, matchups y plan de fase de líneas.
 *  2. RUNES         -> Runas clave, ramas primaria/secundaria y hechizos (cero objetos).
 *  3. BUILDS        -> Objetos núcleo, botas nivel 3 y situacionales filtrados por daño.
 *  4. STATS_PROFILE -> Análisis de capturas de pantalla, perfil, champion pool y gráfica de oro.
 *  5. MACRO_COACH   -> Oleadas, rotaciones, objetivos, mentalidad/anti-tilt y coaching general.
 */
object CoachAgentRouter {

    enum class CoachAgent(val tag: String) {
        COUNTERS("COUNTERS"),
        RUNES("RUNAS"),
        BUILDS("BUILDS"),
        STATS_PROFILE("ESTADISTICAS"),
        MACRO_COACH("COACH")
    }

    data class RoutingDecision(
        val agent: CoachAgent,
        val requestedLane: String?,        // "Baron" | "Jungle" | "Mid" | "Dragon" | "Support" | null
        val matchedChampions: List<String>,
        val primaryChampion: String?,
        val secondaryChampion: String?,
        val wantsAntiHeal: Boolean,
        val wantsAntiShield: Boolean,
        val wantsAntiTank: Boolean,
        val wantsAntiBurst: Boolean
    )

    private val LANE_PATTERNS: List<Pair<String, Regex>> = listOf(
        "Baron" to Regex("(^|[^a-z0-9])(top|baron|toplane|top lane|solo lane|linea de baron|arriba)([^a-z0-9]|$)"),
        "Jungle" to Regex("(^|[^a-z0-9])(jg|jng|jungla|jungle|jungler|bosque)([^a-z0-9]|$)"),
        "Mid" to Regex("(^|[^a-z0-9])(mid|medio|midlane|mid lane|central|linea central)([^a-z0-9]|$)"),
        "Dragon" to Regex("(^|[^a-z0-9])(adc|bot|dragon|tirador|marksman|linea de dragon|duo lane)([^a-z0-9]|$)"),
        "Support" to Regex("(^|[^a-z0-9])(supp|sup|soporte|support|apoyo)([^a-z0-9]|$)")
    )

    private val RUNE_KEYWORDS = listOf(
        "runa", "runas", "rune", "runes", "keystone", "clave", "conquistador", "conqueror",
        "electrocutar", "electrocute", "garras del inmortal", "grasp", "cadencia letal",
        "lethal tempo", "aery", "cometa", "fase veloz", "phase rush", "primer golpe",
        "first strike", "hextello", "hexflash", "revestimiento", "triunfo", "valor",
        "precision", "dominacion", "inspiracion", "hechizo", "hechizos", "summoner", "destello", "prender"
    )

    private val BUILD_KEYWORDS = listOf(
        "build", "builds", "objeto", "objetos", "item", "items", "armar", "armarme", "armo",
        "comprar", "compro", "compra", "tienda", "bota", "botas", "boots", "zhonya",
        "cortacura", "cortacuras", "antiheal", "anti-heal", "heridas graves", "grievous",
        "antiescudo", "anti-escudo", "antishield", "anti-shield", "penetracion", "armadura",
        "resistencia magica", "encantamiento", "trinidad", "sterak", "liandry", "morello", "cuchilla"
    )

    private val COUNTER_KEYWORDS = listOf(
        "counter", "counters", "contrarrestar", "contrarresto", "ganarle", "ganar contra",
        "jugar contra", "matchup", "matchups", "enfrentamiento", "enfrentar", "parar a",
        "frenar a", "quien le gana", "que le hace counter", "como le gano", "beat ",
        "against ", "vs ", "contra ", "linea contra", "duelo contra", "sufrir contra", "me cuesta"
    )

    private val STATS_KEYWORDS = listOf(
        "captura", "capturas", "screenshot", "perfil", "estadistica", "estadisticas", "stats",
        "masterizado", "masterizados", "champion pool", "pool", "winrate", "wr ", "kda",
        "grafica de oro", "gold graph", "historial", "racha", "subir de rango", "climb"
    )

    fun route(
        userMessage: String,
        history: List<Map<String, String>>,
        screenshotJson: String?,
        knownChampions: Map<String, String> // normalized -> canonical
    ): RoutingDecision {
        val normMsg = normalize(userMessage)
        val normShot = normalize(screenshotJson ?: "")

        // 1. Detectar línea explícita en mensaje actual (o en último turno del usuario si es seguimiento)
        var detectedLane = detectLane(normMsg)
        if (detectedLane == null) {
            val lastUserTurn = history.lastOrNull { it["role"] == "user" }?.get("content")
            if (!lastUserTurn.isNullOrBlank()) {
                detectedLane = detectLane(normalize(lastUserTurn))
            }
        }

        // 2. Detectar campeones en mensaje actual; si faltan, heredar de captura o historial reciente
        val currentChamps = extractChampions(normMsg, knownChampions, maxCount = 3)
        val shotChamps = if (normShot.isNotEmpty()) extractChampions(normShot, knownChampions, maxCount = 3) else emptyList()
        val historyChamps = if (currentChamps.isEmpty()) {
            val recentText = history.takeLast(2).joinToString(" ") { it["content"] ?: "" }
            extractChampions(normalize(recentText), knownChampions, maxCount = 2)
        } else {
            emptyList()
        }

        val mergedChamps = LinkedHashSet<String>()
        mergedChamps.addAll(currentChamps)
        for (c in shotChamps) if (mergedChamps.size < 3) mergedChamps.add(c)
        for (c in historyChamps) if (mergedChamps.size < 3) mergedChamps.add(c)
        val champsList = mergedChamps.toList()

        // 3. Puntaje minucioso por agente
        var runeScore = countMatches(normMsg, RUNE_KEYWORDS) * 4
        var buildScore = countMatches(normMsg, BUILD_KEYWORDS) * 4
        var counterScore = countMatches(normMsg, COUNTER_KEYWORDS) * 4
        var statsScore = countMatches(normMsg, STATS_KEYWORDS) * 3

        // Señales fuertes explícitas
        if (normMsg.contains("runa") || normMsg.contains("rune")) runeScore += 8
        if (normMsg.contains("build") || normMsg.contains("objeto") || normMsg.contains("item")) buildScore += 8
        if (normMsg.contains("counter") || normMsg.contains("contrarrestar")) counterScore += 8

        // Si el usuario adjuntó una captura real (no solo [PERFIL_JUGADOR])
        val hasScreenshotPayload = !screenshotJson.isNullOrBlank() &&
            (screenshotJson.contains("\"screen\"") || screenshotJson.contains("\"screenshots\""))
        if (hasScreenshotPayload) {
            statsScore += 6
            if (screenshotJson!!.contains("rune_stats") && runeScore > 0) runeScore += 4
            if (screenshotJson.contains("item_history") && buildScore > 0) buildScore += 4
        }

        val agent = when {
            runeScore >= buildScore && runeScore >= counterScore && runeScore >= statsScore && runeScore >= 4 ->
                CoachAgent.RUNES
            buildScore >= counterScore && buildScore >= statsScore && buildScore >= 4 ->
                CoachAgent.BUILDS
            counterScore >= statsScore && counterScore >= 4 ->
                CoachAgent.COUNTERS
            hasScreenshotPayload || statsScore >= 4 ->
                CoachAgent.STATS_PROFILE
            else ->
                CoachAgent.MACRO_COACH
        }

        val combinedForTriggers = "$normMsg $normShot"
        val wantsAntiHeal = combinedForTriggers.contains("cura") || combinedForTriggers.contains("heal") ||
            combinedForTriggers.contains("sustain") || combinedForTriggers.contains("regenera") ||
            champsList.any { it in setOf("Darius", "Aatrox", "Warwick", "Soraka", "Dr. Mundo", "Vladimir", "Swain", "Yuumi", "Fiora", "Volibear") }
        val wantsAntiShield = combinedForTriggers.contains("escudo") || combinedForTriggers.contains("shield") ||
            champsList.any { it in setOf("Lulu", "Seraphine", "Sett", "Karma", "Janna", "Braum", "Riven", "Mordekaiser", "Ambessa") }
        val wantsAntiTank = combinedForTriggers.contains("tanque") || combinedForTriggers.contains("tank") ||
            combinedForTriggers.contains("armadura") ||
            champsList.any { it in setOf("Malphite", "Ornn", "Dr. Mundo", "Sion", "Cho'Gath", "Nautilus", "Leona", "Maokai") }
        val wantsAntiBurst = combinedForTriggers.contains("burst") || combinedForTriggers.contains("asesino") ||
            combinedForTriggers.contains("zhonya") || combinedForTriggers.contains("cc") || combinedForTriggers.contains("one shot")

        return RoutingDecision(
            agent = agent,
            requestedLane = detectedLane,
            matchedChampions = champsList,
            primaryChampion = champsList.getOrNull(0),
            secondaryChampion = champsList.getOrNull(1),
            wantsAntiHeal = wantsAntiHeal,
            wantsAntiShield = wantsAntiShield,
            wantsAntiTank = wantsAntiTank,
            wantsAntiBurst = wantsAntiBurst
        )
    }

    private fun detectLane(normText: String): String? {
        for ((lane, regex) in LANE_PATTERNS) {
            if (regex.containsMatchIn(normText)) return lane
        }
        return null
    }

    private fun extractChampions(
        normText: String,
        knownChampions: Map<String, String>,
        maxCount: Int
    ): List<String> {
        if (normText.isBlank()) return emptyList()
        // Ordenar por longitud descendente para priorizar nombres compuestos ("dr mundo", "lee sin", "master yi")
        val found = mutableListOf<Pair<Int, String>>()
        for ((normName, canonical) in knownChampions) {
            if (normName.length < 3) continue
            val pattern = Regex("(^|[^a-z0-9])${Regex.escape(normName)}([^a-z0-9]|$)")
            val match = pattern.find(normText)
            if (match != null) {
                found.add(match.range.first to canonical)
            }
        }
        return found.sortedBy { it.first }.map { it.second }.distinct().take(maxCount)
    }

    private fun countMatches(text: String, keywords: List<String>): Int {
        var hits = 0
        for (kw in keywords) {
            if (text.contains(kw)) hits++
        }
        return hits
    }

    fun normalize(s: String): String {
        val decomposed = Normalizer.normalize(s, Normalizer.Form.NFD)
        return decomposed
            .replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")
            .lowercase()
    }
}
