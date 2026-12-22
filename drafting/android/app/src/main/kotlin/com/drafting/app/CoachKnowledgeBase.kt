package com.drafting.app

import android.content.Context
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject

/**
 * FASE 1 (V4 OTA Multi-Agente) — Mini-RAG Dinámico de Wild Rift para Aureon Coach.
 *
 * Fuente primaria: `V4KnowledgeStore` (`filesDir/v4_knowledge/` OTA -> fallback `assets/v4/`):
 *  - Lee `champions/index.json` (144+ campeones, incluye nuevos parches sin actualizar APK)
 *  - Lee `champions/otp_builds/{lane}.json`, `catalog/items/{rama}.json`, `core/synergies_counters.json`
 *    y `world/patch_meta.json`
 *  - Usa `V4ReasoningEngine.analyzeMatchup(...)` para builds adaptativas, Botas Nv. 3,
 *    hechizos e ítems nuevos descubiertos en el parche.
 *
 * Mantiene `assets/wr_coach_kb.json` solo como respaldo/enriquecimiento de pilares de macro
 * si algún campo no estuviera en V4, recargando automáticamente cuando llega un parche OTA nuevo.
 */
object CoachKnowledgeBase {

    private const val TAG = "CoachKnowledgeBase"
    private const val LEGACY_ASSET_FILE = "wr_coach_kb.json"

    @Volatile
    private var legacyRootJson: JSONObject? = null

    @Volatile
    private var v4ChampsJson: JSONObject? = null

    @Volatile
    private var v4SynergiesJson: JSONObject? = null

    @Volatile
    private var v4PatchMetaJson: JSONObject? = null

    @Volatile
    private var loadedPatchKey: String = ""

    private var normalizedNameToKey: Map<String, String> = emptyMap()
    private var knownItemNamesNorm: Set<String> = emptySet()

    fun invalidate() {
        synchronized(this) {
            v4ChampsJson = null
            v4SynergiesJson = null
            v4PatchMetaJson = null
            loadedPatchKey = ""
        }
    }

