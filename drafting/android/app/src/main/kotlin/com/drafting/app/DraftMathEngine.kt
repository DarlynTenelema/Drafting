package com.drafting.app

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.text.Normalizer

/**
 * Motor Matemático de Draft Bilineal V2 con Poda por Rol (Port 1:1 de local_ai/draft_math_engine.py).
 *
 * Capa B:
 *  - Vector de 16 dimensiones por campeón + matrices bilineales W_cnt (16x16) y W_syn (16x16).
 *  - Tablas dispersas de hard_counters y duos verificados de Wild Rift.
 *  - Inferencia automática de rival directo (laneRival), winCon y danger.
 *  - Inyección automática de objetos anti-curación / anti-escudos según el equipo enemigo.
 *  - Ejecuta en < 1 ms en CPU ARM (Helio G99) con 0% alucinaciones.
 */
object DraftMathEngine {

    private const val AD = 0
    private const val AP = 1
    private const val TANK = 2
    private const val CC = 3
    private const val ENGAGE = 4
    private const val PEEL = 5
    private const val MOBILITY = 6
    private const val BURST = 7
    private const val ANTI_TANK = 8
    private const val BLIND_SAFE = 9
    private const val POKE_RANGE = 10
    private const val EARLY_LANE = 11
    private const val LATE_SCALING = 12
    private const val SUSTAIN_HEAL = 13
    private const val SHIELD_HEAVY = 14
    private const val ANTI_DASH_ZONE = 15

    data class ChampionData(
        val name: String,
        val roles: List<String>,
        val vec: IntArray,
        val tags: Set<String>,
        val runes: String,
        val items: List<String>
    )

    data class PickRecommendation(
        val name: String,
        val score: Double,
        val runes: String,
        val items: List<String>,
        val reasons: List<String>
    )

    data class MathDraftResult(
        val lang: String,
        val role: String,
        val draftPhase: String,
        val mySlot: Int,
        val myPick: String,
        val laneRival: String,
        val winCon: String,
        val danger: String,
        val needAntiHeal: Boolean,
        val needAntiShield: Boolean,
        val otp: String,
        val otpViable: Boolean,
        val allies: List<String>,
        val enemies: List<String>,
        val bans: List<String>,
        val exclude: List<String>,
        val evaluatedCandidates: Int,
        val latencyMs: Double,
        val top3: List<PickRecommendation>
    ) {
        fun toSlmInputJson(): String {
            val topArr = JSONArray()
            for (p in top3) {
                topArr.put(JSONObject().apply {
                    put("name", p.name)
                    put("runes", p.runes)
                    put("items", JSONArray(p.items))
                    put("reasons", JSONArray(p.reasons))
                })
            }
            return JSONObject().apply {
                put("lang", lang)
                put("role", role)
                put("draft_phase", draftPhase)
                put("my_slot", mySlot)
                put("my_pick", myPick)
                put("lane_rival", laneRival)
                put("win_con", winCon)
                put("danger", danger)
                put("need_anti_heal", needAntiHeal)
                put("need_anti_shield", needAntiShield)
                put("otp", otp)
                put("otp_viable", otpViable)
                put("allies", JSONArray(allies))
                put("enemies", JSONArray(enemies))
                put("bans", JSONArray(bans))
                put("exclude", JSONArray(exclude))
                put("top3", topArr)
            }.toString()
        }

        fun toDraftContextJson(): String {
            val suggested = top3.map { it.name }
            return JSONObject().apply {
                put("role", role)
                put("draft_phase", draftPhase)
                put("my_slot", mySlot)
                put("my_pick", myPick)
                put("lane_rival", laneRival)
                put("bans", JSONArray(bans))
                put("allies", JSONArray(allies))
                put("enemies", JSONArray(enemies))
                put("suggested", JSONArray(suggested))
            }.toString()
        }
    }

    private val roleAliases = mapOf(
        "baron" to "Baron", "top" to "Baron", "solo" to "Baron",
        "jungle" to "Jungle", "jungla" to "Jungle", "jg" to "Jungle",
        "mid" to "Mid", "medio" to "Mid", "central" to "Mid",
        "dragon" to "Dragon", "adc" to "Dragon", "bot" to "Dragon", "duo" to "Dragon",
        "support" to "Support", "soporte" to "Support", "apoyo" to "Support", "supp" to "Support", "sup" to "Support"
    )

    private val enchanterAllies = setOf("Lulu", "Milio", "Yuumi", "Janna", "Braum")

    @Volatile
    private var loaded = false
    @Volatile
    private var loadedOtaSha = ""
    private val lanes = mutableMapOf<String, List<String>>()
    private val champions = mutableMapOf<String, ChampionData>()
    private val lookup = mutableMapOf<String, String>()
    @Volatile
    private var sortedChampNamesDesc: List<String> = emptyList()
    private var wCnt: Array<DoubleArray> = emptyArray()
    private var wSyn: Array<DoubleArray> = emptyArray()
    private val hardCounters = mutableMapOf<String, Set<String>>()
    private val duos = mutableMapOf<String, Set<String>>()
    private val neverAgainstApNorm = mutableSetOf("presagio de randuin", "corazon de hielo", "grebas de metal")
    private val neverAgainstAdNorm = mutableSetOf("fuerza de la naturaleza", "rookern kaenico", "fauces de malmortius", "velo del hada de la muerte")
    private val manalessChampsNorm = mutableSetOf(
        "aatrox", "akali", "ambessa", "dr. mundo", "garen", "gnar", "katarina",
        "kennen", "lee sin", "mordekaiser", "renekton", "rengar", "riven",
        "rumble", "sett", "shen", "shyvana", "tryndamere", "viego",
        "vladimir", "yasuo", "yone", "zed"
    )
    private val manaItemsNorm = mutableSetOf(
        "corazon de hielo", "eco de luden", "vara de las edades", "baston del arcangel",
        "antorcha de fuego negro", "manamune", "llegada del invierno"
    )
    private val uniquePassiveGroups = mutableMapOf<String, Set<String>>(
        "lifeline" to setOf("calibrador de sterak", "fauces de malmortius", "arcoescudo inmortal"),
        "armor_pen_pct" to setOf("recordatorio letal", "recuerdos de lord dominik", "rencor de serylda", "ultimas palabras"),
        "spellblade" to setOf("fuerza de trinidad", "desgarrador divino", "guantelete de hielo", "perdicion del liche", "segador de esencia")
    )
    private val critChampionsNorm = mutableSetOf(
        "yasuo", "yone", "tryndamere", "jinx", "caitlyn", "tristana",
        "xayah", "sivir", "draven", "jhin", "lucian", "ashe", "twitch",
        "vayne", "nilah", "samira", "zeri", "graves", "maestro yi", "yunara"
    )
    private val situationalItems = mutableMapOf(
        "anti_heal_ad" to "Recordatorio letal",
        "anti_heal_ap" to "Morellonomicón",
        "anti_heal_tank" to "Malla de espinas",
        "anti_shield_ad" to "Colmillo de serpiente",
        "anti_shield_ap" to "Tridente de oceánida"
    )

    private fun norm(text: String): String {
        val nfkd = Normalizer.normalize(text.lowercase().trim(), Normalizer.Form.NFD)
        val noAccents = nfkd.replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")
        return noAccents.replace("'", "").replace(".", "").replace(" ", "")
    }

    private fun parseMatrix(arr: JSONArray?): Array<DoubleArray> {
        if (arr == null) return emptyArray()
        return Array(arr.length()) { i ->
            val row = arr.getJSONArray(i)
            DoubleArray(row.length()) { j -> row.getDouble(j) }
        }
    }

    private fun bilinearDot(v1: IntArray, mat: Array<DoubleArray>, v2: IntArray): Double {
        if (mat.isEmpty()) return 0.0
        var total = 0.0
        val n = minOf(v1.size, mat.size, v2.size)
        for (i in 0 until n) {
            val vi = v1[i]
            if (vi == 0) continue
            val row = mat[i]
            var s = 0.0
            for (j in 0 until n) {
                val vj = v2[j]
                if (vj != 0) {
                    val w = row[j]
                    if (w != 0.0) s += w * vj
                }
            }
            total += vi * s
        }
        return total
    }

