package com.drafting.app

import android.content.Context
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject

/**
 * FASE 3.2 (V3 Multi-Agente) — Mini-RAG Offline Especializado de Wild Rift para Aureon Coach.
 *
 * Carga `assets/wr_coach_kb.json` (143 campeones, counters estrictos por línea, runas estructuradas,
 * objetos núcleo y situacionales filtrados por tipo de daño) e inyecta ÚNICAMENTE el bloque de hechos
 * correspondiente al Agente seleccionado por `CoachAgentRouter`.
 *
 * Beneficios clave:
 *  - Agente RUNAS jamás recibe objetos en su contexto -> 0% confusión runas vs objetos.
 *  - Agente COUNTERS filtra estrictamente por línea (ej. Top -> Baron) -> 0% junglas en Top.
 *  - Agente BUILDS filtra anti-curas/anti-escudos por `damage_class` -> jamás recomienda Orbe del olvido a Fiora.
 */
object CoachKnowledgeBase {

    private const val TAG = "CoachKnowledgeBase"
    private const val ASSET_FILE = "wr_coach_kb.json"

    @Volatile
    private var rootJson: JSONObject? = null

    private var normalizedNameToKey: Map<String, String> = emptyMap()
    private var knownItemNamesNorm: Set<String> = emptySet()

    fun ensureLoaded(context: Context) {
        if (rootJson != null) return
        synchronized(this) {
            if (rootJson != null) return
            try {
                val raw = context.assets.open(ASSET_FILE).bufferedReader(Charsets.UTF_8).use { it.readText() }
                val json = JSONObject(raw)
                val champs = json.optJSONObject("champions")
                val map = HashMap<String, String>()
                val items = HashSet<String>()
                if (champs != null) {
                    val keys = champs.keys()
                    while (keys.hasNext()) {
                        val k = keys.next()
                        map[CoachAgentRouter.normalize(k)] = k
                        val cObj = champs.optJSONObject(k)
                        val coreItems = jsonArrayToList(cObj?.optJSONArray("core_items"))
                        for (itName in coreItems) {
                            val norm = CoachAgentRouter.normalize(itName)
                            if (norm.length >= 6) items.add(norm)
                        }
                    }
                }
                // Agregar ítems situacionales comunes para el guardrail anti-confusión
                listOf(
                    "llamada del verdugo", "orbe del olvido", "chaleco de zarzas",
                    "recordatorio letal", "mecanoespada punki", "morellonomicon",
                    "malla de espinas", "colmillo de serpiente", "tridente de oceanida",
                    "reloj de arena de zhonya", "cimitarra mercurial", "fuerza de trinidad",
                    "calibrador de sterak", "cuchilla negra", "baile de la muerte"
                ).forEach { items.add(it) }

                normalizedNameToKey = map
                knownItemNamesNorm = items
                rootJson = json
                Log.i(TAG, "KB V3 cargada (${map.size} campeones, ${items.size} objetos verificados)")
            } catch (e: Throwable) {
                Log.e(TAG, "No se pudo cargar $ASSET_FILE: ${e.message}", e)
            }
        }
    }

    fun getKnownChampionsMap(context: Context): Map<String, String> {
        ensureLoaded(context)
        return normalizedNameToKey
    }

    fun getOfficialRunesFor(context: Context, championName: String?): String? {
        if (championName.isNullOrBlank()) return null
        ensureLoaded(context)
        val c = rootJson?.optJSONObject("champions")?.optJSONObject(championName) ?: return null
        val raw = c.optString("core_runes", "").trim()
        return raw.takeIf { it.isNotEmpty() }
    }

    fun findShopItemMentioned(context: Context, text: String): String? {
        ensureLoaded(context)
        val norm = CoachAgentRouter.normalize(text)
        for (itemNorm in knownItemNamesNorm) {
            if (norm.contains(itemNorm)) return itemNorm
        }
        return null
    }