    fun ensureLoaded(context: Context) {
        val currentPatch = V4KnowledgeStore.getPatchVersion(context)
        if (v4ChampsJson != null && loadedPatchKey == currentPatch) return
        if (v4ChampsJson == null && legacyRootJson != null && currentPatch.isEmpty()) return

        synchronized(this) {
            val latestPatch = V4KnowledgeStore.getPatchVersion(context)
            if (v4ChampsJson != null && loadedPatchKey == latestPatch) return

            // 1. Cargar legado como respaldo de macro_pillars / guías
            if (legacyRootJson == null) {
                try {
                    val raw = context.assets.open(LEGACY_ASSET_FILE).bufferedReader(Charsets.UTF_8).use { it.readText() }
                    legacyRootJson = JSONObject(raw)
                } catch (e: Throwable) {
                    Log.w(TAG, "Respaldo legado $LEGACY_ASSET_FILE no disponible: ${e.message}")
                }
            }

            val map = HashMap<String, String>()
            val items = HashSet<String>()

            // 2. Fuente primaria V4 OTA (champions/index.json + ramas de ítems)
            val v4Index = V4KnowledgeStore.readJson(context, "champions/index.json")
            val v4Champs = v4Index?.optJSONObject("champions")
            v4ChampsJson = v4Champs
            v4SynergiesJson = V4KnowledgeStore.readJson(context, "core/synergies_counters.json")
            v4PatchMetaJson = V4KnowledgeStore.readJson(context, "world/patch_meta.json")

            if (v4Champs != null) {
                val keys = v4Champs.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    map[CoachAgentRouter.normalize(k)] = k
                    val aliases = v4Champs.optJSONObject(k)?.optJSONArray("aliases")
                    if (aliases != null) {
                        for (i in 0 until aliases.length()) {
                            val alias = aliases.optString(i, "").trim()
                            if (alias.isNotEmpty()) {
                                map[CoachAgentRouter.normalize(alias)] = k
                            }
                        }
                    }
                }

                // Cargar TODOS los ítems oficiales de las ramas V4 para el guardrail anti-confusión
                val taxonomy = V4KnowledgeStore.readJson(context, "core/taxonomy.json")
                val branchesObj = taxonomy?.optJSONObject("item_branches")
                if (branchesObj != null) {
                    val bKeys = branchesObj.keys()
                    while (bKeys.hasNext()) {
                        val bId = bKeys.next()
                        val rel = branchesObj.optString(bId, "")
                        if (rel.isEmpty()) continue
                        val doc = V4KnowledgeStore.readJson(context, rel) ?: continue
                        val arr = doc.optJSONArray("upgraded_items")
                            ?: doc.optJSONArray("tier3_boots")
                            ?: doc.optJSONArray("boots_tier3")
                            ?: continue
                        for (i in 0 until arr.length()) {
                            val name = arr.optJSONObject(i)?.optString("name", "")?.trim().orEmpty()
                            val norm = CoachAgentRouter.normalize(name)
                            if (norm.length >= 6) items.add(norm)
                        }
                    }
                }
            }

            // 3. Fallback si V4 aún no estuviera disponible
            if (map.isEmpty()) {
                val legacyChamps = legacyRootJson?.optJSONObject("champions")
                if (legacyChamps != null) {
                    val keys = legacyChamps.keys()
                    while (keys.hasNext()) {
                        val k = keys.next()
                        map[CoachAgentRouter.normalize(k)] = k
                        val coreItems = jsonArrayToList(legacyChamps.optJSONObject(k)?.optJSONArray("core_items"))
                        for (itName in coreItems) {
                            val norm = CoachAgentRouter.normalize(itName)
                            if (norm.length >= 6) items.add(norm)
                        }
                    }
                }
            }

            // Ítems situacionales base para el guardrail anti-confusión
            listOf(
                "llamada del verdugo", "orbe del olvido", "chaleco de zarzas",
                "recordatorio letal", "mecanoespada punki", "morellonomicon",
                "malla de espinas", "colmillo de serpiente", "tridente de oceanida",
                "reloj de arena de zhonya", "cimitarra mercurial", "fuerza de trinidad",
                "calibrador de sterak", "cuchilla negra", "baile de la muerte"
            ).forEach { items.add(it) }

            normalizedNameToKey = map
            knownItemNamesNorm = items
            loadedPatchKey = latestPatch
            Log.i(
                TAG,
                "KB V4 cargada (parche=${latestPatch.ifEmpty { "legacy" }}, ${map.size} entradas de campeones, ${items.size} objetos verificados)"
            )
        }
    }

    fun getKnownChampionsMap(context: Context): Map<String, String> {
        ensureLoaded(context)
        return normalizedNameToKey
    }

    fun getOfficialRunesFor(context: Context, championName: String?): String? {
        if (championName.isNullOrBlank()) return null
        ensureLoaded(context)
        if (v4ChampsJson != null) {
            return resolveV4Runes(context, championName, null)
        }
        val c = legacyRootJson?.optJSONObject("champions")?.optJSONObject(championName) ?: return null
        return c.optString("core_runes", "").trim().takeIf { it.isNotEmpty() }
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
     * Construye el contexto especializado para el Agente enrutado usando V4 OTA en vivo.
     */
    fun buildAgentContext(
        context: Context,
        decision: CoachAgentRouter.RoutingDecision,
        userText: String,
        screenshotJson: String?,
        lang: String
    ): String {
        ensureLoaded(context)
        val sb = StringBuilder()
        val patch = loadedPatchKey.ifEmpty { "7.3h" }
        sb.append("[AGENTE:${decision.agent.tag}]\n")
        sb.append("[PARCHE_WR_ACTIVO] $patch\n")

        when (decision.agent) {
            CoachAgentRouter.CoachAgent.COUNTERS ->
                appendCountersContext(context, sb, decision)

            CoachAgentRouter.CoachAgent.RUNES ->
                appendRunesContext(context, sb, decision)

            CoachAgentRouter.CoachAgent.BUILDS ->
                appendBuildsContext(context, sb, decision)

            CoachAgentRouter.CoachAgent.STATS_PROFILE ->
                appendStatsContext(context, sb, decision, userText, screenshotJson)

            CoachAgentRouter.CoachAgent.MACRO_COACH ->
                appendMacroContext(context, sb, decision, userText)
        }

        return sb.toString().trim()
    }

    private fun resolveV4Runes(context: Context, champName: String, requestedLane: String?): String? {
        val c = v4ChampsJson?.optJSONObject(champName) ?: return null
        val roles = jsonArrayToList(c.optJSONArray("roles"))
        val lane = resolveTargetLane(requestedLane, roles)
        val otpDoc = V4KnowledgeStore.readJson(context, "champions/otp_builds/${lane.lowercase()}.json")
        val builds = otpDoc?.optJSONObject("champions")?.optJSONObject(champName)?.optJSONArray("builds")
        val fromOtp = builds?.optJSONObject(0)?.optString("runes", "")?.trim().orEmpty()
        if (fromOtp.isNotEmpty()) return fromOtp

        // Si es un campeón nuevo sin OTP, V4ReasoningEngine infiere sus runas desde catalog/runes/
        val analysis = V4ReasoningEngine.analyzeMatchup(
            context = context,
            champion = champName,
            role = lane,
            allies = emptyList(),
            enemies = emptyList()
        )
        return analysis?.runes?.takeIf { it.isNotBlank() }
    }

    private fun parsePowerSpike(c: JSONObject?): String {
        val curve = c?.optJSONArray("power_curve")
        if (curve != null && curve.length() >= 3) {
            val early = curve.optInt(0, 2)
            val mid = curve.optInt(1, 2)
            val late = curve.optInt(2, 2)
            return when {
                late >= early && late >= mid -> "late_game"
                early >= mid && early >= late -> "early_game"
                else -> "mid_game"
            }
        }
        return "mid_game"
    }

    private fun deriveDamageClass(c: JSONObject?): String {
        val dmg = c?.optString("damage_profile", "ad")?.lowercase().orEmpty()
        val arch = c?.optString("archetype", "")?.lowercase().orEmpty()
        val branches = jsonArrayToList(c?.optJSONArray("branches")).toSet()
        return when {
            "mage_ap" in branches || dmg == "ap" -> "ap"
            "tank_resistances" in branches || arch in setOf("tank", "vanguard", "warden") -> "tank"
            "marksman" in branches || arch == "marksman" -> "ad_carry"
            "assassin_ad" in branches || arch == "assassin" -> "ad_assassin"
            else -> "ad_bruiser"
        }
    }

    private fun findLaneCountersV4(champName: String, targetLane: String): Pair<List<String>, List<String>> {
        val lanePool = jsonArrayToList(v4SynergiesJson?.optJSONObject("lanes")?.optJSONArray(targetLane)).toSet()
        val hardCountersObj = v4SynergiesJson?.optJSONObject("hard_counters")

        val counteredBy = LinkedHashSet<String>()
        val strongAgainst = LinkedHashSet<String>()

        // 1. Desde hard_counters de V4 (si X contrarresta a champName y X juega en targetLane)
        if (hardCountersObj != null) {
            val keys = hardCountersObj.keys()
            while (keys.hasNext()) {
                val counterChamp = keys.next()
                val victims = jsonArrayToList(hardCountersObj.optJSONArray(counterChamp))
                if (champName in victims && (lanePool.isEmpty() || counterChamp in lanePool)) {
                    counteredBy.add(counterChamp)
                }
            }
            val champVictims = jsonArrayToList(hardCountersObj.optJSONArray(champName))
            for (v in champVictims) {
                if (lanePool.isEmpty() || v in lanePool) strongAgainst.add(v)
            }
        }

        // 2. Complementar con counters por línea del KB legado SOLO si siguen existiendo en el catálogo vivo V4
        val legacyC = legacyRootJson?.optJSONObject("champions")?.optJSONObject(champName)
        if (legacyC != null) {
            val byLane = jsonArrayToList(legacyC.optJSONObject("countered_by_by_lane")?.optJSONArray(targetLane))
            for (c in byLane) {
                if (counteredBy.size >= 4) break
                if (v4ChampsJson == null || v4ChampsJson?.has(c) == true) counteredBy.add(c)
            }
            val sByLane = jsonArrayToList(legacyC.optJSONObject("strong_against_by_lane")?.optJSONArray(targetLane))
            for (s in sByLane) {
                if (strongAgainst.size >= 3) break
                if (v4ChampsJson == null || v4ChampsJson?.has(s) == true) strongAgainst.add(s)
            }
        }

        return counteredBy.take(4) to strongAgainst.take(3)
    }

    private fun appendCountersContext(
        context: Context,
        sb: StringBuilder,
        decision: CoachAgentRouter.RoutingDecision
    ) {
        if (decision.matchedChampions.isEmpty()) return
        val v4Active = v4ChampsJson != null
        for (name in decision.matchedChampions.take(2)) {
            val v4C = v4ChampsJson?.optJSONObject(name)
            val legacyC = if (v4Active) null else legacyRootJson?.optJSONObject("champions")?.optJSONObject(name)
            if (v4C == null && legacyC == null) continue

            val roles = jsonArrayToList(v4C?.optJSONArray("roles"))
                .ifEmpty { jsonArrayToList(legacyC?.optJSONArray("roles")) }
            val targetLane = resolveTargetLane(decision.requestedLane, roles)
            val (laneCounters, laneStrong) = findLaneCountersV4(name, targetLane)

            val dmg = v4C?.optString("damage_profile", "").orEmpty()
                .ifEmpty { legacyC?.optString("damage_type", "").orEmpty() }
            val spike = if (v4C != null) parsePowerSpike(v4C) else legacyC?.optString("power_spike", "").orEmpty()
            val traits = jsonArrayToList(v4C?.optJSONArray("tags"))
                .ifEmpty { jsonArrayToList(legacyC?.optJSONArray("traits")) }
                .take(3)
                .joinToString(", ")

            sb.append("[MATCHUP_WR] Campeón: $name | Línea analizada: $targetLane (roles: ${roles.joinToString("/")}) | Daño: $dmg | Pico de poder: $spike")
            if (traits.isNotEmpty()) sb.append(" | Rasgos: $traits")
            if (laneCounters.isNotEmpty()) sb.append(" | COUNTERS_DE_${targetLane.uppercase()}: ${laneCounters.joinToString(", ")}")
            if (laneStrong.isNotEmpty()) sb.append(" | Fuerte contra en $targetLane: ${laneStrong.joinToString(", ")}")
            sb.append(".\n")

            val topCounter = laneCounters.firstOrNull()
            if (topCounter != null && topCounter != name) {
                val tcV4 = v4ChampsJson?.optJSONObject(topCounter)
                val tcSpike = parsePowerSpike(tcV4)
                val tcTraits = jsonArrayToList(tcV4?.optJSONArray("tags")).take(2).joinToString(", ")
                val tcRunes = resolveV4Runes(context, topCounter, targetLane)?.substringBefore("|")?.trim().orEmpty()
                sb.append("[COUNTER_PRINCIPAL] $topCounter ($targetLane): spike=$tcSpike")
                if (tcTraits.isNotEmpty()) sb.append(", rasgos=$tcTraits")
                if (tcRunes.isNotEmpty()) sb.append(", runa_clave=$tcRunes")
                sb.append(".\n")
            }
        }
    }

    private fun appendRunesContext(
        context: Context,
        sb: StringBuilder,
        decision: CoachAgentRouter.RoutingDecision
    ) {
        // IMPORTANTE: CERO menciones a objetos aquí para evitar confusión runas vs ítems.
        val v4Active = v4ChampsJson != null
        for (name in decision.matchedChampions.take(2)) {
            val v4C = v4ChampsJson?.optJSONObject(name)
            val legacyC = if (v4Active) null else legacyRootJson?.optJSONObject("champions")?.optJSONObject(name)
            if (v4C == null && legacyC == null) continue

            val roles = jsonArrayToList(v4C?.optJSONArray("roles"))
                .ifEmpty { jsonArrayToList(legacyC?.optJSONArray("roles")) }
            val lane = resolveTargetLane(decision.requestedLane, roles)
            val dmg = v4C?.optString("damage_profile", "").orEmpty()
                .ifEmpty { legacyC?.optString("damage_type", "").orEmpty() }
            val spike = if (v4C != null) parsePowerSpike(v4C) else legacyC?.optString("power_spike", "").orEmpty()
            val fullRunes = resolveV4Runes(context, name, lane)
                ?: legacyC?.optString("core_runes", "").orEmpty()

            sb.append("[RUNAS_OFICIALES_WR] Campeón: $name (${roles.joinToString("/")}, $dmg, spike: $spike)\n")
            if (fullRunes.contains("|")) {
                val parts = fullRunes.split("|").map { it.trim() }
                if (parts.isNotEmpty()) sb.append("- Runa Clave (Keystone): ${parts[0]}\n")
                if (parts.size > 1) sb.append("- Rama Primaria: ${parts[1]}\n")
                if (parts.size > 2) sb.append("- Rama Secundaria: ${parts[2]}\n")
            } else if (fullRunes.isNotEmpty()) {
                sb.append("- Página oficial: $fullRunes\n")
            }
        }
        val runeRules = legacyRootJson?.optString("wr_rune_rules", "").orEmpty().trim()
        if (runeRules.isNotEmpty()) {
            sb.append("[REGLAS_RUNAS_WR] ").append(runeRules.take(140)).append("\n")
        }
    }

    private fun appendBuildsContext(
        context: Context,
        sb: StringBuilder,
        decision: CoachAgentRouter.RoutingDecision
    ) {
        // Construir enemigos sintéticos si el usuario pidió un escenario específico (anti-tanque, anti-curas, etc.)
        val scenarioEnemies = ArrayList<String>()
        if (decision.wantsAntiTank) scenarioEnemies.addAll(listOf("Ornn", "Malphite", "Braum"))
        if (decision.wantsAntiHeal) scenarioEnemies.addAll(listOf("Soraka", "Aatrox"))
        if (decision.wantsAntiShield) scenarioEnemies.addAll(listOf("Lulu", "Karma"))
        if (decision.wantsAntiBurst) scenarioEnemies.addAll(listOf("Zed", "Syndra"))

        var primaryDmgClass = "ad_bruiser"
        val v4Active = v4ChampsJson != null
        for ((idx, name) in decision.matchedChampions.take(2).withIndex()) {
            val v4C = v4ChampsJson?.optJSONObject(name)
            val legacyC = if (v4Active) null else legacyRootJson?.optJSONObject("champions")?.optJSONObject(name)
            if (v4C == null && legacyC == null) continue

            val roles = jsonArrayToList(v4C?.optJSONArray("roles"))
                .ifEmpty { jsonArrayToList(legacyC?.optJSONArray("roles")) }
            val lane = resolveTargetLane(decision.requestedLane, roles)
            val dmg = v4C?.optString("damage_profile", "").orEmpty()
                .ifEmpty { legacyC?.optString("damage_type", "").orEmpty() }
            val dmgClass = if (v4C != null) deriveDamageClass(v4C) else legacyC?.optString("damage_class", "ad_bruiser").orEmpty()
            if (idx == 0) primaryDmgClass = dmgClass
            val spike = if (v4C != null) parsePowerSpike(v4C) else legacyC?.optString("power_spike", "").orEmpty()

            val analysis = V4ReasoningEngine.analyzeMatchup(
                context = context,
                champion = name,
                role = lane,
                allies = emptyList(),
                enemies = scenarioEnemies.filter { it != name }.distinct().take(5)
            )

            sb.append("[OBJETOS_OFICIALES_WR] Campeón: $name (${roles.joinToString("/")}, $dmg, clase: $dmgClass, spike: $spike)\n")
            if (analysis != null) {
                val itemNames = analysis.items.joinToString(", ") { it.name }
                sb.append("- Build recomendada V4 (5 objetos): $itemNames\n")
                sb.append("- Bota Nivel 3: ${analysis.bootsTier3}\n")
                sb.append("- Hechizos: ${analysis.spells.joinToString(" + ")}\n")
                val adaptations = analysis.items.filter { it.roleInBuild == "situational" || it.isNewDiscovery }
                for (it in adaptations.take(2)) {
                    val tagNuevo = if (it.isNewDiscovery) " [NUEVO EN PARCHE]" else ""
                    sb.append("- Situacional$tagNuevo ${it.name}: ${it.reason}\n")
                }
            } else {
                val coreItems = jsonArrayToList(legacyC?.optJSONArray("core_items")).joinToString(", ")
                if (coreItems.isNotEmpty()) sb.append("- Objetos núcleo: $coreItems\n")
            }
        }

        // Complementar guías rápidas si el usuario preguntó por una amenaza sin mencionar campeón
        if (decision.matchedChampions.isEmpty()) {
            val sit = legacyRootJson?.optJSONObject("situational_guides")
            if (sit != null) {
                if (decision.wantsAntiHeal) {
                    val rec = sit.optJSONObject("anti_heal")?.optString(primaryDmgClass, "")
                    if (!rec.isNullOrBlank()) sb.append("- Anti-curas ($primaryDmgClass): $rec\n")
                }
                if (decision.wantsAntiShield) {
                    val rec = sit.optJSONObject("anti_shield")?.optString(if (primaryDmgClass == "ap") "ap" else "ad", "")
                    if (!rec.isNullOrBlank()) sb.append("- Anti-escudos: $rec\n")
                }
                if (decision.wantsAntiTank) {
                    val rec = sit.optJSONObject("anti_tank")?.optString(primaryDmgClass, "")
                    if (!rec.isNullOrBlank()) sb.append("- Anti-tanques: $rec\n")
                }
            }
        }
        sb.append("[REGLAS_TIENDA_WR] En Wild Rift actual, Reloj de arena de Zhonya y Cimitarra mercurial son objetos completos (no encantamientos); las botas evolucionan a Nivel 3.\n")
    }

    private fun appendStatsContext(
        context: Context,
        sb: StringBuilder,
        decision: CoachAgentRouter.RoutingDecision,
        userText: String,
        screenshotJson: String?
    ) {
        for (name in decision.matchedChampions.take(3)) {
            val v4C = v4ChampsJson?.optJSONObject(name)
            val roles = jsonArrayToList(v4C?.optJSONArray("roles"))
            val lane = resolveTargetLane(decision.requestedLane, roles)
            val spike = parsePowerSpike(v4C)
            val analysis = V4ReasoningEngine.analyzeMatchup(context, name, lane, emptyList(), emptyList())
            val coreItems = analysis?.items?.take(3)?.joinToString(", ") { it.name }.orEmpty()
            val coreRunes = analysis?.runes.orEmpty()
            sb.append("[CAMPEON_REF] $name (${roles.joinToString("/")}, spike: $spike) | Objetos: $coreItems | Runas: $coreRunes.\n")
        }
        val pillars = legacyRootJson?.optJSONObject("macro_pillars")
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
        context: Context,
        sb: StringBuilder,
        decision: CoachAgentRouter.RoutingDecision,
        userText: String
    ) {
        for (name in decision.matchedChampions.take(2)) {
            val v4C = v4ChampsJson?.optJSONObject(name) ?: continue
            val roles = jsonArrayToList(v4C.optJSONArray("roles")).joinToString("/")
            val spike = parsePowerSpike(v4C)
            val traits = jsonArrayToList(v4C.optJSONArray("tags")).joinToString(", ")
            sb.append("[CAMPEON_MACRO] $name ($roles, spike: $spike, rasgos: $traits).\n")
        }

        // Inyectar meta del parche vivo desde world/patch_meta.json (V4 OTA)
        val meta = v4PatchMetaJson
        if (meta != null) {
            val pace = meta.optString("game_pace", "")
            val prio = jsonArrayToList(meta.optJSONArray("objective_priority_order")).take(3).joinToString(" > ")
            val rules = jsonArrayToList(meta.optJSONArray("macro_rules")).take(2).joinToString(" ")
            if (pace.isNotEmpty() || prio.isNotEmpty()) {
                sb.append("[META_PARCHE_V4] Ritmo: $pace | Prioridad objetivos: $prio. $rules\n")
            }
        }

        val pillars = legacyRootJson?.optJSONObject("macro_pillars")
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
