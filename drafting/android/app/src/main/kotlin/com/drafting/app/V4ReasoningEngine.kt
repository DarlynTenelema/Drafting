package com.drafting.app

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.text.Normalizer

/**
 * Motor de Razonamiento por Ramas V4.1 en Kotlin (Port 1:1 de `local_ai/draft_reasoning_engine_v4.py`).
 *
 * Lee exclusivamente desde `V4KnowledgeStore` (`filesDir/v4_knowledge/` OTA -> fallback `assets/v4/`),
 * permitiendo descubrir automáticamente campeones, objetos, runas, botas y reglas de mapa nuevas
 * sin reentrenar la IA local ni actualizar el APK.
 */
object V4ReasoningEngine {

    private const val AD = 0
    private const val AP = 1
    private const val TANK = 2
    private const val CC = 3
    private const val MOBILITY = 6
    private const val BURST = 7
    private const val POKE_RANGE = 10
    private const val SUSTAIN_HEAL = 13
    private const val SHIELD_HEAVY = 14

    data class TriggerSpec(
        val itemTags: Set<String>,
        val weight: Double,
        val reasonEs: String
    )

    data class BuiltItem(
        val slot: Int,
        val name: String,
        val roleInBuild: String,
        val reason: String,
        val isNewDiscovery: Boolean,
        val tags: Set<String>
    )

    data class V4MatchupAnalysis(
        val patch: String,
        val champion: String,
        val role: String,
        val threats: List<String>,
        val spells: List<String>,
        val bootsTier3: String,
        val runes: String,
        val runeSwaps: List<String>,
        val items: List<BuiltItem>,
        val slmV4ContextJson: String
    )

    private fun norm(text: String): String {
        val nfkd = Normalizer.normalize(text.lowercase().trim(), Normalizer.Form.NFD)
        return nfkd.replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")
            .replace(Regex("[^a-z0-9]+"), "")
    }

    private fun jsonArrayStrings(arr: JSONArray?): List<String> {
        if (arr == null) return emptyList()
        val out = ArrayList<String>(arr.length())
        for (i in 0 until arr.length()) {
            val v = arr.optString(i, "").trim()
            if (v.isNotEmpty()) out.add(v)
        }
        return out
    }