    private fun normRuleItem(text: String): String {
        val nfkd = Normalizer.normalize(text.lowercase().trim(), Normalizer.Form.NFD)
        return nfkd.replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")
            .replace(Regex("\\s+"), " ")
            .trim()
    }

    private fun loadDraftRules(context: Context, otaRulesObj: JSONObject? = null) {
        val rulesRoot = otaRulesObj ?: try {
            val raw = context.assets.open("wr_draft_rules.json").bufferedReader(Charsets.UTF_8).use { it.readText() }
            JSONObject(raw)
        } catch (_: Exception) {
            null
        } ?: return

        rulesRoot.optJSONArray("never_against_ap")?.let { arr ->
            if (arr.length() > 0) {
                neverAgainstApNorm.clear()
                for (i in 0 until arr.length()) neverAgainstApNorm.add(normRuleItem(arr.getString(i)))
            }
        }
        rulesRoot.optJSONArray("never_against_ad")?.let { arr ->
            if (arr.length() > 0) {
                neverAgainstAdNorm.clear()
                for (i in 0 until arr.length()) neverAgainstAdNorm.add(normRuleItem(arr.getString(i)))
            }
        }
        rulesRoot.optJSONArray("crit_champions")?.let { arr ->
            if (arr.length() > 0) {
                critChampionsNorm.clear()
                for (i in 0 until arr.length()) critChampionsNorm.add(normRuleItem(arr.getString(i)))
            }
        }
        rulesRoot.optJSONArray("manaless_champions")?.let { arr ->
            if (arr.length() > 0) {
                manalessChampsNorm.clear()
                for (i in 0 until arr.length()) manalessChampsNorm.add(normRuleItem(arr.getString(i)))
            }
        }
        rulesRoot.optJSONArray("mana_items")?.let { arr ->
            if (arr.length() > 0) {
                manaItemsNorm.clear()
                for (i in 0 until arr.length()) manaItemsNorm.add(normRuleItem(arr.getString(i)))
            }
        }
        rulesRoot.optJSONObject("unique_passive_groups")?.let { groupsObj ->
            if (groupsObj.length() > 0) {
                uniquePassiveGroups.clear()
                for (gKey in groupsObj.keys()) {
                    val arr = groupsObj.optJSONArray(gKey) ?: continue
                    val set = HashSet<String>(arr.length())
                    for (i in 0 until arr.length()) set.add(normRuleItem(arr.getString(i)))
                    if (set.isNotEmpty()) uniquePassiveGroups[gKey] = set
                }
            }
        }
    }

    private fun passiveGroupForItem(itemName: String): String? {
        val key = normRuleItem(itemName)
        for ((group, items) in uniquePassiveGroups) {
            if (items.contains(key)) return group
        }
        return null
    }

    fun getChampionNamesByLengthDesc(): List<String> = sortedChampNamesDesc

    @Synchronized
    fun invalidate() {
        loaded = false
        loadedOtaSha = ""
    }

    private fun tryLoadFromV4Store(context: Context): Boolean {
        return try {
            val champsDoc = V4KnowledgeStore.readJson(context, "champions/index.json") ?: return false
            val synDoc = V4KnowledgeStore.readJson(context, "core/synergies_counters.json") ?: return false
            val champsObj = champsDoc.optJSONObject("champions") ?: return false
            if (champsObj.length() < 100) return false

            lanes.clear()
            champions.clear()
            lookup.clear()
            hardCounters.clear()
            duos.clear()

            wCnt = parseMatrix(synDoc.optJSONArray("w_cnt"))
            wSyn = parseMatrix(synDoc.optJSONArray("w_syn"))

            synDoc.optJSONObject("hard_counters")?.let { hcObj ->
                for (k in hcObj.keys()) {
                    val arr = hcObj.getJSONArray(k)
                    val set = HashSet<String>(arr.length())
                    for (i in 0 until arr.length()) set.add(arr.getString(i))
                    hardCounters[k] = set
                }
            }

            synDoc.optJSONObject("duos")?.let { dObj ->
                for (k in dObj.keys()) {
                    val arr = dObj.getJSONArray(k)
                    val set = HashSet<String>(arr.length())
                    for (i in 0 until arr.length()) set.add(arr.getString(i))
                    duos[k] = set
                }
            }

            val laneMapMut = HashMap<String, MutableList<String>>()
            synDoc.optJSONObject("lanes")?.let { lanesObj ->
                for (laneKey in lanesObj.keys()) {
                    val arr = lanesObj.getJSONArray(laneKey)
                    val list = ArrayList<String>(arr.length())
                    for (i in 0 until arr.length()) list.add(arr.getString(i))
                    laneMapMut[laneKey] = list
                }
            }

            for (champName in champsObj.keys()) {
                val cObj = champsObj.getJSONObject(champName)
                val rArr = cObj.optJSONArray("roles")
                val rList = ArrayList<String>(rArr?.length() ?: 0)
                if (rArr != null) {
                    for (i in 0 until rArr.length()) {
                        val role = rArr.getString(i)
                        rList.add(role)
                        val laneList = laneMapMut.getOrPut(role) { ArrayList() }
                        if (champName !in laneList) laneList.add(champName)
                    }
                }

                val vArr = cObj.optJSONArray("vec")
                val vec = IntArray(16) { i -> if (vArr != null && i < vArr.length()) vArr.getInt(i) else 0 }

                val tArr = cObj.optJSONArray("tags")
                val tags = HashSet<String>(tArr?.length() ?: 0)
                if (tArr != null) {
                    for (i in 0 until tArr.length()) tags.add(tArr.getString(i))
                }

                val runes = cObj.optString("default_runes", "")
                val iArr = cObj.optJSONArray("default_items")
                val itemsList = ArrayList<String>(iArr?.length() ?: 0)
                if (iArr != null) {
                    for (i in 0 until iArr.length()) itemsList.add(iArr.getString(i))
                }

                champions[champName] = ChampionData(champName, rList, vec, tags, runes, itemsList)
                lookup[norm(champName)] = champName
                val aliasesArr = cObj.optJSONArray("aliases")
                if (aliasesArr != null) {
                    for (i in 0 until aliasesArr.length()) {
                        val a = norm(aliasesArr.optString(i, ""))
                        if (a.isNotEmpty()) lookup[a] = champName
                    }
                }
            }

            for ((k, v) in laneMapMut) {
                lanes[k] = v
            }

            sortedChampNamesDesc = champions.keys.sortedByDescending { it.length }
            loadDraftRules(context, V4KnowledgeStore.readJson(context, "core/rules.json"))
            loadedOtaSha = "v4:${V4KnowledgeStore.getPatchVersion(context)}"
            registerCommonAliases()
            loaded = true
            true
        } catch (e: Throwable) {
            android.util.Log.e("DraftMathEngine", "Error cargando V4Store, usando fallback wr_vectors.json: ${e.message}", e)
            loaded = false
            false
        }
    }

    private fun registerCommonAliases() {
        lookup["masteryi"] = "Maestro Yi"
        lookup["mestreyi"] = "Maestro Yi"
        lookup["maitreyi"] = "Maestro Yi"
        lookup["bard"] = "Bardo"
        lookup["nunu"] = "Nunu y Willump"
        lookup["nunuewillump"] = "Nunu y Willump"
        lookup["nunuetwillump"] = "Nunu y Willump"
        lookup["nunu&willump"] = "Nunu y Willump"
        lookup["mundo"] = "Dr. Mundo"
        lookup["drmundo"] = "Dr. Mundo"
        lookup["tf"] = "Twisted Fate"
        lookup["mf"] = "Miss Fortune"
        lookup["j4"] = "Jarvan IV"
        lookup["aurelion"] = "Aurelion Sol"
        lookup["asol"] = "Aurelion Sol"
    }

