package com.drafting.app

import android.content.Context
import android.util.Log
import org.json.JSONObject
import java.text.Normalizer

/**
 * FASE 3.2 — Mini-RAG Offline de Wild Rift para el Chat Coach.
 *
 * Carga `assets/wr_coach_kb.json` (~80 KB, 143 campeones, counters, ítems y runas reales de WR)
 * e inyecta solo los hechos relevantes a la pregunta o captura del usuario para garantizar
 * 0% alucinaciones de LoL PC.
 */
object CoachKnowledgeBase {

    private const val TAG = "CoachKnowledgeBase"
    private const val ASSET_FILE = "wr_coach_kb.json"

    @Volatile
    private var rootJson: JSONObject? = null

    private var normalizedNameToKey: Map<String, String> = emptyMap()

    fun ensureLoaded(context: Context) {
        if (rootJson != null) return
        synchronized(this) {
            if (rootJson != null) return
            try {
                val raw = context.assets.open(ASSET_FILE).bufferedReader(Charsets.UTF_8).use { it.readText() }
                val json = JSONObject(raw)
                val champs = json.optJSONObject("champions")
                val map = HashMap<String, String>()
                if (champs != null) {
                    val keys = champs.keys()
                    while (keys.hasNext()) {
                        val k = keys.next()
                        map[normalize(k)] = k
                    }
                }
                normalizedNameToKey = map
                rootJson = json
                Log.i(TAG, "KB del Coach cargada (${map.size} campeones de Wild Rift)")
            } catch (e: Throwable) {
                Log.e(TAG, "No se pudo cargar $ASSET_FILE: ${e.message}", e)
            }
        }
    }

    /**
     * Construye un bloque compacto `[WR_KB]` con datos verificados de Wild Rift
     * para los campeones o situaciones detectadas en el mensaje + captura.
     */
    fun buildRelevantContext(context: Context, userText: String, screenshotJson: String?): String {
        ensureLoaded(context)
        val kb = rootJson ?: return ""
        val champsObj = kb.optJSONObject("champions") ?: return ""

        val combinedNorm = normalize("$userText ${screenshotJson ?: ""}")
        val matched = mutableListOf<String>()

        for ((normName, canonical) in normalizedNameToKey) {
            if (normName.length < 3) continue
            val pattern = Regex("(^|[^a-z0-9])${Regex.escape(normName)}([^a-z0-9]|$)")
            if (pattern.containsMatchIn(combinedNorm)) {
                matched.add(canonical)
                if (matched.size >= 3) break
            }
        }

        val sb = StringBuilder()
        if (matched.isNotEmpty()) {
            sb.append("[WR_KB] ")
            for (name in matched) {
                val c = champsObj.optJSONObject(name) ?: continue
                val roles = jsonArrayToList(c.optJSONArray("roles")).joinToString("/")
                val counters = jsonArrayToList(c.optJSONArray("countered_by")).take(3).joinToString(", ")
                val items = jsonArrayToList(c.optJSONArray("core_items")).take(2).joinToString(", ")
                val spike = c.optString("power_spike", "")
                val dmg = c.optString("damage_type", "")
                sb.append("$name ($roles, $dmg, spike: $spike")
                if (counters.isNotEmpty()) sb.append(", counters: $counters")
                if (items.isNotEmpty()) sb.append(", core: $items")
                sb.append("). ")
            }
        }

        // Inyectar reglas situacionales solo si el texto menciona curación/escudos/tanques/zhonya
        if (combinedNorm.contains("cura") || combinedNorm.contains("heal") ||
            combinedNorm.contains("warwick") || combinedNorm.contains("aatrox") ||
            combinedNorm.contains("soraka") || combinedNorm.contains("mundo")
        ) {
            sb.append("Anti-heal WR: Recordatorio letal / Mecanoespada punki (AD), Morellonomicón (AP), Malla de espinas (Tanque). ")
        }
        if (combinedNorm.contains("escudo") || combinedNorm.contains("shield") ||
            combinedNorm.contains("lulu") || combinedNorm.contains("seraphine") || combinedNorm.contains("sett")
        ) {
            sb.append("Anti-escudos WR: Colmillo de serpiente (AD), Tridente de oceánida (AP). ")
        }
        if (combinedNorm.contains("zhonya") || combinedNorm.contains("botas") || combinedNorm.contains("boots")) {
            sb.append("Regla WR actual: Reloj de arena de Zhonya y Cimitarra mercurial son objetos completos (no encantamientos); las botas evolucionan a Nivel 3. ")
        }

        return sb.toString().trim()
    }

    private fun jsonArrayToList(arr: org.json.JSONArray?): List<String> {
        if (arr == null) return emptyList()
        val list = ArrayList<String>(arr.length())
        for (i in 0 until arr.length()) {
            val v = arr.optString(i, "").trim()
            if (v.isNotEmpty()) list.add(v)
        }
        return list
    }

    private fun normalize(s: String): String {
        val decomposed = Normalizer.normalize(s, Normalizer.Form.NFD)
        return decomposed
            .replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")
            .lowercase()
    }
}