    private fun resolveChampion(champsObj: JSONObject, raw: String): String? {
        val target = norm(raw)
        if (target.isEmpty()) return null
        val keys = champsObj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            if (norm(k) == target) return k
            val aliases = champsObj.optJSONObject(k)?.optJSONArray("aliases")
            if (aliases != null) {
                for (i in 0 until aliases.length()) {
                    if (norm(aliases.optString(i, "")) == target) return k
                }
            }
        }
        return null
    }

    fun analyzeMatchup(
        context: Context,
        champion: String,
        role: String,
        allies: List<String>,
        enemies: List<String>,
        laneRival: String? = null
    ): V4MatchupAnalysis? {
        val manifest = V4KnowledgeStore.getManifest(context) ?: return null
        val rules = V4KnowledgeStore.readJson(context, "core/rules.json") ?: return null
        val taxonomy = V4KnowledgeStore.readJson(context, "core/taxonomy.json") ?: return null
        val champsDoc = V4KnowledgeStore.readJson(context, "champions/index.json") ?: return null
        val champsObj = champsDoc.optJSONObject("champions") ?: return null

        val champName = resolveChampion(champsObj, champion) ?: return null
        val champData = champsObj.optJSONObject(champName) ?: return null
        val roles = jsonArrayStrings(champData.optJSONArray("roles"))
        val normRole = if (role in roles) role else (roles.firstOrNull() ?: "Mid")

        val cleanAllies = allies.mapNotNull { resolveChampion(champsObj, it) }.filter { it != champName }.distinct()
        val cleanEnemies = enemies.mapNotNull { resolveChampion(champsObj, it) }.filter { it != champName }.distinct()
        val resolvedRival = laneRival?.let { resolveChampion(champsObj, it) }

        val critChampsNorm = jsonArrayStrings(rules.optJSONArray("crit_champions")).map { norm(it) }.toSet()
        val manalessNorm = jsonArrayStrings(rules.optJSONArray("manaless_champions")).map { norm(it) }.toSet()
        val manaItemsNorm = jsonArrayStrings(rules.optJSONArray("mana_items")).map { norm(it) }.toSet()
        val neverVsApNorm = jsonArrayStrings(rules.optJSONArray("never_against_ap")).map { norm(it) }.toSet()
        val neverVsAdNorm = jsonArrayStrings(rules.optJSONArray("never_against_ad")).map { norm(it) }.toSet()

        val passiveGroups = HashMap<String, Set<String>>()
        rules.optJSONObject("unique_passive_groups")?.let { pg ->
            for (g in pg.keys()) {
                passiveGroups[g] = jsonArrayStrings(pg.optJSONArray(g)).map { norm(it) }.toSet()
            }
        }

        // 1. Detectar amenazas reales de la composición enemiga
        var tanks = 0; var healers = 0; var shielders = 0; var hardCc = 0; var medCc = 0
        var apThreats = 0; var adThreats = 0; var apTotal = 0; var adTotal = 0
        var critUsers = 0; var bursters = 0; var pokers = 0; var mobile = 0
        var stealthUsers = 0; var splitPushers = 0

        for (e in cleanEnemies) {
            val c = champsObj.optJSONObject(e) ?: continue
            val v = c.optJSONArray("vec") ?: continue
            val tags = jsonArrayStrings(c.optJSONArray("tags")).toSet()
            if (v.optInt(TANK) >= 2) tanks++
            if (v.optInt(SUSTAIN_HEAL) >= 3 || "heavy_heal" in tags) healers++
            if (v.optInt(SHIELD_HEAVY) >= 3 || "heavy_shield" in tags) shielders++
            if (v.optInt(CC) >= 3) hardCc++
            if (v.optInt(CC) >= 2) medCc++
            if (v.optInt(AP) >= 2) apThreats++
            if (v.optInt(AD) >= 2) adThreats++
            apTotal += v.optInt(AP)
            adTotal += v.optInt(AD)
            if (norm(e) in critChampsNorm) critUsers++
            if (v.optInt(BURST) >= 3) bursters++
            if (v.optInt(POKE_RANGE) >= 3) pokers++
            if (v.optInt(MOBILITY) >= 3) mobile++
            if ("stealth_invis" in tags) stealthUsers++
            if ("split_push_threat" in tags) splitPushers++
        }

        val rivalPoke = resolvedRival?.let {
            champsObj.optJSONObject(it)?.optJSONArray("vec")?.optInt(POKE_RANGE) ?: 0
        }?.let { it >= 3 } ?: false

        val flags = LinkedHashSet<String>()
        if (tanks >= 2) flags.add("heavy_tank")
        if (healers >= 1) flags.add("heavy_heal")
        if (shielders >= 2) flags.add("heavy_shield")
        if (hardCc >= 2 || medCc >= 3) flags.add("heavy_cc")
        if (apThreats >= 3 || (cleanEnemies.size >= 3 && apTotal >= adTotal + 4)) flags.add("heavy_ap")
        if (adThreats >= 3 || (cleanEnemies.size >= 3 && adTotal >= apTotal + 4)) flags.add("heavy_ad")
        if (critUsers >= 2) flags.add("heavy_crit")
        if (bursters >= 2) flags.add("heavy_burst")
        if (rivalPoke || pokers >= 2) flags.add("heavy_poke")
        if (mobile >= 2) flags.add("heavy_mobility")
        if (stealthUsers >= 1) flags.add("heavy_stealth")
        if (splitPushers >= 1) flags.add("heavy_splitpush")

        val branches = jsonArrayStrings(champData.optJSONArray("branches"))
        val champScales = jsonArrayStrings(champData.optJSONArray("scales_with")).toSet()
        val isManaless = champData.optString("resource", "mana") == "manaless" || norm(champName) in manalessNorm

        // 2. Hechizos de invocador dinámicos
        val spells = selectSpells(champData, normRole, flags)

        // 3. Botas Nivel 3
        val bootsTier3 = selectBootsTier3(context, branches.toSet(), isManaless, flags, neverVsApNorm, neverVsAdNorm)

        // 4. Runas 100% data-driven desde catalog/runes/ (catálogo vivo, reemplazo si se elimina, descubrimiento de runas nuevas)
        val otpLaneDoc = V4KnowledgeStore.readJson(context, "champions/otp_builds/${normRole.lowercase()}.json")
        val champOtp = otpLaneDoc?.optJSONObject("champions")?.optJSONObject(champName)
        val firstOtpBuild = champOtp?.optJSONArray("builds")?.optJSONObject(0)
        val baseRunes = firstOtpBuild?.optString("runes", "")?.takeIf { it.isNotBlank() }
            ?: champData.optString("default_runes", "").takeIf { it.isNotBlank() }
            ?: "Conquistador | Precisión: Triunfo, Último esfuerzo, Leyenda: Presteza | Valor: Revestimiento de huesos"
        val runeResult = adaptRunes(
            context = context,
            baseRunes = baseRunes,
            champData = champData,
            branches = branches.toSet(),
            champScales = champScales,
            isManaless = isManaless,
            flags = flags
        )
        val adaptedRunes = runeResult.runes
        val runeSwaps = runeResult.swaps
        val runeAdaptationNotes = runeResult.adaptationNotes

        // 5. Build de 5 ítems leyendo triggers data-driven de core/taxonomy.json
        val triggerWeights = HashMap<String, TriggerSpec>()
        taxonomy.optJSONObject("situational_triggers")?.let { st ->
            for (tid in st.keys()) {
                val cfg = st.optJSONObject(tid) ?: continue
                val itTags = jsonArrayStrings(cfg.optJSONArray("item_tags")).toSet()
                if (itTags.isNotEmpty()) {
                    triggerWeights[tid] = TriggerSpec(
                        itemTags = itTags,
                        weight = cfg.optDouble("weight", 4.0),
                        reasonEs = cfg.optString("reason_es", "responde a la amenaza $tid")
                    )
                }
            }
        }

        val itemBranchesMap = taxonomy.optJSONObject("item_branches")
        val candidatePool = LinkedHashMap<String, JSONObject>()
        val branchesToLoad = LinkedHashSet<String>(branches)
        if (("heavy_ap" in flags || "heavy_ad" in flags || "heavy_crit" in flags) &&
            ("fighter_bruiser" in branchesToLoad || "tank_resistances" in branchesToLoad)
        ) {
            branchesToLoad.add("tank_resistances")
        }
        for (b in branchesToLoad) {
            val rel = itemBranchesMap?.optString(b, "").orEmpty()
            if (rel.isBlank()) continue
            val doc = V4KnowledgeStore.readJson(context, rel) ?: continue
            val arr = doc.optJSONArray("upgraded_items") ?: continue
            for (i in 0 until arr.length()) {
                val it = arr.optJSONObject(i) ?: continue
                val iname = it.optString("name", "")
                if (iname.isNotBlank()) candidatePool.putIfAbsent(norm(iname), it)
            }
        }

        // Catálogo global vivo (si Riot elimina un objeto de catalog/items/*.json, se descarta de todos los campeones)
        val activeCatalogNorms = HashSet<String>()
        if (itemBranchesMap != null) {
            val allBKeys = itemBranchesMap.keys()
            while (allBKeys.hasNext()) {
                val bId = allBKeys.next()
                if (bId == "boots_tier3") continue
                val rel = itemBranchesMap.optString(bId, "")
                if (rel.isBlank()) continue
                val doc = V4KnowledgeStore.readJson(context, rel) ?: continue
                val arr = doc.optJSONArray("upgraded_items") ?: continue
                for (i in 0 until arr.length()) {
                    val itObj = arr.optJSONObject(i) ?: continue
                    val n = norm(itObj.optString("name", ""))
                    if (n.isNotEmpty()) activeCatalogNorms.add(n)
                }
            }
        }

        val baseCore = jsonArrayStrings(firstOtpBuild?.optJSONArray("core_items"))
            .ifEmpty { jsonArrayStrings(champData.optJSONArray("default_items")) }

        val builtItems = assembleItems(
            champName = champName,
            role = normRole,
            baseCore = baseCore,
            candidatePool = candidatePool,
            activeCatalogNorms = activeCatalogNorms,
            champScales = champScales,
            isManaless = isManaless,
            flags = flags,
            manaItemsNorm = manaItemsNorm,
            neverVsApNorm = neverVsApNorm,
            neverVsAdNorm = neverVsAdNorm,
            passiveGroups = passiveGroups,
            triggerWeights = triggerWeights
        )

        // 6. World Meta (Dragones, Nashor, Heraldo, Torres)
        val patchMeta = V4KnowledgeStore.readJson(context, "world/patch_meta.json")
        val worldMetaJson = JSONObject().apply {
            put("game_pace", patchMeta?.optString("game_pace", "mid_snowball") ?: "mid_snowball")
            val prio = JSONArray()
            val srcPrio = patchMeta?.optJSONArray("objective_priority_order")
            if (srcPrio != null) {
                for (i in 0 until minOf(3, srcPrio.length())) prio.put(srcPrio.optString(i))
            }
            put("objective_priority", prio)
            put("macro_tip", patchMeta?.optJSONArray("macro_rules")?.optString(0, "") ?: "")
        }

        val patch = manifest.optString("patch", "7.3h")
        val slmCtx = JSONObject().apply {
            put("patch", patch)
            put("champion", champName)
            put("role", normRole)
            put("lane_rival", resolvedRival ?: cleanEnemies.firstOrNull().orEmpty())
            put("allies", JSONArray(cleanAllies))
            put("enemies", JSONArray(cleanEnemies))
            put("threats", JSONArray(flags.sorted()))
            put("spells", JSONArray(spells))
            put("boots", bootsTier3)
            put("runes", adaptedRunes)
            put("rune_swaps", JSONArray(runeSwaps))
            put("items", JSONArray(builtItems.map { it.name }))
            val adaptations = JSONArray()
            for (note in runeAdaptationNotes) {
                adaptations.put(note)
            }
            for (it in builtItems) {
                if (it.roleInBuild == "situational" || it.isNewDiscovery) {
                    adaptations.put("${it.name}: ${it.reason}")
                }
            }
            put("key_adaptations", adaptations)
            put("world_meta", worldMetaJson)
        }

        return V4MatchupAnalysis(
            patch = patch,
            champion = champName,
            role = normRole,
            threats = flags.sorted(),
            spells = spells,
            bootsTier3 = bootsTier3,
            runes = adaptedRunes,
            runeSwaps = runeSwaps,
            items = builtItems,
            slmV4ContextJson = slmCtx.toString()
        )
    }

    private fun selectSpells(champData: JSONObject, role: String, flags: Set<String>): List<String> {
        if (role == "Jungle") return listOf("Destello", "Castigo")
        val spellsByRole = champData.optJSONObject("spells_by_role")
        val cfg = spellsByRole?.optJSONObject(role)
        val primary = jsonArrayStrings(cfg?.optJSONArray("primary")).ifEmpty { listOf("Destello", "Prender") }
        val sit = cfg?.optJSONObject("situational") ?: return primary
        if ("heavy_cc" in flags && sit.has("vs_cc")) return jsonArrayStrings(sit.optJSONArray("vs_cc"))
        if ("heavy_burst" in flags && sit.has("vs_assassin")) return jsonArrayStrings(sit.optJSONArray("vs_assassin"))
        if ("heavy_burst" in flags && sit.has("vs_burst")) return jsonArrayStrings(sit.optJSONArray("vs_burst"))
        if ("heavy_heal" in flags && sit.has("kill_pressure")) {
            val kp = jsonArrayStrings(sit.optJSONArray("kill_pressure"))
            if ("Prender" in kp) return kp
        }
        return primary
    }

    private fun selectBootsTier3(
        context: Context,
        branches: Set<String>,
        isManaless: Boolean,
        flags: Set<String>,
        neverVsApNorm: Set<String>,
        neverVsAdNorm: Set<String>
    ): String {
        val doc = V4KnowledgeStore.readJson(context, "catalog/items/boots_tier3.json") ?: return "Avance blindado"
        val arr = doc.optJSONArray("tier3_boots") ?: return "Avance blindado"
        var bestName = "Avance blindado"
        var bestScore = -999.0
        for (i in 0 until arr.length()) {
            val boot = arr.optJSONObject(i) ?: continue
            val bname = boot.optString("name", "")
            val bn = norm(bname)
            val btags = jsonArrayStrings(boot.optJSONArray("tags")).toSet()
            val bbranches = jsonArrayStrings(boot.optJSONArray("good_for_branches")).toSet()

            if ("heavy_ap" in flags && bn in neverVsApNorm) continue
            if ("heavy_ad" in flags && bn in neverVsAdNorm) continue
            if (isManaless && "mana" in btags) continue

            var score = 0.0
            if (branches.intersect(bbranches).isNotEmpty()) score += 2.0
            if ("heavy_ap" in flags && "anti_ap" in btags) score += 6.0
            else if ("heavy_ad" in flags && "anti_ad" in btags) score += 6.0
            else if ("heavy_crit" in flags && "anti_ad" in btags) score += 4.5
            else if ("heavy_burst" in flags && ("anti_ap" in btags || "anti_ad" in btags)) score += 2.5

            if ("heavy_ap" !in flags && "heavy_ad" !in flags) {
                if ("marksman" in branches && "as_boots" in btags) score += 3.5
                else if ("mage_ap" in branches && "ap_boots" in btags) score += 3.5
                else if ("assassin_ad" in branches && "ad_boots" in btags) score += 3.5
                else if ("support_utility" in branches && "haste_boots" in btags) score += 3.5
                else if ("fighter_bruiser" in branches && ("sustain_boots" in btags || "anti_ad" in btags)) score += 2.8
                else if ("tank_resistances" in branches && ("anti_ad" in btags || "anti_ap" in btags)) score += 3.0
            }

            if (score > bestScore) {
                bestScore = score
                bestName = bname
            }
        }
        return bestName
    }

    private data class RuneAdaptationResult(
        val runes: String,
        val swaps: List<String>,
        val adaptationNotes: List<String>
    )

    private data class LiveMinorRune(
        val tree: String,
        val slot: String,
        val name: String,
        val obj: JSONObject
    )

    private fun isNewEntry(obj: JSONObject?): Boolean {
        if (obj == null) return false
        if (obj.optBoolean("is_new", false)) return true
        return obj.optJSONObject("patch_status")?.optBoolean("is_new", false) == true
    }

    private fun isRuneForbidden(
        runeObj: JSONObject,
        isManaless: Boolean,
        rangeType: String,
        champTags: Set<String>
    ): Boolean {
        val forbidden = jsonArrayStrings(runeObj.optJSONArray("forbidden_if")).map { it.lowercase() }.toSet()
        if (forbidden.isEmpty()) return false
        if (isManaless && ("manaless" in forbidden || "no_mana" in forbidden)) return true
        if (rangeType == "melee" && "melee" in forbidden) return true
        if (rangeType == "ranged" && "ranged" in forbidden) return true
        if (forbidden.intersect(champTags).isNotEmpty()) return true
        return false
    }

    private fun scoreRuneForChampion(
        runeObj: JSONObject,
        champData: JSONObject,
        branches: Set<String>,
        champScales: Set<String>,
        isManaless: Boolean,
        flags: Set<String>
    ): Double {
        val rangeType = champData.optString("range_type", "melee").lowercase()
        val champTags = jsonArrayStrings(champData.optJSONArray("tags")).map { it.lowercase() }.toSet()
        if (isRuneForbidden(runeObj, isManaless, rangeType, champTags)) return -999.0

        val archetype = champData.optString("archetype", "").lowercase()
        val vec = champData.optJSONArray("vec")
        val rBranches = jsonArrayStrings(runeObj.optJSONArray("good_for_branches")).toSet()
        val rTags = jsonArrayStrings(runeObj.optJSONArray("tags")).map { it.lowercase() }.toSet()
        val rTriggers = jsonArrayStrings(runeObj.optJSONArray("triggers")).map { it.lowercase() }.toSet()
        val rScales = jsonArrayStrings(runeObj.optJSONArray("scales_with")).map { it.lowercase() }.toSet()
        val effectNorm = norm(runeObj.optString("effect", ""))

        var score = 0.0
        if (rBranches.isNotEmpty()) {
            val branchMatches = branches.intersect(rBranches).size
            score += if (branchMatches > 0) branchMatches * 3.2 else -1.5
        }
        score += champScales.intersect(rScales).size * 1.6
        score += champTags.intersect(rTags).size * 2.0

        // Afinidad por perfil vectorial y arquetipo (permite descubrir runas nuevas como Cazador: Definitivo)
        val burstVal = vec?.optInt(BURST) ?: 0
        val ccVal = vec?.optInt(CC) ?: 0
        val mobVal = vec?.optInt(MOBILITY) ?: 0
        val tankVal = vec?.optInt(TANK) ?: 0
        val pokeVal = vec?.optInt(POKE_RANGE) ?: 0
        val healVal = vec?.optInt(SUSTAIN_HEAL) ?: 0
        val shieldVal = vec?.optInt(SHIELD_HEAVY) ?: 0

        if (burstVal >= 3 && (rTags.any { it in setOf("burst", "execute", "snowball", "ult_haste", "ultimate_haste", "ability_haste") } ||
                effectNorm.contains("definitiva") || effectNorm.contains("ultimate"))
        ) {
            score += 3.0
        }
        if ("haste" in champScales && (rTags.any { it in setOf("ult_haste", "ultimate_haste", "ability_haste", "haste", "cdr") } ||
                effectNorm.contains("definitiva") || effectNorm.contains("enfriamiento"))
        ) {
            score += 2.6
        }
        if (archetype in setOf("assassin", "burst_mage", "skirmisher") &&
            (rTags.any { it in setOf("ult_haste", "ultimate_haste", "burst", "snowball", "dash_synergy") } ||
                effectNorm.contains("definitiva"))
        ) {
            score += 2.2
        }
        if (ccVal >= 2 && ("cc_synergy" in rTags || "has_cc" in rTriggers)) score += 2.5
        if (mobVal >= 2 && ("dash_synergy" in rTags || "has_dash" in rTriggers)) score += 2.5
        if (tankVal >= 2 && rTags.any { it in setOf("tank", "resistances", "hp_scaling", "sustain", "tenacity") }) score += 2.5
        if (pokeVal >= 3 && rTags.any { it in setOf("poke", "short_trade", "lane_harass") }) score += 2.2
        if ((healVal >= 2 || shieldVal >= 2) && rTags.any { it in setOf("heal_shield", "sustain", "enchanter") }) score += 2.4

        // Triggers situacionales contra la composición enemiga
        for (flag in flags) {
            if (flag in rTriggers || flag in rTags) score += 3.5
            when (flag) {
                "heavy_tank" -> if ("anti_tank" in rTags || "tank_shred" in rTags || "extended_fight" in rTags) score += 3.2
                "heavy_poke" -> if ("anti_poke" in rTags || "lane_sustain" in rTags || "sustain" in rTags) score += 3.0
                "heavy_cc" -> if ("tenacity" in rTags || "anti_cc" in rTags) score += 3.5
                "heavy_burst" -> if ("anti_burst" in rTags || "shield" in rTags || "survivability" in rTags) score += 2.8
            }
        }

        if (isNewEntry(runeObj)) {
            score += 2.5
        }
        return score
    }

    private fun adaptRunes(
        context: Context,
        baseRunes: String,
        champData: JSONObject,
        branches: Set<String>,
        champScales: Set<String>,
        isManaless: Boolean,
        flags: Set<String>
    ): RuneAdaptationResult {
        val swaps = ArrayList<String>()
        val notes = ArrayList<String>()

        // 1. Cargar catálogos vivos de runas desde V4KnowledgeStore
        val keystonesDoc = V4KnowledgeStore.readJson(context, "catalog/runes/keystones.json")
        val minorDoc = V4KnowledgeStore.readJson(context, "catalog/runes/minor_trees.json")

        val activeKeystones = LinkedHashMap<String, JSONObject>()
        keystonesDoc?.optJSONArray("keystones")?.let { arr ->
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val n = obj.optString("name", "").trim()
                if (n.isNotEmpty()) activeKeystones[norm(n)] = obj
            }
        }

        val activeMinorByNorm = LinkedHashMap<String, LiveMinorRune>()
        val activeMinorByTree = LinkedHashMap<String, LinkedHashMap<String, MutableList<LiveMinorRune>>>()
        val allNewMinorRunes = ArrayList<LiveMinorRune>()
        minorDoc?.optJSONObject("trees")?.let { treesObj ->
            val tKeys = treesObj.keys()
            while (tKeys.hasNext()) {
                val treeName = tKeys.next()
                val slotsObj = treesObj.optJSONObject(treeName) ?: continue
                val slotMap = LinkedHashMap<String, MutableList<LiveMinorRune>>()
                for (slotKey in listOf("slot_1", "slot_2", "slot_3")) {
                    val arr = slotsObj.optJSONArray(slotKey) ?: continue
                    val list = ArrayList<LiveMinorRune>(arr.length())
                    for (i in 0 until arr.length()) {
                        val obj = arr.optJSONObject(i) ?: continue
                        val rName = obj.optString("name", "").trim()
                        if (rName.isEmpty()) continue
                        val entry = LiveMinorRune(treeName, slotKey, rName, obj)
                        list.add(entry)
                        activeMinorByNorm[norm(rName)] = entry
                        if (isNewEntry(obj)) allNewMinorRunes.add(entry)
                    }
                    slotMap[slotKey] = list
                }
                activeMinorByTree[treeName] = slotMap
            }
        }

        val parts = baseRunes.split("|").map { it.trim() }
        if (parts.size < 3) {
            return RuneAdaptationResult(baseRunes, emptyList(), emptyList())
        }

        var ks = parts[0]
        val primaryRaw = parts[1]
        val secondaryRaw = parts[2]

        var primaryTree = primaryRaw.substringBefore(":", "Precisión").trim()
        val primaryRunes = primaryRaw.substringAfter(":", "")
            .split(",")
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .toMutableList()

        var secondaryTree = secondaryRaw.substringBefore(":", "Valor").trim()
        var secondaryRune = secondaryRaw.substringAfter(":", "").trim()

        val rangeType = champData.optString("range_type", "melee").lowercase()
        val champTags = jsonArrayStrings(champData.optJSONArray("tags")).map { it.lowercase() }.toSet()

        // 2. Validar Runa Clave contra catálogo vivo + descubrir nuevas keystones
        if (activeKeystones.isNotEmpty()) {
            val curKsObj = activeKeystones[norm(ks)]
            val curInvalid = curKsObj == null || isRuneForbidden(curKsObj, isManaless, rangeType, champTags)
            if (curInvalid) {
                val bestKs = activeKeystones.values.maxByOrNull {
                    scoreRuneForChampion(it, champData, branches, champScales, isManaless, flags)
                }
                if (bestKs != null) {
                    val newName = bestKs.optString("name", ks)
                    swaps.add("$ks(eliminada)->$newName")
                    notes.add("Runa clave $newName reemplaza a $ks (retirada del parche): ${bestKs.optString("effect", "").take(120)}")
                    ks = newName
                }
            } else {
                // Situacional vs tanques (solo si Conquistador sigue vivo en catálogo)
                if ("heavy_tank" in flags && "assassin_ad" in branches && norm(ks) == norm("Electrocutar") &&
                    activeKeystones.containsKey(norm("Conquistador"))
                ) {
                    swaps.add("Electrocutar->Conquistador")
                    ks = activeKeystones[norm("Conquistador")]?.optString("name", "Conquistador") ?: "Conquistador"
                }
                // Descubrimiento de nueva Runa Clave (`is_new: true`) si encaja muy fuerte con el campeón
                val newKeystones = activeKeystones.values.filter { isNewEntry(it) }
                if (newKeystones.isNotEmpty()) {
                    val curScore = scoreRuneForChampion(curKsObj!!, champData, branches, champScales, isManaless, flags)
                    val bestNewKs = newKeystones.maxByOrNull {
                        scoreRuneForChampion(it, champData, branches, champScales, isManaless, flags)
                    }
                    if (bestNewKs != null) {
                        val newScore = scoreRuneForChampion(bestNewKs, champData, branches, champScales, isManaless, flags)
                        val newName = bestNewKs.optString("name", "")
                        if (newName.isNotEmpty() && norm(newName) != norm(ks) && newScore >= maxOf(6.0, curScore + 1.5)) {
                            swaps.add("$ks->$newName [NUEVA]")
                            notes.add("Nueva runa clave del parche $newName: ${bestNewKs.optString("effect", "").take(140)}")
                            ks = newName
                        }
                    }
                }
            }
        }

        // 3. Validar y adaptar las 3 Runas Menores Primarias contra catálogo vivo
        if (activeMinorByTree.isNotEmpty()) {
            // Resolver nombre exacto de rama primaria
            val resolvedPrimaryTree = activeMinorByTree.keys.firstOrNull { norm(it) == norm(primaryTree) }
                ?: activeMinorByTree.keys.first()
            primaryTree = resolvedPrimaryTree
            val treeSlots = activeMinorByTree[resolvedPrimaryTree]

            val slotKeys = listOf("slot_1", "slot_2", "slot_3")
            for (idx in slotKeys.indices) {
                val slotKey = slotKeys[idx]
                val slotCandidates = treeSlots?.get(slotKey).orEmpty()
                if (slotCandidates.isEmpty()) continue
                val currentName = primaryRunes.getOrNull(idx).orEmpty()
                val currentLive = activeMinorByNorm[norm(currentName)]
                val currentInSlot = currentLive != null &&
                    norm(currentLive.tree) == norm(resolvedPrimaryTree) &&
                    currentLive.slot == slotKey &&
                    !isRuneForbidden(currentLive.obj, isManaless, rangeType, champTags)

                if (!currentInSlot) {
                    val best = slotCandidates.maxByOrNull {
                        scoreRuneForChampion(it.obj, champData, branches, champScales, isManaless, flags)
                    } ?: continue
                    if (idx < primaryRunes.size) {
                        if (currentName.isNotEmpty()) {
                            swaps.add("$currentName(eliminada)->${best.name}")
                            notes.add("Runa ${best.name} reemplaza a $currentName (no vigente en el parche).")
                        }
                        primaryRunes[idx] = best.name
                    } else {
                        primaryRunes.add(best.name)
                    }
                }
            }

            // Swaps situacionales clásicos (verificando que la runa destino exista viva en el catálogo)
            if ("heavy_tank" in flags && activeMinorByNorm.containsKey(norm("Derribado"))) {
                val gIdx = primaryRunes.indexOfFirst { norm(it) == norm("Golpe de gracia") }
                if (gIdx >= 0 && primaryRunes.none { norm(it) == norm("Derribado") }) {
                    val target = activeMinorByNorm[norm("Derribado")]!!.name
                    primaryRunes[gIdx] = target
                    swaps.add("Golpe de gracia->$target")
                }
            }
            if ("heavy_poke" in flags && activeMinorByNorm.containsKey(norm("Fuerzas renovadas"))) {
                val bIdx = primaryRunes.indexOfFirst { norm(it) == norm("Revestimiento de huesos") }
                if (bIdx >= 0 && primaryRunes.none { norm(it) == norm("Fuerzas renovadas") }) {
                    val target = activeMinorByNorm[norm("Fuerzas renovadas")]!!.name
                    primaryRunes[bIdx] = target
                    swaps.add("Revestimiento de huesos->$target")
                }
            }

            // 4. Validar y adaptar Runa Secundaria contra catálogo vivo
            val resolvedSecTree = activeMinorByTree.keys.firstOrNull { norm(it) == norm(secondaryTree) }
                ?: activeMinorByTree.keys.firstOrNull { norm(it) != norm(primaryTree) }
                ?: activeMinorByTree.keys.first()
            secondaryTree = resolvedSecTree

            val curSecLive = activeMinorByNorm[norm(secondaryRune)]
            val secInvalid = curSecLive == null || isRuneForbidden(curSecLive.obj, isManaless, rangeType, champTags)
            if (secInvalid) {
                val secPool = activeMinorByTree[secondaryTree]?.values?.flatten().orEmpty()
                val bestSec = secPool.maxByOrNull {
                    scoreRuneForChampion(it.obj, champData, branches, champScales, isManaless, flags)
                }
                if (bestSec != null) {
                    if (secondaryRune.isNotEmpty()) {
                        swaps.add("$secondaryRune(eliminada)->${bestSec.name}")
                        notes.add("Runa secundaria ${bestSec.name} reemplaza a $secondaryRune (no vigente en el parche).")
                    }
                    secondaryRune = bestSec.name
                }
            } else {
                if ("heavy_poke" in flags && norm(secondaryRune) == norm("Revestimiento de huesos") &&
                    activeMinorByNorm.containsKey(norm("Fuerzas renovadas"))
                ) {
                    val target = activeMinorByNorm[norm("Fuerzas renovadas")]!!.name
                    swaps.add("Revestimiento de huesos->$target")
                    secondaryRune = target
                } else if ("heavy_cc" in flags && norm(secondaryTree) == norm("Valor") &&
                    norm(secondaryRune) in setOf(norm("Sobrecrecimiento"), norm("Revitalizar"), norm("Orbe anulador")) &&
                    activeMinorByNorm.containsKey(norm("Perseverancia"))
                ) {
                    val target = activeMinorByNorm[norm("Perseverancia")]!!.name
                    swaps.add("$secondaryRune->$target")
                    secondaryRune = target
                }
            }

            // 5. Descubrimiento automático de Runas Menores NUEVAS (`is_new: true`, ej. "Cazador: Definitivo")
            if (allNewMinorRunes.isNotEmpty()) {
                val bestNew = allNewMinorRunes.maxByOrNull {
                    scoreRuneForChampion(it.obj, champData, branches, champScales, isManaless, flags)
                }
                if (bestNew != null) {
                    val newScore = scoreRuneForChampion(bestNew.obj, champData, branches, champScales, isManaless, flags)
                    val alreadyEquipped = primaryRunes.any { norm(it) == norm(bestNew.name) } ||
                        norm(secondaryRune) == norm(bestNew.name)
                    if (!alreadyEquipped && newScore >= 6.5) {
                        val effectShort = bestNew.obj.optString("effect", "").take(140)
                        if (norm(bestNew.tree) == norm(primaryTree)) {
                            val slotIdx = when (bestNew.slot) {
                                "slot_1" -> 0
                                "slot_2" -> 1
                                else -> 2
                            }
                            if (slotIdx < primaryRunes.size) {
                                val old = primaryRunes[slotIdx]
                                val oldObj = activeMinorByNorm[norm(old)]?.obj
                                val oldScore = if (oldObj != null) {
                                    scoreRuneForChampion(oldObj, champData, branches, champScales, isManaless, flags)
                                } else 0.0
                                if (newScore >= oldScore + 1.0) {
                                    primaryRunes[slotIdx] = bestNew.name
                                    swaps.add("$old->${bestNew.name} [NUEVA]")
                                    notes.add("Nueva runa del parche ${bestNew.name} (${bestNew.tree}): $effectShort")
                                }
                            }
                        } else {
                            // Encaja mejor como runa secundaria (sin romper la rama primaria)
                            val oldSecObj = activeMinorByNorm[norm(secondaryRune)]?.obj
                            val oldSecScore = if (oldSecObj != null) {
                                scoreRuneForChampion(oldSecObj, champData, branches, champScales, isManaless, flags)
                            } else 0.0
                            if (newScore >= oldSecScore + 1.2) {
                                val old = secondaryRune
                                secondaryTree = bestNew.tree
                                secondaryRune = bestNew.name
                                swaps.add("$old->${bestNew.name} [NUEVA]")
                                notes.add("Nueva runa del parche ${bestNew.name} (${bestNew.tree}): $effectShort")
                            }
                        }
                    }
                }
            }
        }

        val finalPrimary = "$primaryTree: ${primaryRunes.joinToString(", ")}"
        val finalSecondary = "$secondaryTree: $secondaryRune"
        return RuneAdaptationResult(
            runes = "$ks | $finalPrimary | $finalSecondary",
            swaps = swaps,
            adaptationNotes = notes
        )
    }

    private fun assembleItems(
        champName: String,
        role: String,
        baseCore: List<String>,
        candidatePool: Map<String, JSONObject>,
        activeCatalogNorms: Set<String>,
        champScales: Set<String>,
        isManaless: Boolean,
        flags: Set<String>,
        manaItemsNorm: Set<String>,
        neverVsApNorm: Set<String>,
        neverVsAdNorm: Set<String>,
        passiveGroups: Map<String, Set<String>>,
        triggerWeights: Map<String, TriggerSpec>
    ): List<BuiltItem> {
        val selected = ArrayList<BuiltItem>(5)
        val selectedNorms = HashSet<String>()
        val usedGroups = HashSet<String>()

        fun itemGroups(name: String, meta: JSONObject?): Set<String> {
            val n = norm(name)
            val out = HashSet<String>()
            for ((g, members) in passiveGroups) if (n in members) out.add(g)
            meta?.optString("unique_passive_group", "")?.trim()?.takeIf { it.isNotEmpty() }?.let { out.add(it) }
            return out
        }

        fun isNewItem(meta: JSONObject?): Boolean {
            if (meta == null) return false
            if (meta.optBoolean("is_new", false)) return true
            return meta.optJSONObject("patch_status")?.optBoolean("is_new", false) == true
        }

        fun canAdd(name: String, meta: JSONObject?): Boolean {
            val n = norm(name)
            if (n in selectedNorms) return false
            val forbidden = jsonArrayStrings(meta?.optJSONArray("forbidden_if"))
            if (isManaless && (n in manaItemsNorm || "manaless" in forbidden)) return false
            if ("heavy_ap" in flags && "heavy_ad" !in flags && n in neverVsApNorm) return false
            if ("heavy_ad" in flags && "heavy_ap" !in flags && n in neverVsAdNorm) return false
            if (itemGroups(name, meta).intersect(usedGroups).isNotEmpty()) return false
            return true
        }

        fun addItem(name: String, slotRole: String, reason: String) {
            val n = norm(name)
            val meta = candidatePool[n]
            selectedNorms.add(n)
            usedGroups.addAll(itemGroups(name, meta))
            selected.add(
                BuiltItem(
                    slot = selected.size + 1,
                    name = name,
                    roleInBuild = slotRole,
                    reason = reason,
                    isNewDiscovery = isNewItem(meta),
                    tags = jsonArrayStrings(meta?.optJSONArray("tags")).toSet()
                )
            )
        }

        for (core in baseCore) {
            if (selected.size >= 3) break
            val coreNorm = norm(core)
            if (activeCatalogNorms.isNotEmpty() && coreNorm !in activeCatalogNorms) continue
            val meta = candidatePool[coreNorm]
            if (canAdd(core, meta)) addItem(core, "core", "Objeto núcleo de $champName en $role.")
        }

        val fulfilled = HashSet<String>()
        for (s in selected) {
            for ((need, spec) in triggerWeights) {
                if (s.tags.intersect(spec.itemTags).isNotEmpty()) fulfilled.add(need)
            }
        }

        while (selected.size < 5) {
            var bestMeta: JSONObject? = null
            var bestScore = -999.0
            var bestReason = ""
            var bestNeed: String? = null

            for ((_, it) in candidatePool) {
                val iname = it.optString("name", "")
                if (iname.isBlank() || !canAdd(iname, it)) continue
                val itTags = jsonArrayStrings(it.optJSONArray("tags")).toSet()
                val itScales = jsonArrayStrings(it.optJSONArray("scales_with")).toSet()
                val overlap = champScales.intersect(itScales)
                var score = overlap.size * 1.4
                val reasons = ArrayList<String>()
                var matchedNeed: String? = null

                if (isNewItem(it) && overlap.size >= 2) {
                    score += 3.5
                    reasons.add("nuevo objeto del parche con fuerte sinergia en ${overlap.sorted().joinToString(", ")}")
                }
                for (flag in flags) {
                    val spec = triggerWeights[flag] ?: continue
                    if (flag !in fulfilled && itTags.intersect(spec.itemTags).isNotEmpty()) {
                        score += spec.weight
                        reasons.add(spec.reasonEs)
                        if (matchedNeed == null) matchedNeed = flag
                    }
                }
                if (reasons.isEmpty()) {
                    when {
                        "anti_burst" in itTags -> { score += 2.0; reasons.add("aporta seguro defensivo en peleas tardías") }
                        "anti_tank" in itTags -> { score += 1.8; reasons.add("asegura escalado de daño en juego tardío") }
                        "sustain" in itTags -> { score += 1.5; reasons.add("aumenta tu permanencia en peleas largas") }
                        else -> reasons.add("complementa tus estadísticas principales de rama")
                    }
                }
                if (score > bestScore) {
                    bestScore = score
                    bestMeta = it
                    bestReason = reasons.take(2).joinToString("; ").replaceFirstChar { c -> c.uppercase() } + "."
                    bestNeed = matchedNeed
                }
            }
            val chosen = bestMeta ?: break
            if (bestNeed != null) fulfilled.add(bestNeed)
            addItem(chosen.optString("name"), "situational", bestReason)
        }
        return selected
    }
}