    @Synchronized
    fun ensureLoaded(context: Context) {
        val v4PatchKey = "v4:${V4KnowledgeStore.getPatchVersion(context)}"
        if (loaded && loadedOtaSha == v4PatchKey && champions.size >= 140) return

        // 1. Fuente primaria: Árbol V4.1 (filesDir/v4_knowledge/ OTA -> fallback assets/v4/)
        if (tryLoadFromV4Store(context)) {
            return
        }

        // 2. Fallback legado: wr_vectors.json
        val flutterPrefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val otaSha = flutterPrefs.getString("flutter.wr_vectors_ota_sha256", "")?.trim().orEmpty()
        val otaJson = flutterPrefs.getString("flutter.wr_vectors_ota_json", null)
        val hasValidOta = !otaJson.isNullOrBlank() && otaJson.length > 5000

        if (loaded && (!hasValidOta || otaSha == loadedOtaSha)) return

        val jsonText = if (!otaJson.isNullOrBlank() && otaJson.length > 5000) {
            otaJson
        } else {
            context.assets.open("wr_vectors.json").bufferedReader(Charsets.UTF_8).use { it.readText() }
        }
        val root = try {
            JSONObject(jsonText)
        } catch (_: Exception) {
            val fallback = context.assets.open("wr_vectors.json").bufferedReader(Charsets.UTF_8).use { it.readText() }
            JSONObject(fallback)
        }

        lanes.clear()
        champions.clear()
        lookup.clear()
        hardCounters.clear()
        duos.clear()

        wCnt = parseMatrix(root.optJSONArray("w_cnt"))
        wSyn = parseMatrix(root.optJSONArray("w_syn"))

        root.optJSONObject("hard_counters")?.let { hcObj ->
            for (k in hcObj.keys()) {
                val arr = hcObj.getJSONArray(k)
                val set = HashSet<String>(arr.length())
                for (i in 0 until arr.length()) set.add(arr.getString(i))
                hardCounters[k] = set
            }
        }

        root.optJSONObject("duos")?.let { dObj ->
            for (k in dObj.keys()) {
                val arr = dObj.getJSONArray(k)
                val set = HashSet<String>(arr.length())
                for (i in 0 until arr.length()) set.add(arr.getString(i))
                duos[k] = set
            }
        }

        root.optJSONObject("situational_items")?.let { sObj ->
            for (k in sObj.keys()) {
                situationalItems[k] = sObj.getString(k)
            }
        }

        val lanesObj = root.getJSONObject("lanes")
        for (laneKey in lanesObj.keys()) {
            val arr = lanesObj.getJSONArray(laneKey)
            val list = ArrayList<String>(arr.length())
            for (i in 0 until arr.length()) list.add(arr.getString(i))
            lanes[laneKey] = list
        }

        val champsObj = root.getJSONObject("champions")
        for (champName in champsObj.keys()) {
            val cObj = champsObj.getJSONObject(champName)
            val rArr = cObj.getJSONArray("roles")
            val rList = ArrayList<String>(rArr.length())
            for (i in 0 until rArr.length()) rList.add(rArr.getString(i))

            val vArr = cObj.getJSONArray("vec")
            val vec = IntArray(16) { i -> if (i < vArr.length()) vArr.getInt(i) else 0 }

            val tArr = cObj.optJSONArray("tags")
            val tags = HashSet<String>(tArr?.length() ?: 0)
            if (tArr != null) {
                for (i in 0 until tArr.length()) tags.add(tArr.getString(i))
            }

            val runes = cObj.getString("runes")
            val iArr = cObj.optJSONArray("items")
            val itemsList = ArrayList<String>(iArr?.length() ?: 0)
            if (iArr != null) {
                for (i in 0 until iArr.length()) itemsList.add(iArr.getString(i))
            }
            champions[champName] = ChampionData(champName, rList, vec, tags, runes, itemsList)
            lookup[norm(champName)] = champName
        }

        sortedChampNamesDesc = champions.keys.sortedByDescending { it.length }
        loadDraftRules(context, root.optJSONObject("item_rules"))
        loadedOtaSha = if (hasValidOta) otaSha else ""
        registerCommonAliases()

        loaded = true
    }

    fun normalizeRole(role: String?): String {
        if (role.isNullOrBlank()) return "Mid"
        return roleAliases[norm(role)] ?: "Mid"
    }

    fun normalizeChamp(name: String?): String? {
        if (name.isNullOrBlank()) return null
        return lookup[norm(name)]
    }

    fun getAllChampionNames(): Set<String> = champions.keys

    fun primaryRoleFor(champion: String?): String? {
        val canonical = normalizeChamp(champion) ?: return null
        return champions[canonical]?.roles?.firstOrNull()
    }

    /**
     * Tolerancia OCR de distancia de edición <= 1 para nombres >= 5 caracteres
     * (evita fallos cuando ML Kit confunde I/L, 0/O o apóstrofes en Wild Rift).
     */
    fun normalizeChampFuzzy(name: String?): String? {
        normalizeChamp(name)?.let { return it }
        if (name.isNullOrBlank()) return null
        val q = norm(name)
        if (q.length < 5) return null
        var best: String? = null
        var bestDist = 2
        for ((k, canonical) in lookup) {
            if (kotlin.math.abs(k.length - q.length) > 1) continue
            val d = editDistanceLeq1(q, k)
            if (d < bestDist) {
                bestDist = d
                best = canonical
                if (d == 1) break
            }
        }
        return best
    }

    private fun editDistanceLeq1(a: String, b: String): Int {
        if (a == b) return 0
        val la = a.length
        val lb = b.length
        if (kotlin.math.abs(la - lb) > 1) return 2
        var i = 0
        var j = 0
        var edits = 0
        while (i < la && j < lb) {
            if (a[i] == b[j]) {
                i++
                j++
            } else {
                edits++
                if (edits > 1) return 2
                when {
                    la > lb -> i++
                    lb > la -> j++
                    else -> {
                        i++
                        j++
                    }
                }
            }
        }
        if (i < la || j < lb) edits++
        return edits
    }

    private fun normalizeList(items: List<String>): List<String> {
        val out = ArrayList<String>()
        for (item in items) {
            val c = normalizeChamp(item)
            if (c != null && !out.contains(c)) out.add(c)
        }
        return out
    }

    private fun inferLaneRival(normRole: String, normEnemies: List<String>): String {
        if (normEnemies.isEmpty()) return ""
        for (e in normEnemies) {
            val roles = champions[e]?.roles ?: continue
            if (roles.isNotEmpty() && roles[0] == normRole) return e
        }
        for (e in normEnemies) {
            val roles = champions[e]?.roles ?: continue
            if (normRole in roles) return e
        }
        return if (normEnemies.size == 1) normEnemies[0] else ""
    }

    private data class BanPsychology(
        val antiTankBanned: Int,
        val antiDashBanned: Int,
        val assassinsBanned: Int,
        val peelBanned: Int
    )

    private fun analyzeBanPsychology(normBans: List<String>): BanPsychology {
        var antiTank = 0
        var antiDash = 0
        var assassins = 0
        var peel = 0
        for (b in normBans) {
            val info = champions[b] ?: continue
            val v = info.vec
            val tags = info.tags
            if ("anti_tank" in tags || v[ANTI_TANK] >= 3) antiTank++
            if ("anti_dash" in tags || v[CC] >= 3) antiDash++
            if (v[BURST] >= 3 && v[MOBILITY] >= 3) assassins++
            if (v[PEEL] >= 3) peel++
        }
        return BanPsychology(antiTank, antiDash, assassins, peel)
    }

    private fun detectDraftPhase(
        normAllies: List<String>,
        normEnemies: List<String>,
        normMyPick: String?,
        explicitPhase: String,
        mySlot: Int
    ): String {
        val exp = norm(explicitPhase)
        if (!normMyPick.isNullOrBlank() || exp in setOf("fulllocked", "locked", "full", "ingame", "postpick")) {
            return "full_locked"
        }
        if (normAllies.size >= 4 && normEnemies.size >= 5) {
            return "full_locked"
        }
        if (normEnemies.isEmpty()) {
            return "first_pick"
        }
        if (mySlot >= 5 || exp == "lastpick" || normEnemies.size >= 4) {
            return "last_pick"
        }
        return "mid_draft"
    }

