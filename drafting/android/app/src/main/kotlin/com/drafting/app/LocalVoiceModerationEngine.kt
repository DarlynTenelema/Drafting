package com.drafting.app

import android.content.Context
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.text.Normalizer
import java.util.Locale
import kotlin.concurrent.thread

/**
 * Motor Local de Moderación de Voz Diferida (0% lag durante la partida de Wild Rift).
 *
 * Flujo diseñado según Chat_de_voz.md:
 *  1. Durante la llamada, cualquier texto transcrito localmente (STT/ASR) se deposita
 *     en un JSON oculto temporal (`filesDir/voice_mod/pending_session.json`) SIN correr
 *     inferencia pesada en tiempo real para no congelar Wild Rift.
 *  2. Al terminar la llamada, analiza el JSON en segundo plano distinguiendo:
 *     - Jerga gamer normal ("mata al Teemo", "reviéntalo", "haz focus", "qué asco de champ") -> IGNORADA.
 *     - Insultos personales reales, acoso o discriminación (ES / EN / PT / FR) -> emite strike silencioso
 *       a POST /api/v1/voice/moderation/strike (que solo ajusta puntos 0–100, NUNCA banea).
 *  3. Borra el archivo JSON temporal inmediatamente tras el análisis (privacidad total).
 */
object LocalVoiceModerationEngine {

    private const val TAG = "LocalVoiceMod"
    private val lock = Any()

    @Volatile
    private var activeRoomId: String = ""

    private val pendingUtterances = mutableListOf<String>()

    // Expresiones legítimas de Wild Rift / LoL que jamás deben penalizarse
    private val gamerJargonWhitelist = listOf(
        "mata al", "maten al", "matalo", "mátalo", "matala", "mátala",
        "revientalo", "reviéntalo", "revienten", "destrozalo", "destrózalo",
        "haz focus", "hagan focus", "focus al", "foco al",
        "tira ulti", "gankea", "roten", "baron", "dragon", "heraldo", "nexo", "torre",
        "que asco de champ", "qué asco de champ", "champ roto", "campeon roto",
        "kill the", "kill him", "kill her", "nuke him", "focus the", "gank", "ult him",
        "mata o", "foca o", "tue le", "focus le"
    )

    // Insultos personales directos graves y discriminación (multilenguaje ES/EN/PT/FR)
    private val highSeverityTerms = listOf(
        "matate", "suicidate", "ojala te mueras", "muere en la vida real",
        "kys", "kill yourself", "nigger", "faggot", "retard",
        "negro de mierda", "indio de mierda", "maricon de mierda", "puto asco de persona",
        "macaco", "viado de merda", "fils de pute", "sale race"
    )

    private val mediumSeverityTerms = listOf(
        "hijo de puta", "hija de puta", "hdp", "malparido", "gonorrea",
        "imbecil", "idiota de mierda", "basura humana", "das asco como persona",
        "eres un cancer", "ojala te de cancer", "pedazo de mierda", "concha tu madre", "ctm",
        "motherfucker", "piece of shit", "trash human", "go die",
        "filho da puta", "seu lixo", "vai se foder", "va te faire foutre", "connard"
    )

    data class ModerationVerdict(
        val flagged: Boolean,
        val category: String,
        val severity: String,
        val confidence: Double,
        val snippet: String
    )

    fun startSession(context: Context, roomId: String) {
        synchronized(lock) {
            activeRoomId = roomId
            pendingUtterances.clear()
            savePendingJsonLocked(context)
        }
        Log.i(TAG, "Sesión de moderación diferida iniciada para roomId=$roomId")
    }

    /**
     * Registra una frase transcrita en el JSON oculto sin bloquear el hilo de juego.
     */
    fun recordUtterance(context: Context, transcript: String) {
        val clean = transcript.trim()
        if (clean.length < 3) return
        synchronized(lock) {
            if (pendingUtterances.size < 250) {
                pendingUtterances.add(clean.take(200))
                savePendingJsonLocked(context)
            }
        }
    }

    /**
     * Al cerrar la llamada, analiza las frases acumuladas en el JSON oculto, envía strikes si
     * hubo toxicidad real (filtrando jerga gamer) y borra el archivo temporal.
     */
    fun flushAndAnalyzeAsync(
        context: Context,
        roomId: String,
        baseUrl: String,
        sessionToken: String
    ) {
        val snapshot: List<String>
        synchronized(lock) {
            snapshot = if (pendingUtterances.isNotEmpty()) {
                pendingUtterances.toList()
            } else {
                loadPendingJsonLocked(context)
            }
            pendingUtterances.clear()
            deletePendingJsonLocked(context)
        }

        if (snapshot.isEmpty() || baseUrl.isBlank() || sessionToken.isBlank()) return

        thread(name = "VoiceModPostMatch", priority = Thread.NORM_PRIORITY - 2) {
            try {
                var worstVerdict: ModerationVerdict? = null
                for (line in snapshot) {
                    val v = classifyUtterance(line)
                    if (v.flagged) {
                        if (worstVerdict == null || severityRank(v.severity) > severityRank(worstVerdict.severity)) {
                            worstVerdict = v
                        }
                    }
                }
                if (worstVerdict != null) {
                    sendSilentStrike(baseUrl, sessionToken, roomId, worstVerdict)
                }
            } catch (e: Throwable) {
                Log.w(TAG, "Error en análisis post-partida de moderación: ${e.message}")
            }
        }
    }