    /**
     * Construye el contexto especializado para el Agente enrutado.
     */
    fun buildAgentContext(
        context: Context,
        decision: CoachAgentRouter.RoutingDecision,
        userText: String,
        screenshotJson: String?,
        lang: String
    ): String {
        ensureLoaded(context)
        val kb = rootJson ?: return ""
        val champsObj = kb.optJSONObject("champions") ?: return ""

        val sb = StringBuilder()
        sb.append("[AGENTE:${decision.agent.tag}]\n")

        when (decision.agent) {
            CoachAgentRouter.CoachAgent.COUNTERS ->
                appendCountersContext(sb, champsObj, decision)

            CoachAgentRouter.CoachAgent.RUNES ->
                appendRunesContext(sb, kb, champsObj, decision)

            CoachAgentRouter.CoachAgent.BUILDS ->
                appendBuildsContext(sb, kb, champsObj, decision)

            CoachAgentRouter.CoachAgent.STATS_PROFILE ->
                appendStatsContext(sb, kb, champsObj, decision, userText, screenshotJson)

            CoachAgentRouter.CoachAgent.MACRO_COACH ->
                appendMacroContext(sb, kb, champsObj, decision, userText)
        }

        return sb.toString().trim()
    }

    private fun appendCountersContext(
        sb: StringBuilder,
        champsObj: JSONObject,
        decision: CoachAgentRouter.RoutingDecision
    ) {
        if (decision.matchedChampions.isEmpty()) return
        for (name in decision.matchedChampions.take(2)) {
            val c = champsObj.optJSONObject(name) ?: continue
            val roles = jsonArrayToList(c.optJSONArray("roles"))
            val targetLane = resolveTargetLane(decision.requestedLane, roles)
            val byLaneObj = c.optJSONObject("countered_by_by_lane")
            val laneCounters = jsonArrayToList(byLaneObj?.optJSONArray(targetLane))
                .ifEmpty { jsonArrayToList(c.optJSONArray("countered_by")) }
                .take(4)

            val strongByLaneObj = c.optJSONObject("strong_against_by_lane")
            val laneStrong = jsonArrayToList(strongByLaneObj?.optJSONArray(targetLane))
                .ifEmpty { jsonArrayToList(c.optJSONArray("strong_against")) }
                .take(3)

            val dmg = c.optString("damage_type", "")
            val spike = c.optString("power_spike", "")
            val traits = jsonArrayToList(c.optJSONArray("traits")).take(2).joinToString(", ")

            sb.append("[MATCHUP_WR] Campeón: $name | Línea analizada: $targetLane (roles: ${roles.joinToString("/")}) | Daño: $dmg | Pico de poder: $spike")
            if (traits.isNotEmpty()) sb.append(" | Rasgos: $traits")
            if (laneCounters.isNotEmpty()) sb.append(" | COUNTERS_DE_${targetLane.uppercase()}: ${laneCounters.joinToString(", ")}")
            if (laneStrong.isNotEmpty()) sb.append(" | Fuerte contra en $targetLane: ${laneStrong.joinToString(", ")}")
            sb.append(".\n")

            // Agregar contexto breve del counter #1 para explicar POR QUÉ funciona
            val topCounter = laneCounters.firstOrNull()
            if (topCounter != null && topCounter != name) {
                val tc = champsObj.optJSONObject(topCounter)
                if (tc != null) {
                    val tcSpike = tc.optString("power_spike", "")
                    val tcTraits = jsonArrayToList(tc.optJSONArray("traits")).take(2).joinToString(", ")
                    val tcRunes = tc.optJSONObject("runes_parsed")?.optString("keystone", "") ?: ""
                    sb.append("[COUNTER_PRINCIPAL] $topCounter ($targetLane): spike=$tcSpike")
                    if (tcTraits.isNotEmpty()) sb.append(", rasgos=$tcTraits")
                    if (tcRunes.isNotEmpty()) sb.append(", runa_clave=$tcRunes")
                    sb.append(".\n")
                }
            }
        }
    }