    private fun injectSituationalItems(
        baseItems: List<String>,
        candVec: IntArray,
        needAntiHeal: Boolean,
        needAntiShield: Boolean
    ): List<String> {
        val items = baseItems.take(3).toMutableList()
        if (items.isEmpty()) return items

        if (needAntiHeal) {
            val item = when {
                candVec[TANK] >= 3 -> situationalItems["anti_heal_tank"]
                candVec[AP] >= candVec[AD] -> situationalItems["anti_heal_ap"]
                else -> situationalItems["anti_heal_ad"]
            }
            if (!item.isNullOrBlank() && item !in items) {
                items[items.lastIndex] = item
            }
        } else if (needAntiShield) {
            val item = when {
                candVec[AP] >= candVec[AD] && candVec[AP] >= 2 -> situationalItems["anti_shield_ap"]
                candVec[AD] >= 2 -> situationalItems["anti_shield_ad"]
                else -> null
            }
            if (!item.isNullOrBlank() && item !in items) {
                items[items.lastIndex] = item
            }
        }
        return items
    }

    private fun buildTacticalDiagnosis(
        top1Name: String,
        top1Reasons: List<String>,
        laneRival: String,
        normAllies: List<String>,
        normEnemies: List<String>,
        enemyTanks: Int,
        enemyHighMob: Int,
        enemyBurst: Int,
        needAntiHeal: Boolean,
        needAntiShield: Boolean
    ): Pair<String, String> {
        val r0 = top1Reasons.firstOrNull() ?: "balanced_meta_pick"
        val winCon = when (r0) {
            "duo_synergy" -> {
                val partner = normAllies.firstOrNull { it in (duos[top1Name] ?: emptySet()) }
                if (partner != null) "combo_duo_$partner" else "combo_duo_aliado"
            }
            "hard_counter_pick" -> if (laneRival.isNotEmpty()) "dominar_linea_vs_$laneRival" else "castigar_counter_directo"
            "knockup_synergy", "combo_with_yasuo" -> "combo_5v5_levantamientos"
            "protect_hypercarry", "enchanter_hypercarry_combo" -> "escalar_y_proteger_carry"
            "anti_tank_shred" -> "derretir_frontline_en_5v5"
            "hard_anti_mobility", "lockdown_vs_mobility" -> "frenar_entradas_y_movilidad"
            "safe_blind_pick" -> "prioridad_segura_y_rotaciones"
            else -> "control_objetivos_y_peleas_5v5"
        }

        val danger = when {
            needAntiHeal -> {
                val healer = normEnemies.firstOrNull { (champions[it]?.vec?.get(SUSTAIN_HEAL) ?: 0) >= 3 }
                if (healer != null) "curacion_alta_$healer" else "curacion_enemiga_alta"
            }
            enemyBurst >= 2 -> "burst_asesinos_${laneRival.ifEmpty { normEnemies.firstOrNull() ?: "rival" }}"
            enemyHighMob >= 2 -> "alta_movilidad_rival"
            enemyTanks >= 2 -> "doble_frontline_tanque"
            needAntiShield -> "escudos_enemigos_altos"
            laneRival.isNotEmpty() -> "presion_linea_$laneRival"
            else -> "draft_abierto"
        }

        return winCon to danger
    }