    fun classifyUtterance(raw: String): ModerationVerdict {
        val norm = normalizeText(raw)
        if (norm.isBlank()) {
            return ModerationVerdict(false, "", "low", 0.0, "")
        }

        // 1. Verificar términos de gravedad alta (odio / acoso extremo) siempre bloqueados
        for (term in highSeverityTerms) {
            if (norm.contains(term)) {
                return ModerationVerdict(
                    flagged = true,
                    category = "hate_discrimination",
                    severity = "high",
                    confidence = 0.96,
                    snippet = raw.take(180)
                )
            }
        }

        // 2. Filtrar jerga gamer legítima (ej. "mata al Teemo", "haz focus al ADC")
        val hasGamerContext = gamerJargonWhitelist.any { norm.contains(it) }

        // 3. Buscar insultos personales directos
        for (term in mediumSeverityTerms) {
            if (norm.contains(term)) {
                // Si la frase mezcla jerga legítima del juego, intentar desambiguar post-partida
                // con el Micro-SLM local si ya está cargado en RAM (0% lag en partida, $0 cloud).
                if (hasGamerContext) {
                    val slmDecision = disambiguateWithLocalSlmIfLoaded(raw)
                    if (slmDecision == false) {
                        return ModerationVerdict(false, "", "low", 0.0, "")
                    }
                    // Si el SLM no está cargado o no confirma toxicidad personal, mantener por debajo
                    // del umbral 0.70 del backend para evitar falsos positivos con jerga gamer.
                    val conf = if (slmDecision == true) 0.85 else 0.55
                    return ModerationVerdict(
                        flagged = conf >= 0.70,
                        category = "severe_offensive",
                        severity = "medium",
                        confidence = conf,
                        snippet = raw.take(180)
                    )
                }
                return ModerationVerdict(
                    flagged = true,
                    category = "severe_offensive",
                    severity = "medium",
                    confidence = 0.90,
                    snippet = raw.take(180)
                )
            }
        }

        return ModerationVerdict(false, "", "low", 0.0, "")
    }

    /**
     * Usa el Micro-SLM local (si ya está cargado en RAM tras la partida) para distinguir
     * si una frase ambigua es jerga de Wild Rift ("GAMEPLAY") o un insulto personal ("TOXIC").
     * Devuelve null si el SLM no está cargado.
     */
    private fun disambiguateWithLocalSlmIfLoaded(utterance: String): Boolean? {
        val backend = LocalLlmEngine.slmBackend ?: return null
        if (!backend.isLoaded()) return null
        return try {
            val sys = "Classify the Wild Rift voice chat line. Reply ONLY one word: GAMEPLAY if it is normal game callout/jargon, or TOXIC if it is a direct personal insult."
            val out = backend.generate(sys, utterance.take(160), 6)?.uppercase(Locale.ROOT)?.trim() ?: return null
            when {
                out.contains("TOXIC") -> true
                out.contains("GAMEPLAY") -> false
                else -> null
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun severityRank(s: String): Int = when (s) {
        "high" -> 3
        "medium" -> 2
        else -> 1
    }

    private fun normalizeText(raw: String): String {
        val nfd = Normalizer.normalize(raw.lowercase(Locale.ROOT).trim(), Normalizer.Form.NFD)
        return nfd.replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")
            .replace("0", "o").replace("1", "i").replace("3", "e")
            .replace("4", "a").replace("@", "a")
            .replace(Regex("\\s+"), " ")
    }

    private fun getHiddenJsonFile(context: Context): File {
        val dir = File(context.filesDir, "voice_mod")
        if (!dir.exists()) dir.mkdirs()
        return File(dir, "pending_session.json")
    }

    private fun savePendingJsonLocked(context: Context) {
        try {
            val obj = JSONObject().apply {
                put("room_id", activeRoomId)
                put("utterances", JSONArray(pendingUtterances))
            }
            getHiddenJsonFile(context).writeText(obj.toString())
        } catch (_: Throwable) {}
    }

    private fun loadPendingJsonLocked(context: Context): List<String> {
        return try {
            val f = getHiddenJsonFile(context)
            if (!f.exists()) return emptyList()
            val obj = JSONObject(f.readText())
            val arr = obj.optJSONArray("utterances") ?: return emptyList()
            List(arr.length()) { i -> arr.optString(i, "") }.filter { it.isNotBlank() }
        } catch (_: Throwable) {
            emptyList()
        }
    }

    private fun deletePendingJsonLocked(context: Context) {
        try {
            val f = getHiddenJsonFile(context)
            if (f.exists()) f.delete()
        } catch (_: Throwable) {}
    }

    private fun sendSilentStrike(
        baseUrl: String,
        sessionToken: String,
        roomId: String,
        verdict: ModerationVerdict
    ) {
        var conn: HttpURLConnection? = null
        try {
            val url = URL("${baseUrl.trimEnd('/')}/api/v1/voice/moderation/strike")
            conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 8_000
                readTimeout = 10_000
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("Authorization", "Bearer $sessionToken")
            }
            val payload = JSONObject().apply {
                if (roomId.isNotBlank()) put("room_id", roomId)
                put("category", verdict.category)
                put("severity", verdict.severity)
                put("confidence", verdict.confidence)
                put("transcript_snippet", verdict.snippet)
            }
            OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { it.write(payload.toString()) }
            val code = conn.responseCode
            Log.i(TAG, "Strike silencioso enviado (HTTP $code, severity=${verdict.severity})")
        } catch (e: Exception) {
            Log.w(TAG, "No se pudo enviar strike silencioso: ${e.message}")
        } finally {
            conn?.disconnect()
        }
    }
}