    private fun appendRunesContext(
        sb: StringBuilder,
        kb: JSONObject,
        champsObj: JSONObject,
        decision: CoachAgentRouter.RoutingDecision
    ) {
        // IMPORTANTE: CERO menciones a objetos aquí para evitar confusión runas vs ítems.
        for (name in decision.matchedChampions.take(2)) {
            val c = champsObj.optJSONObject(name) ?: continue
            val roles = jsonArrayToList(c.optJSONArray("roles")).joinToString("/")
            val dmg = c.optString("damage_type", "")
            val spike = c.optString("power_spike", "")
            val runesObj = c.optJSONObject("runes_parsed")
            val keystone = runesObj?.optString("keystone", "") ?: ""
            val primary = runesObj?.optString("primary", "") ?: ""
            val secondary = runesObj?.optString("secondary", "") ?: ""
            val fullRunes = c.optString("core_runes", "")

            sb.append("[RUNAS_OFICIALES_WR] Campeón: $name ($roles, $dmg, spike: $spike)\n")
            if (keystone.isNotEmpty()) {
                sb.append("- Runa Clave (Keystone): $keystone\n")
                if (primary.isNotEmpty()) sb.append("- Rama Primaria: $primary\n")
                if (secondary.isNotEmpty()) sb.append("- Rama Secundaria: $secondary\n")
            } else if (fullRunes.isNotEmpty()) {
                sb.append("- Página oficial: $fullRunes\n")
            }
        }
        val runeRules = kb.optString("wr_rune_rules", "").trim()
        if (runeRules.isNotEmpty()) {
            sb.append("[REGLAS_RUNAS_WR] ").append(runeRules.take(140)).append("\n")
        }
    }

    private fun appendBuildsContext(
        sb: StringBuilder,
        kb: JSONObject,
        champsObj: JSONObject,
        decision: CoachAgentRouter.RoutingDecision
    ) {
        var primaryDmgClass = "ad_bruiser"
        for ((idx, name) in decision.matchedChampions.take(2).withIndex()) {
            val c = champsObj.optJSONObject(name) ?: continue
            val roles = jsonArrayToList(c.optJSONArray("roles")).joinToString("/")
            val dmg = c.optString("damage_type", "")
            val dmgClass = c.optString("damage_class", "ad_bruiser")
            if (idx == 0) primaryDmgClass = dmgClass
            val spike = c.optString("power_spike", "")
            val coreItems = jsonArrayToList(c.optJSONArray("core_items")).joinToString(", ")

            sb.append("[OBJETOS_OFICIALES_WR] Campeón: $name ($roles, $dmg, clase: $dmgClass, spike: $spike)\n")
            if (coreItems.isNotEmpty()) {
                sb.append("- Objetos núcleo: $coreItems\n")
            }
        }

        val sit = kb.optJSONObject("situational_guides")
        if (sit != null) {
            if (decision.wantsAntiHeal) {
                val ah = sit.optJSONObject("anti_heal")
                val rec = when (primaryDmgClass) {
                    "ap" -> ah?.optString("ap", "")
                    "tank" -> ah?.optString("tank", "")
                    "ad_carry" -> ah?.optString("ad_carry", "")
                    else -> ah?.optString("ad_bruiser", "")
                }
                if (!rec.isNullOrBlank()) {
                    sb.append("- Situacional Anti-curas (Heridas Graves para $primaryDmgClass): $rec\n")
                }
            }
            if (decision.wantsAntiShield) {
                val ash = sit.optJSONObject("anti_shield")
                val rec = if (primaryDmgClass == "ap") ash?.optString("ap", "") else ash?.optString("ad", "")
                if (!rec.isNullOrBlank()) {
                    sb.append("- Situacional Anti-escudos ($primaryDmgClass): $rec\n")
                }
            }
            if (decision.wantsAntiTank) {
                val at = sit.optJSONObject("anti_tank")
                val rec = when (primaryDmgClass) {
                    "ap" -> at?.optString("ap", "")
                    "ad_carry" -> at?.optString("ad_carry", "")
                    else -> at?.optString("ad_bruiser", "")
                }
                if (!rec.isNullOrBlank()) {
                    sb.append("- Situacional Anti-tanques ($primaryDmgClass): $rec\n")
                }
            }
            if (decision.wantsAntiBurst) {
                val ab = sit.optJSONObject("anti_cc_and_burst")
                val rec = when (primaryDmgClass) {
                    "ap" -> ab?.optString("ap", "")
                    "tank" -> ab?.optString("tank", "")
                    else -> ab?.optString("ad", "")
                }
                if (!rec.isNullOrBlank()) {
                    sb.append("- Situacional Defensivo / Anti-CC ($primaryDmgClass): $rec\n")
                }
            }
        }
        sb.append("[REGLAS_TIENDA_WR] En Wild Rift actual, Reloj de arena de Zhonya y Cimitarra mercurial son objetos completos (no encantamientos); las botas evolucionan a Nivel 3.\n")
    }