    fun recommend(
        context: Context,
        role: String,
        bans: List<String> = emptyList(),
        allies: List<String> = emptyList(),
        enemies: List<String> = emptyList(),
        otp: String = "",
        myPick: String = "",
        draftPhase: String = "",
        mySlot: Int = 0,
        exclude: List<String> = emptyList(),
        lang: String = "es",
        topK: Int = 3
    ): MathDraftResult {
        ensureLoaded(context)
        val t0 = System.nanoTime()

        val normRole = normalizeRole(role)
        val normBans = normalizeList(bans)
        var normAllies = normalizeList(allies)
        val normEnemies = normalizeList(enemies)
        val normExclude = normalizeList(exclude)
        val normOtp = normalizeChamp(otp)
        val normMyPick = normalizeChamp(myPick)

        if (normMyPick != null && normAllies.contains(normMyPick)) {
            normAllies = normAllies.filter { it != normMyPick }
        }

        val detectedPhase = detectDraftPhase(normAllies, normEnemies, normMyPick, draftPhase, mySlot)
        val laneRival = inferLaneRival(normRole, normEnemies)
        val banPsych = analyzeBanPsychology(normBans)

        val blocked = HashSet<String>().apply {
            addAll(normBans)
            addAll(normAllies)
            addAll(normEnemies)
            addAll(normExclude)
        }

        val lanePool = lanes[normRole] ?: lanes["Mid"] ?: emptyList()
        val candidates = lanePool.filter { it !in blocked && champions.containsKey(it) }.toMutableList()
        if (normMyPick != null && champions.containsKey(normMyPick) && !candidates.contains(normMyPick)) {
            candidates.add(0, normMyPick)
        }

        val otpViableInRole = normOtp != null && lanePool.contains(normOtp)
        val otpAvailable = otpViableInRole && normOtp !in blocked

        var allyAd = 0
        var allyAp = 0
        var allyTank = 0
        var allyCc = 0
        var allyHasKnockup = false
        var allyHasHypercarry = false
        for (a in normAllies) {
            val c = champions[a] ?: continue
            allyAd += c.vec[AD]
            allyAp += c.vec[AP]
            allyTank += c.vec[TANK]
            allyCc += c.vec[CC]
            if ("knockup" in c.tags) allyHasKnockup = true
            if ("hypercarry" in c.tags) allyHasHypercarry = true
        }

        var enemyAd = 0
        var enemyAp = 0
        var enemyTanks = 0
        var enemyHighMob = 0
        var enemyBurst = 0
        var enemyCc = 0
        var enemyImmobile = 0
        var enemyHealSum = 0
        var enemyShieldSum = 0
        for (e in normEnemies) {
            val c = champions[e] ?: continue
            enemyAd += c.vec[AD]
            enemyAp += c.vec[AP]
            if (c.vec[TANK] >= 2) enemyTanks++
            if (c.vec[MOBILITY] >= 3) enemyHighMob++
            if (c.vec[BURST] >= 3) enemyBurst++
            if (c.vec[CC] >= 3) enemyCc++
            if (c.vec[MOBILITY] <= 1) enemyImmobile++
            enemyHealSum += c.vec[SUSTAIN_HEAL]
            enemyShieldSum += c.vec[SHIELD_HEAVY]
        }

        val rivalHeavyHeal = laneRival.isNotEmpty() && (champions[laneRival]?.vec?.get(SUSTAIN_HEAL) ?: 0) >= 3
        val needAntiHeal = enemyHealSum >= 5 || rivalHeavyHeal
        val needAntiShield = enemyShieldSum >= 6

        val isBlind = detectedPhase == "first_pick"
        val isLastPick = detectedPhase == "last_pick"
        val counterMult = if (isLastPick) 1.25 else 1.0
        val scored = ArrayList<PickRecommendation>(candidates.size)

        for (cand in candidates) {
            val info = champions[cand] ?: continue
            val v = info.vec
            val tags = info.tags
            var score = 0.0
            val reasons = ArrayList<Pair<Double, String>>()

            if (normMyPick != null && cand == normMyPick) {
                score += 100.0
                reasons.add(100.0 to "locked_champion_gameplan")
            }

            // 1. Interacción Bilineal Counter + Hard Counters directos
            if (normEnemies.isNotEmpty() && wCnt.isNotEmpty()) {
                var bilinearCnt = 0.0
                for (e in normEnemies) {
                    val ev = champions[e]?.vec ?: continue
                    val wLane = if (e == laneRival) 1.5 else 1.0
                    bilinearCnt += bilinearDot(v, wCnt, ev) * wLane
                }
                score += (bilinearCnt / normEnemies.size.coerceAtLeast(1)) * 0.45 * counterMult

                val hcTargets = hardCounters[cand] ?: emptySet()
                var hcCount = 0
                var hitsRival = false
                for (e in normEnemies) {
                    if (e in hcTargets) {
                        hcCount++
                        if (e == laneRival) hitsRival = true
                    }
                }
                if (hcCount > 0) {
                    val hcPts = (3.8 * hcCount + if (hitsRival) 2.0 else 0.0) * counterMult
                    score += hcPts
                    reasons.add(hcPts to "hard_counter_pick")
                }

                var counteredByCount = 0
                var rivalCountersMe = false
                for (e in normEnemies) {
                    if (cand in (hardCounters[e] ?: emptySet())) {
                        counteredByCount++
                        if (e == laneRival) rivalCountersMe = true
                    }
                }
                if (counteredByCount > 0) {
                    score -= (3.5 * counteredByCount + if (rivalCountersMe) 2.0 else 0.0)
                }
            }

            // 2. Interacción Bilineal Sinergia + Duos Icónicos
            if (normAllies.isNotEmpty() && wSyn.isNotEmpty()) {
                var bilinearSyn = 0.0
                for (a in normAllies) {
                    val av = champions[a]?.vec ?: continue
                    bilinearSyn += bilinearDot(v, wSyn, av)
                }
                score += (bilinearSyn / normAllies.size.coerceAtLeast(1)) * 0.35

                val duoPartners = duos[cand] ?: emptySet()
                val duoHits = normAllies.count { it in duoPartners }
                if (duoHits > 0) {
                    val duoPts = 5.2 * duoHits
                    score += duoPts
                    reasons.add(duoPts to "duo_synergy")
                }
            }

            // 3. Blind Pick + Psicología de Baneos
            if (isBlind) {
                val pts = v[BLIND_SAFE] * 3.0
                score += pts
                if (v[BLIND_SAFE] >= 3) reasons.add(pts to "safe_blind_pick")
                if (banPsych.antiTankBanned >= 2 && (v[TANK] >= 2 || v[ANTI_TANK] >= 3)) {
                    score += 3.8
                    reasons.add(3.8 to "ban_read_tanks_expected")
                }
                if (banPsych.antiDashBanned >= 2 && ("anti_dash" in tags || v[CC] >= 3)) {
                    score += 4.0
                    reasons.add(4.0 to "ban_read_mobility_expected")
                }
                if (banPsych.assassinsBanned >= 2 && (v[ENGAGE] >= 3 || v[BURST] >= 2)) {
                    score += 3.4
                    reasons.add(3.4 to "ban_read_carries_exposed")
                }
                if (banPsych.peelBanned >= 2 && (v[PEEL] >= 2 || v[TANK] >= 2)) {
                    score += 3.5
                    reasons.add(3.5 to "ban_read_dive_expected")
                }
            } else if (normEnemies.size == 1) {
                score += v[BLIND_SAFE] * 1.1
            }

            // 4. Balance de composición aliado
            if (normAllies.isNotEmpty()) {
                val dmgMult = if (normRole == "Support") 0.7 else 2.2
                if (allyAd >= 5 && allyAp <= 2 && v[AP] >= 2) {
                    val pts = v[AP] * dmgMult
                    score += pts
                    reasons.add(pts to "ap_needed")
                } else if (allyAp >= 5 && allyAd <= 2 && v[AD] >= 2) {
                    val pts = v[AD] * dmgMult
                    score += pts
                    reasons.add(pts to "ad_needed")
                }
                if (allyTank <= 1 && v[TANK] >= 2 && normRole in setOf("Baron", "Jungle", "Support")) {
                    val pts = v[TANK] * 1.8
                    score += pts
                    reasons.add(pts to "frontline_needed")
                }
                if (allyCc <= 2 && v[CC] >= 3) {
                    score += 2.6
                    reasons.add(2.6 to "cc_needed")
                }
            }

            // 5. Reglas tácticas explicables
            if (enemyTanks >= 2 && (v[ANTI_TANK] >= 3 || "anti_tank" in tags)) {
                val pts = (4.0 + enemyTanks * 1.0) * counterMult
                score += pts
                reasons.add(pts to "anti_tank_shred")
            }
            if (enemyHighMob >= 2) {
                if ("anti_dash" in tags || v[ANTI_DASH_ZONE] >= 3) {
                    val pts = 4.8 * counterMult
                    score += pts
                    reasons.add(pts to "hard_anti_mobility")
                } else if (v[CC] >= 3) {
                    val pts = 2.8 * counterMult
                    score += pts
                    reasons.add(pts to "lockdown_vs_mobility")
                }
            }
            if (enemyBurst >= 2 && (v[PEEL] >= 3 || v[TANK] >= 3)) {
                val pts = 3.0 * counterMult
                score += pts
                reasons.add(pts to "anti_burst_peel")
            }
            if (enemyAd >= 6 && enemyAp <= 2 && "anti_ad" in tags) {
                val pts = 5.5 * counterMult
                score += pts
                reasons.add(pts to "hard_anti_ad")
            }
            if (enemyAp >= 6 && enemyAd <= 2 && "anti_ap" in tags) {
                val pts = 5.5 * counterMult
                score += pts
                reasons.add(pts to "hard_anti_ap")
            }
            if (enemyCc >= 2 && "anti_cc" in tags) {
                val pts = 4.0 * counterMult
                score += pts
                reasons.add(pts to "anti_cc_shield")
            }
            if (enemyImmobile >= 2 && (v[ENGAGE] >= 3 || v[BURST] >= 3)) {
                val pts = 2.5 * counterMult
                score += pts
                reasons.add(pts to "punish_immobile")
            }

            // 6. Sinergias clásicas
            if (cand == "Yasuo" && allyHasKnockup) {
                score += 4.5
                reasons.add(4.5 to "knockup_synergy")
            }
            if ("knockup" in tags && "Yasuo" in normAllies) {
                score += 4.2
                reasons.add(4.2 to "combo_with_yasuo")
            }
            if (allyHasHypercarry && normRole == "Support" && v[PEEL] >= 3) {
                score += 4.2
                reasons.add(4.2 to "protect_hypercarry")
            }
            if ("hypercarry" in tags && normAllies.any { it in enchanterAllies }) {
                score += 3.8
                reasons.add(3.8 to "enchanter_hypercarry_combo")
            }

            // 7. Bono OTP
            if (otpAvailable && cand == normOtp) {
                score += 9.0
                reasons.add(9.0 to "otp_priority")
            }

            score += v[BLIND_SAFE] * 0.15 + v[CC] * 0.10

            val topReasons = reasons.sortedByDescending { it.first }.map { it.second }.take(3)
                .ifEmpty { listOf("balanced_meta_pick") }
            val adjItems = injectSituationalItems(info.items, v, needAntiHeal, needAntiShield)

            scored.add(PickRecommendation(cand, score, info.runes, adjItems, topReasons))
        }

        scored.sortWith(compareByDescending<PickRecommendation> { it.score }.thenBy { it.name })
        val top3List = scored.take(topK)
        val (winCon, danger) = if (top3List.isNotEmpty()) {
            buildTacticalDiagnosis(
                top1Name = top3List[0].name,
                top1Reasons = top3List[0].reasons,
                laneRival = laneRival,
                normAllies = normAllies,
                normEnemies = normEnemies,
                enemyTanks = enemyTanks,
                enemyHighMob = enemyHighMob,
                enemyBurst = enemyBurst,
                needAntiHeal = needAntiHeal,
                needAntiShield = needAntiShield
            )
        } else {
            "control_objetivos" to "draft_abierto"
        }

        val elapsedMs = (System.nanoTime() - t0) / 1_000_000.0

        return MathDraftResult(
            lang = lang.lowercase().take(2),
            role = normRole,
            draftPhase = detectedPhase,
            mySlot = mySlot,
            myPick = normMyPick ?: "",
            laneRival = laneRival,
            winCon = winCon,
            danger = danger,
            needAntiHeal = needAntiHeal,
            needAntiShield = needAntiShield,
            otp = normOtp ?: "",
            otpViable = if (normOtp != null) otpViableInRole else true,
            allies = normAllies,
            enemies = normEnemies,
            bans = normBans,
            exclude = normExclude,
            evaluatedCandidates = candidates.size,
            latencyMs = elapsedMs,
            top3 = top3List
        )
    }

    private fun compactRunes(fullRunes: String): String {
        val parts = fullRunes.split("|").map { it.trim() }
        if (parts.size < 3) return fullRunes
        val keystone = parts[0]
        val pList = parts[1].substringAfter(":").split(",").map { it.trim() }.take(2)
        val sec = parts[2].substringAfter(":").trim()
        return "$keystone + ${pList.joinToString(", ")} + $sec"
    }

    fun renderFastTacticalText(res: MathDraftResult): String {
        if (res.top3.isEmpty()) {
            return "PLAN A: Orianna\n• Táctica: Opción estable para ${res.role}."
        }
        val p1 = res.top3[0]
        val enemiesShort = res.enemies.take(3).joinToString(", ").ifEmpty { "el equipo rival" }
        val alliesShort = res.allies.take(2).joinToString(", ").ifEmpty { "tu equipo" }
        val rivalLabel = res.laneRival.ifEmpty { enemiesShort }

        val lanePlan = when (res.role) {
            "Baron" -> "Controla la oleada contra $rivalLabel para forzar duelos favorables y rota al primer objetivo."
            "Jungle" -> "Limpia rápido hacia tu línea con más potencial de eliminación y asegura visión antes de objetivos."
            "Mid" -> "Busca prioridad de oleada frente a $rivalLabel para rotar primero con tu jungla."
            "Dragon" -> "Farmea seguro sin exponerte al control enemigo y mantén distancia constante en peleas 5v5."
            else -> "Controla visión de arbustos y río, marca el ritmo en línea y guarda tu control clave para frenar entradas."
        }

        fun phraseFor(key: String): String = when (key) {
            "hard_counter_pick" -> "es counter directo en el enfrentamiento contra $rivalLabel"
            "duo_synergy" -> "forma un combo letal de dúo junto a $alliesShort"
            "locked_champion_gameplan" -> "juega alrededor de tus picos de poder y enfoca objetivos frente a $enemiesShort"
            "otp_priority" -> "aprovecha tu dominio OTP en ${res.role}"
            "ap_needed" -> "aporta el daño mágico (AP) que le falta a tu equipo"
            "ad_needed" -> "suma daño físico (AD) clave para equilibrar la composición"
            "frontline_needed" -> "brinda la línea frontal que tu equipo necesita"
            "cc_needed" -> "añade control de masas decisivo en peleas"
            "anti_tank_shred" -> "derrite la línea frontal de tanques rivales ($enemiesShort)"
            "hard_anti_mobility" -> "frena en seco la alta movilidad de $enemiesShort"
            "lockdown_vs_mobility" -> "asegura control puntual sobre enemigos móviles ($enemiesShort)"
            "anti_burst_peel" -> "neutraliza el burst enemigo y protege las peleas"
            "hard_anti_ad" -> "escala armadura y castiga una composición mayormente AD"
            "hard_anti_ap" -> "mitiga el exceso de daño mágico enemigo ($enemiesShort)"
            "anti_cc_shield" -> "anula el exceso de control de masas rival"
            "punish_immobile" -> "castiga a los enemigos sin movilidad ($enemiesShort)"
            "knockup_synergy" -> "combina su definitiva con los levantamientos de $alliesShort"
            "combo_with_yasuo" -> "habilita combos directos con Yasuo aliado"
            "protect_hypercarry" -> "protege y potencia a tu hiper-carry ($alliesShort)"
            "enchanter_hypercarry_combo" -> "escala imparable junto a tu soporte protector ($alliesShort)"
            "safe_blind_pick" -> "es un primer pick muy seguro sin counters duros en ${res.role}"
            else -> "ofrece el perfil más sólido y equilibrado para ${res.role}"
        }

        val mainReason = phraseFor(p1.reasons.firstOrNull() ?: "balanced_meta_pick")
        val antiNote = when {
            res.needAntiHeal -> " Prioriza corta-curas (${p1.items.lastOrNull() ?: "Heridas Graves"}) contra su regeneración."
            res.needAntiShield -> " Incluye anti-escudos (${p1.items.lastOrNull() ?: "antiescudos"}) en tu build."
            else -> ""
        }
        val p1Items = p1.items.take(3).joinToString(", ").ifEmpty { "objetos situacionales de Wild Rift" }
        val sb = StringBuilder()
        if (res.otp.isNotEmpty() && !res.otpViable) {
            sb.append("Aviso: Tu OTP ${res.otp} no rinde bien en ${res.role}, asegura un pick natural.\n")
        }
        sb.append("PLAN A: ${p1.name}\n")
        sb.append("• Táctica: ${p1.name} $mainReason. $lanePlan$antiNote\n")
        sb.append("• Runas: ${p1.runes}.\n")
        sb.append("• Objetos: $p1Items.")
        for (alt in res.top3.drop(1)) {
            val altReason = phraseFor(alt.reasons.firstOrNull() ?: "balanced_meta_pick")
                .replaceFirstChar { it.uppercase() }
            val shortRunes = compactRunes(alt.runes)
            val keyItem = alt.items.firstOrNull() ?: "objeto principal"
            sb.append("\n• ${alt.name}: $altReason. Runas: $shortRunes. Objeto clave: $keyItem.")
        }
        return sb.toString()
    }

    // =========================================================================
    // BOTÓN 1: MAPA DE TIERS (S+, S, A+, A, B, C, D) PARA LA GRILLA DE WILD RIFT
    // =========================================================================

    fun computeTierMap(
        context: Context,
        role: String,
        bans: List<String> = emptyList(),
        allies: List<String> = emptyList(),
        enemies: List<String> = emptyList(),
        otp: String = "",
        draftPhase: String = "",
        mySlot: Int = 0,
        lang: String = "es"
    ): Map<String, String> {
        val fullRes = recommend(
            context = context,
            role = role,
            bans = bans,
            allies = allies,
            enemies = enemies,
            otp = otp,
            myPick = "",
            draftPhase = draftPhase,
            mySlot = mySlot,
            topK = 100,
            lang = lang
        )
        val allScored = fullRes.top3
        if (allScored.isEmpty()) return emptyMap()

        val maxS = allScored.first().score
        val minS = allScored.last().score
        val span = (maxS - minS).coerceAtLeast(1.0)
        val total = allScored.size
        val out = LinkedHashMap<String, String>(total)

        allScored.forEachIndexed { idx, pick ->
            val normScore = (pick.score - minS) / span
            val rankPct = idx.toDouble() / total.coerceAtLeast(1)
            val tier = when {
                idx < 3 || (normScore >= 0.88 && rankPct <= 0.12) -> "S+"
                idx < 7 || (normScore >= 0.74 && rankPct <= 0.25) -> "S"
                normScore >= 0.60 || rankPct <= 0.40 -> "A+"
                normScore >= 0.46 || rankPct <= 0.58 -> "A"
                normScore >= 0.30 || rankPct <= 0.76 -> "B"
                normScore >= 0.16 || rankPct <= 0.90 -> "C"
                else -> "D"
            }
            out[pick.name] = tier
        }
        return out
    }

    // =========================================================================
    // BOTÓN 2: RUNAS + CORE + 4 SITUACIONALES VISUALES + RESPALDO ESTRATEGIA
    // =========================================================================

    data class SituationalCase(
        val threatChamp: String,
        val threatRole: String,
        val threatLabel: String,
        val items: List<String>
    )

    data class VisualLoadoutResult(
        val myPick: String,
        val role: String,
        val runes: List<String>,
        val coreItems: List<String>,
        val situationalCases: List<SituationalCase>,
        val allies: List<String>,
        val enemies: List<String>,
        val bans: List<String>,
        val offlineGuide: String,
        val showRunes: Boolean = true,
        val screenMode: String = "draft",
        val unidentifiedNotes: List<String> = emptyList()
    )

    private fun parseAllRuneNames(fullRunes: String): List<String> {
        val out = mutableListOf<String>()
        val parts = fullRunes.split("|").map { it.trim() }
        if (parts.isEmpty()) return out
        val ks = parts[0].substringAfter(":").trim()
        if (ks.isNotEmpty()) out.add(ks)
        if (parts.size >= 2) {
            parts[1].substringAfter(":").split(",").map { it.trim() }.filter { it.isNotEmpty() }.forEach {
                out.add(it)
            }
        }
        if (parts.size >= 3) {
            val sec = parts[2].substringAfter(":").trim()
            if (sec.isNotEmpty()) out.add(sec)
        }
        return out.distinct().take(5)
    }