    private fun appendStatsContext(
        sb: StringBuilder,
        kb: JSONObject,
        champsObj: JSONObject,
        decision: CoachAgentRouter.RoutingDecision,
        userText: String,
        screenshotJson: String?
    ) {
        for (name in decision.matchedChampions.take(3)) {
            val c = champsObj.optJSONObject(name) ?: continue
            val roles = jsonArrayToList(c.optJSONArray("roles")).joinToString("/")
            val spike = c.optString("power_spike", "")
            val coreItems = jsonArrayToList(c.optJSONArray("core_items")).take(3).joinToString(", ")
            val coreRunes = c.optString("core_runes", "")
            sb.append("[CAMPEON_REF] $name ($roles, spike: $spike) | Objetos: $coreItems | Runas: $coreRunes.\n")
        }
        val pillars = kb.optJSONObject("macro_pillars")
        if (pillars != null) {
            val combined = CoachAgentRouter.normalize("$userText ${screenshotJson ?: ""}")
            if (combined.contains("gold_graph") || combined.contains("oro") || combined.contains("remonta")) {
                sb.append("[MACRO_REF] ").append(pillars.optString("cerrar_ventaja", "")).append("\n")
            }
            if (combined.contains("mastered") || combined.contains("pool") || combined.contains("winrate")) {
                sb.append("[POOL_REF] ").append(pillars.optString("champion_pool", "")).append("\n")
            }
            if (combined.contains("muert") || combined.contains("kda") || combined.contains("death")) {
                sb.append("[KDA_REF] ").append(pillars.optString("muertes_y_oro", "")).append("\n")
            }
        }
    }

    private fun appendMacroContext(
        sb: StringBuilder,
        kb: JSONObject,
        champsObj: JSONObject,
        decision: CoachAgentRouter.RoutingDecision,
        userText: String
    ) {
        for (name in decision.matchedChampions.take(2)) {
            val c = champsObj.optJSONObject(name) ?: continue
            val roles = jsonArrayToList(c.optJSONArray("roles")).joinToString("/")
            val spike = c.optString("power_spike", "")
            val traits = jsonArrayToList(c.optJSONArray("traits")).joinToString(", ")
            sb.append("[CAMPEON_MACRO] $name ($roles, spike: $spike, rasgos: $traits).\n")
        }
        val pillars = kb.optJSONObject("macro_pillars")
        if (pillars != null) {
            val norm = CoachAgentRouter.normalize(userText)
            if (norm.contains("oleada") || norm.contains("wave") || norm.contains("farm") || norm.contains("rotar")) {
                sb.append("[MACRO_OLEADAS] ").append(pillars.optString("oleadas_wr", "")).append("\n")
            }
            if (norm.contains("dragon") || norm.contains("heraldo") || norm.contains("baron") || norm.contains("objetivo")) {
                sb.append("[MACRO_OBJETIVOS] ").append(pillars.optString("objetivos", "")).append("\n")
            }
            if (norm.contains("ventaja") || norm.contains("cerrar") || norm.contains("throw") || norm.contains("remonta")) {
                sb.append("[MACRO_CERRAR] ").append(pillars.optString("cerrar_ventaja", "")).append("\n")
            }
            if (norm.contains("muero") || norm.contains("morir") || norm.contains("racha") || norm.contains("subir")) {
                sb.append("[MACRO_CONSISTENCIA] ").append(pillars.optString("muertes_y_oro", "")).append("\n")
            }
        }
    }

    private fun resolveTargetLane(requestedLane: String?, champRoles: List<String>): String {
        if (requestedLane != null && requestedLane in champRoles) return requestedLane
        if (requestedLane != null) return requestedLane
        return champRoles.firstOrNull() ?: "Baron"
    }

    private fun jsonArrayToList(arr: JSONArray?): List<String> {
        if (arr == null) return emptyList()
        val list = ArrayList<String>(arr.length())
        for (i in 0 until arr.length()) {
            val v = arr.optString(i, "").trim()
            if (v.isNotEmpty()) list.add(v)
        }
        return list
    }
}