    private fun selectBootsForMatch(myInfo: ChampionData, normEnemies: List<String>): String {
        var enemyAd = 0
        var enemyAp = 0
        var enemyCc = 0
        for (e in normEnemies) {
            val ev = champions[e]?.vec ?: continue
            enemyAd += ev[AD]
            enemyAp += ev[AP]
            if (ev[CC] >= 3) enemyCc++
        }
        val isTankOrBruiser = myInfo.vec[TANK] >= 2
        val isMage = myInfo.vec[AP] >= 3 && !isTankOrBruiser
        val isAdc = myInfo.roles.contains("Dragon") && myInfo.vec[AD] >= 3
        return when {
            enemyCc >= 2 || enemyAp > enemyAd + 3 -> "Botas de mercurio"
            enemyAd >= enemyAp + 3 || isTankOrBruiser -> "Grebas de metal"
            isMage -> "Botas de maná"
            isAdc -> "Grebas de berserker"
            else -> "Botas jonias de la lucidez"
        }
    }

    private fun inferEnemyRoleLabel(enemy: String, enemyByRole: Map<String, String>): String {
        for ((r, ch) in enemyByRole) {
            if (ch.equals(enemy, ignoreCase = true)) {
                return when (r) {
                    "Baron" -> "Top"
                    "Jungle" -> "JG"
                    "Mid" -> "Mid"
                    "Dragon" -> "ADC"
                    else -> "Supp"
                }
            }
        }
        return when (champions[enemy]?.roles?.firstOrNull() ?: "Mid") {
            "Baron" -> "Top"
            "Jungle" -> "JG"
            "Mid" -> "Mid"
            "Dragon" -> "ADC"
            else -> "Supp"
        }
    }

    private fun pickCounterItemsForThreat(
        myInfo: ChampionData,
        enemyInfo: ChampionData,
        coreItemsNorm: Set<String> = emptySet(),
        usedPassiveGroups: Set<String> = emptySet()
    ): List<String> {
        val myIsTank = myInfo.vec[TANK] >= 2
        val myIsAp = myInfo.vec[AP] >= 3
        val myIsSupport = myInfo.roles.contains("Support") && !myIsTank && myInfo.vec[PEEL] >= 2
        val myIsAdc = myInfo.roles.contains("Dragon") && myInfo.vec[AD] >= 3
        val myIsManaless = manalessChampsNorm.contains(normRuleItem(myInfo.name))

        val eAd = enemyInfo.vec[AD]
        val eAp = enemyInfo.vec[AP]
        val eTank = enemyInfo.vec[TANK]
        val eBurst = enemyInfo.vec[BURST]
        val eHeal = enemyInfo.vec[SUSTAIN_HEAL]
        val eShield = enemyInfo.vec[SHIELD_HEAVY]
        val enemyIsAp = eAp >= 2 && eAp > eAd
        val enemyIsPureAd = eAd >= 2 && eAp <= 1
        val enemyIsCrit = critChampionsNorm.contains(normRuleItem(enemyInfo.name))

        val rawCandidates = when {
            eHeal >= 3 -> when {
                myIsTank -> if (enemyIsAp) listOf("Rookern kaénico", "Fuerza de la naturaleza", "Malla de espinas") else listOf("Malla de espinas", "Corazón de hielo", "Coraza del muerto")
                myIsAp -> listOf("Morellonomicón", "Reloj de arena de Zhonya", "Velo del hada de la muerte")
                myIsAdc -> listOf("Recordatorio letal", "Sanguinaria", "Ángel de la guarda")
                else -> listOf("Mecanoespada punki", if (enemyIsAp) "Fauces de Malmortius" else "Baile de la muerte", "Ángel de la guarda")
            }
            eShield >= 3 -> when {
                myIsAp -> listOf("Tridente de oceánida", "Bastón del Vacío", "Reloj de arena de Zhonya")
                myIsTank -> if (enemyIsAp) listOf("Fuerza de la naturaleza", "Rookern kaénico") else listOf("Malla de espinas", "Coraza del muerto", "Corazón de hielo")
                else -> listOf("Colmillo de serpiente", if (enemyIsAp) "Fauces de Malmortius" else "Rencor de Serylda", "Ángel de la guarda")
            }
            enemyIsAp -> when {
                myIsTank -> listOf("Fuerza de la naturaleza", "Rookern kaénico", "Armadura de Warmog")
                myIsAp -> listOf("Velo del hada de la muerte", "Reloj de arena de Zhonya", "Impulso cósmico")
                myIsSupport -> listOf("Medallón de los Solari de Hierro", "Redención", "Velo del amanecer")
                else -> listOf("Fauces de Malmortius", "Final del ingenio", "Cimitarra mercurial")
            }
            eTank >= 3 -> when {
                myIsAp -> listOf("Tormento de Liandry", "Bastón del Vacío", "Creagrietas")
                myIsAdc -> listOf("Hoja del rey arruinado", "Recordatorio letal", "Recuerdos de Lord Dominik")
                else -> listOf("Desgarrador divino", "Cuchilla negra", "Hoja del rey arruinado")
            }
            enemyIsCrit -> when {
                myIsTank -> listOf("Presagio de Randuin", "Malla de espinas", "Coraza del muerto")
                myIsAp -> listOf("Reloj de arena de Zhonya", "Velo del hada de la muerte")
                myIsAdc -> listOf("Ángel de la guarda", "Arcoescudo inmortal", "Sanguinaria")
                myIsSupport -> listOf("Medallón de los Solari de Hierro", "Protector pétreo de gárgola")
                else -> listOf("Baile de la muerte", "Ángel de la guarda", "Calibrador de Sterak")
            }
            eBurst >= 3 && eAd >= 2 -> when {
                myIsTank -> listOf("Malla de espinas", "Coraza del muerto", "Corazón de hielo")
                myIsAp -> listOf("Reloj de arena de Zhonya", "Velo del hada de la muerte")
                myIsAdc -> listOf("Arcoescudo inmortal", "Ángel de la guarda", "Sanguinaria")
                myIsSupport -> listOf("Medallón de los Solari de Hierro", "Protector pétreo de gárgola")
                else -> listOf("Baile de la muerte", "Calibrador de Sterak", "Ángel de la guarda")
            }
            else -> when {
                myIsTank -> listOf("Malla de espinas", "Coraza del muerto", "Corazón de hielo")
                myIsAp -> listOf("Reloj de arena de Zhonya", "Sombrero mortal de Rabadon", "Velo del hada de la muerte")
                myIsAdc -> listOf("Ángel de la guarda", "Arcoescudo inmortal", "Sanguinaria")
                myIsSupport -> listOf("Redención", "Convergencia de Zeke", "Medallón de los Solari de Hierro")
                else -> listOf("Baile de la muerte", "Ángel de la guarda", "Calibrador de Sterak")
            }
        }

        // Candados deterministas basados en wr_draft_rules.json:
        // 1) Jamás ítems bloqueados contra AP (ej. Randuin) o contra AD puro.
        // 2) Jamás ítems de maná en campeones sin maná.
        // 3) Jamás duplicar ítems ya presentes en Objetos Core.
        // 4) Jamás duplicar pasivas únicas incompatibles (Salvacuerdas, % Pen, Hoja encantada).
        val chosen = mutableListOf<String>()
        val localGroups = HashSet<String>(usedPassiveGroups)
        for (item in rawCandidates) {
            val key = normRuleItem(item)
            if (enemyIsAp && neverAgainstApNorm.contains(key)) continue
            if (enemyIsPureAd && neverAgainstAdNorm.contains(key)) continue
            if (myIsManaless && manaItemsNorm.contains(key)) continue
            if (coreItemsNorm.contains(key)) continue
            val grp = passiveGroupForItem(item)
            if (grp != null && localGroups.contains(grp)) continue
            chosen.add(item)
            if (grp != null) localGroups.add(grp)
            if (chosen.size >= 2) break
        }
        if (chosen.isNotEmpty()) return chosen

        val fallbacks = if (enemyIsAp) {
            when {
                myIsTank -> listOf("Fuerza de la naturaleza", "Rookern kaénico")
                myIsAp -> listOf("Velo del hada de la muerte", "Reloj de arena de Zhonya")
                else -> listOf("Final del ingenio", "Cimitarra mercurial")
            }
        } else {
            when {
                myIsTank -> listOf("Coraza del muerto", "Malla de espinas")
                myIsAp -> listOf("Reloj de arena de Zhonya", "Velo del hada de la muerte")
                else -> listOf("Ángel de la guarda", "Baile de la muerte")
            }
        }
        return fallbacks.filter { !coreItemsNorm.contains(normRuleItem(it)) }.ifEmpty { fallbacks }.take(2)
    }

    fun buildVisualLoadout(
        context: Context,
        myPick: String,
        role: String,
        allies: List<String> = emptyList(),
        enemies: List<String> = emptyList(),
        bans: List<String> = emptyList(),
        enemyByRole: Map<String, String> = emptyMap(),
        screenMode: String = "draft",
        unidentifiedNotes: List<String> = emptyList()
    ): VisualLoadoutResult {
        ensureLoaded(context)
        val normRole = normalizeRole(role)
        val normMyPick = normalizeChamp(myPick) ?: lanes[normRole]?.firstOrNull() ?: "Orianna"
        val normEnemies = normalizeList(enemies)
        val normAllies = normalizeList(allies).filter { it != normMyPick }
        val normBans = normalizeList(bans)
        val myInfo = champions[normMyPick] ?: champions.values.first()

        val showRunes = screenMode != "loading"
        val runesList = if (showRunes) parseAllRuneNames(myInfo.runes) else emptyList()
        val boots = selectBootsForMatch(myInfo, normEnemies)
        val myIsManaless = manalessChampsNorm.contains(normRuleItem(myInfo.name))
        val safeCoreBase = myInfo.items.filter { !(myIsManaless && manaItemsNorm.contains(normRuleItem(it))) }
        val coreList = (listOf(boots) + safeCoreBase.take(4)).distinct().take(5)
        val coreItemsNorm = coreList.map { normRuleItem(it) }.toSet()
        val corePassiveGroups = coreList.mapNotNull { passiveGroupForItem(it) }.toSet()

        val prioritizedEnemies = if (screenMode == "prep_allies") {
            emptyList()
        } else {
            normEnemies
                .sortedByDescending { e ->
                    val ev = champions[e]?.vec
                    val roleBonus = if (inferEnemyRoleLabel(e, enemyByRole) == "Supp") -2 else 2
                    roleBonus + ((ev?.get(AD) ?: 0) + (ev?.get(AP) ?: 0) + (ev?.get(BURST) ?: 0))
                }
                .take(4)
        }

        val cases = prioritizedEnemies.map { enemyName ->
            val eInfo = champions[enemyName]
            val roleTag = inferEnemyRoleLabel(enemyName, enemyByRole)
            val items = if (eInfo != null) pickCounterItemsForThreat(myInfo, eInfo, coreItemsNorm, corePassiveGroups)
            else listOf("Ángel de la guarda", "Reloj de arena de Zhonya")
            SituationalCase(
                threatChamp = enemyName,
                threatRole = roleTag,
                threatLabel = "Si se fedea $enemyName ($roleTag)",
                items = items
            )
        }

        val mainTarget = prioritizedEnemies.firstOrNull() ?: "el carry rival"
        val keyAlly = normAllies.firstOrNull { (champions[it]?.vec?.get(AD) ?: 0) >= 3 || (champions[it]?.vec?.get(AP) ?: 0) >= 3 }
            ?: normAllies.firstOrNull() ?: "tu carry principal"
        val engageAlly = normAllies.firstOrNull { (champions[it]?.vec?.get(ENGAGE) ?: 0) >= 2 || (champions[it]?.vec?.get(CC) ?: 0) >= 3 }
        val peelAlly = normAllies.firstOrNull { (champions[it]?.vec?.get(PEEL) ?: 0) >= 2 }

        val shineNote = when {
            myInfo.vec[TANK] >= 3 || myInfo.vec[ENGAGE] >= 3 -> "Brillas iniciando peleas limpias y bloqueando entradas rivales."
            myInfo.vec[PEEL] >= 3 -> "Brillas protegiendo a $keyAlly y frenando a quien salte sobre tu equipo."
            myInfo.vec[BURST] >= 3 -> "Brillas cazando objetivos frágiles como $mainTarget desde flancos."
            else -> "Brillas controlando oleadas y marcando ventaja en peleas por objetivos."
        }
        val earlyNote = when (normRole) {
            "Baron" -> "Controla la oleada nivel 1-3, busca intercambios cortos y cuida visión contra el jungla."
            "Jungle" -> "Limpia hacia la línea con más CC aliado y asegura el primer Escurridizo."
            "Mid" -> "Busca prioridad de oleada para rotar primero con tu jungla al río."
            "Dragon" -> "Farmea seguro sin regalar vida y castiga cuando el soporte rival falle su control."
            else -> "Domina los arbustos en línea, presiona al nivel 2 y coloca visión antes de objetivos."
        }

        val offlineGuide = when (screenMode) {
            "prep_allies" -> {
                val alliesListStr = if (normAllies.isNotEmpty()) normAllies.joinToString(", ") else "tu equipo"
                val allyAd = normAllies.sumOf { champions[it]?.vec?.get(AD) ?: 0 } + myInfo.vec[AD]
                val allyAp = normAllies.sumOf { champions[it]?.vec?.get(AP) ?: 0 } + myInfo.vec[AP]
                val compBalance = when {
                    allyAd >= allyAp + 4 -> "Tu equipo tiene mucho daño físico (AD): busca peleas rápidas antes de que el rival acumule armadura."
                    allyAp >= allyAd + 4 -> "Tu equipo tiene mucho daño mágico (AP): coordina combos en área y fuerza objetivos antes de que compren resistencia mágica."
                    else -> "Tu composición está bien balanceada entre daño físico y mágico."
                }
                val synergyLine = when {
                    myInfo.vec[TANK] >= 2 || myInfo.vec[ENGAGE] >= 2 ->
                        "Tu misión es absorber daño, iniciar y crear espacio para que $keyAlly pegue libre."
                    engageAlly != null ->
                        "Sigue el control/iniciación de $engageAlly para encadenar daño sin exponerte primero."
                    peelAlly != null ->
                        "Juega cerca de $peelAlly para sobrevivir en peleas largas y castigar errores enemigos."
                    else ->
                        "Mantente coordinado con $keyAlly para forzar ventaja numérica en Dragón y Heraldo."
                }
                buildString {
                    append("ESTRATEGIA CON TUS ALIADOS ($alliesListStr):\n")
                    append("• Rol de $normMyPick: $shineNote\n")
                    append("• Sinergia clave: $synergyLine\n")
                    append("• Composición: $compBalance\n\n")
                    append("EARLY GAME:\n$earlyNote")
                }
            }
            "loading" -> {
                val directRival = enemyByRole[normRole]
                val rivalLine = if (!directRival.isNullOrBlank()) {
                    "Tu rival directo de línea es $directRival. "
                } else ""
                buildString {
                    append("PLAN 5V5 (SOLO OBJETOS — RUNAS YA FIJADAS):\n")
                    append("$rivalLine$shineNote\n\n")
                    append("PRIORIDAD EN PELEAS:\n• Focusear/frenar: $mainTarget\n• Proteger/jugar con: $keyAlly\n\n")
                    append("EARLY GAME:\n$earlyNote\n\n")
                    append("MID / LATE GAME:\nAdapta tus objetos situacionales arriba si $mainTarget o algún carry rival toma ventaja.")
                }
            }
            else -> buildString {
                append("DÓNDE BRILLA $normMyPick:\n$shineNote\n\n")
                append("A QUIÉN ATACAR Y AYUDAR:\n• Atacar: $mainTarget\n• Ayudar: $keyAlly\n\n")
                append("EARLY GAME:\n$earlyNote\n\n")
                append("MID / LATE GAME:\nPrioriza neutralizar a $mainTarget y pelea junto a $keyAlly en Dragón y Barón.")
            }
        }

        return VisualLoadoutResult(
            myPick = normMyPick,
            role = normRole,
            runes = runesList,
            coreItems = coreList,
            situationalCases = cases,
            allies = normAllies,
            enemies = normEnemies,
            bans = normBans,
            offlineGuide = offlineGuide,
            showRunes = showRunes,
            screenMode = screenMode,
            unidentifiedNotes = unidentifiedNotes
        )
    }
}
