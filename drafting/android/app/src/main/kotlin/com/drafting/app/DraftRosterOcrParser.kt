package com.drafting.app

import android.graphics.Bitmap
import android.util.Log
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import org.json.JSONArray
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.text.Normalizer
import java.util.Locale
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * Extractor 100% offline del JSON del Draft aliado de Wild Rift (< 60 ms):
 *  - Nickname EXACTO (preserva mayúsculas, minúsculas, números y símbolos)
 *  - Rol en la partida (Baron / Jungle / Mid / Dragon / Support)
 *  - Campeón seleccionado (o vacío si aún no elige)
 */
object DraftRosterOcrParser {

    private const val TAG = "DraftRosterOcr"

    private val recognizer by lazy {
        TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
    }

    private val ignoredPrefixes = listOf(
        "nivel de maestria", "mastery level", "nivel de maestr", "maestria",
        "seleccionando", "picking", "eligiendo", "bloqueando", "banning",
        "jugador ", "player ", "bot ", "beta", "confirmar", "confirm"
    )

    private val roleKeywords = mapOf(
        "calle del baron" to "Baron",
        "carril del baron" to "Baron",
        "baron lane" to "Baron",
        "solo lane" to "Baron",
        "rota do barao" to "Baron",
        "voie du baron" to "Baron",
        "baron" to "Baron",
        "solo" to "Baron",
        "top" to "Baron",
        "barao" to "Baron",
        "topo" to "Baron",
        "jungla" to "Jungle",
        "jungle" to "Jungle",
        "jg" to "Jungle",
        "selva" to "Jungle",
        "cacador" to "Jungle",
        "calle central" to "Mid",
        "carril central" to "Mid",
        "mid lane" to "Mid",
        "rota do meio" to "Mid",
        "voie du milieu" to "Mid",
        "central" to "Mid",
        "medio" to "Mid",
        "mid" to "Mid",
        "meio" to "Mid",
        "milieu" to "Mid",
        "calle del dragon" to "Dragon",
        "carril del dragon" to "Dragon",
        "dragon lane" to "Dragon",
        "duo lane" to "Dragon",
        "rota do dragao" to "Dragon",
        "voie du dragon" to "Dragon",
        "dragon" to "Dragon",
        "duo" to "Dragon",
        "tirador" to "Dragon",
        "adc" to "Dragon",
        "bot" to "Dragon",
        "atirador" to "Dragon",
        "tireur" to "Dragon",
        "apoyo" to "Support",
        "soporte" to "Support",
        "support" to "Support",
        "supp" to "Support",
        "suporte" to "Support",
        "soutien" to "Support"
    )

    private val defaultSlotRoles = listOf("Baron", "Jungle", "Mid", "Dragon", "Support")

    data class DraftSlotInfo(
        val nickname: String,
        val role: String,
        val champion: String
    ) {
        fun toJson(): JSONObject = JSONObject().apply {
            put("nickname", nickname)
            if (role.isNotBlank()) put("role", role)
            if (champion.isNotBlank()) put("champion", champion)
        }
    }

    data class VoicePeerInfo(
        val userId: String,
        val nickname: String,
        val tag: String,
        val cardColor: String,
        val voicePoints: Int,
        val champion: String,
        val role: String
    )

    data class RosterExtractionResult(
        val slots: List<DraftSlotInfo>,
        val nicknames: List<String>,
        val latencyMs: Long
    )

    data class DraftSyncResponse(
        val ok: Boolean,
        val synced: Boolean,
        val waiting: Boolean,
        val roomId: String,
        val livekitUrl: String,
        val livekitToken: String,
        val livekitConfigured: Boolean,
        val matchedCount: Int,
        val matchRatio: Double,
        val peers: List<VoicePeerInfo>,
        val rawJson: String,
        val error: String? = null
    )

    fun extractAlliedDraftSlots(bitmap: Bitmap): RosterExtractionResult {
        val t0 = System.nanoTime()
        return try {
            val image = InputImage.fromBitmap(bitmap, 0)
            val result = Tasks.await(recognizer.process(image), 3, TimeUnit.SECONDS)

            val w = bitmap.width.coerceAtLeast(1).toFloat()
            val h = bitmap.height.coerceAtLeast(1).toFloat()

            // Agrupar líneas candidatas en 5 franjas verticales (los 5 slots aliados)
            val slotCandidates = Array(5) { mutableListOf<Pair<Float, String>>() }
            val slotTop = 0.11f
            val slotBottom = 0.82f
            val slotHeight = (slotBottom - slotTop) / 5f

            for (block in result.textBlocks) {
                for (line in block.lines) {
                    val box = line.boundingBox ?: continue
                    val cx = box.exactCenterX() / w
                    val cy = box.exactCenterY() / h

                    if (cx < 0.08f || cx > 0.36f) continue
                    if (cy < slotTop || cy > slotBottom) continue

                    val text = line.text.trim()
                    if (text.length < 2 || text.length > 32) continue

                    val slotIdx = (((cy - slotTop) / slotHeight).toInt()).coerceIn(0, 4)
                    slotCandidates[slotIdx].add(cy to text)
                }
            }

            val slots = mutableListOf<DraftSlotInfo>()
            val seenNicks = mutableSetOf<String>()

            for (slot in 0 until 5) {
                val lines = slotCandidates[slot].sortedBy { it.first }
                if (lines.isEmpty()) continue

                var detectedRole = ""
                var detectedChampion = ""
                val nickCandidates = mutableListOf<String>()

                for ((_, rawText) in lines) {
                    val clean = rawText.replace(Regex("\\s+"), " ").trim()
                    val roleHit = detectRole(clean)
                    if (roleHit != null) {
                        if (detectedRole.isEmpty()) detectedRole = roleHit
                        continue
                    }
                    if (isIgnoredDraftText(clean)) continue

                    if (isAllUpperChampionLike(clean) && detectedChampion.isEmpty()) {
                        detectedChampion = formatChampionName(clean)
                        continue
                    }
                    nickCandidates.add(clean)
                }

                // Preservar EXACTAMENTE mayúsculas, minúsculas, números y símbolos del nickname
                val exactNick = nickCandidates.firstOrNull()
                    ?: if (detectedChampion.isNotEmpty() && lines.size == 1) "" else ""

                if (exactNick.length >= 2 && seenNicks.add(exactNick)) {
                    slots.add(
                        DraftSlotInfo(
                            nickname = exactNick,
                            role = detectedRole.ifEmpty { defaultSlotRoles[slot] },
                            champion = detectedChampion
                        )
                    )
                }
            }

            val ms = (System.nanoTime() - t0) / 1_000_000L
            Log.i(TAG, "Draft JSON extraído (${slots.size} slots) en ${ms}ms: $slots")
            RosterExtractionResult(
                slots = slots,
                nicknames = slots.map { it.nickname },
                latencyMs = ms
            )
        } catch (e: Throwable) {
            val ms = (System.nanoTime() - t0) / 1_000_000L
            Log.e(TAG, "Error extrayendo draft JSON: ${e.message}", e)
            RosterExtractionResult(slots = emptyList(), nicknames = emptyList(), latencyMs = ms)
        }
    }

    private fun detectRole(raw: String): String? {
        val norm = normalizeSimple(raw)
        if (norm.isEmpty()) return null
        roleKeywords[norm]?.let { return it }
        for ((k, v) in roleKeywords) {
            if (norm == k || (k.length >= 6 && norm.contains(k))) return v
        }
        return null
    }

    private fun isIgnoredDraftText(raw: String): Boolean {
        val norm = normalizeSimple(raw)
        if (norm.isEmpty()) return true
        if (roleKeywords.containsKey(norm)) return true
        if (ignoredPrefixes.any { norm.startsWith(it) }) return true
        if (norm.all { it.isDigit() || it == ':' || it == 's' }) return true
        return false
    }

    private fun isAllUpperChampionLike(raw: String): Boolean {
        val letters = raw.filter { it.isLetter() }
        if (letters.length < 2) return false
        return letters.all { it.isUpperCase() } && !raw.any { it.isDigit() }
    }

    private fun formatChampionName(upper: String): String {
        return upper.lowercase(Locale.ROOT)
            .split(" ")
            .joinToString(" ") { part ->
                part.replaceFirstChar { if (it.isLowerCase()) it.titlecase(Locale.ROOT) else it.toString() }
            }
    }

    private fun normalizeSimple(raw: String): String {
        val nfd = Normalizer.normalize(raw.lowercase(Locale.ROOT).trim(), Normalizer.Form.NFD)
        return nfd.replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")
            .replace(Regex("\\s+"), " ")
    }

    /**
     * Envía el JSON de slots (nickname exacto + rol + campeón) a POST /api/v1/voice/sync-draft.
     */
    fun syncDraftSlotsAsync(
        baseUrl: String,
        sessionToken: String,
        slots: List<DraftSlotInfo>,
        onResult: (DraftSyncResponse) -> Unit
    ) {
        if (slots.size < 2 || baseUrl.isBlank() || sessionToken.isBlank()) {
            onResult(
                DraftSyncResponse(
                    ok = false, synced = false, waiting = false,
                    roomId = "", livekitUrl = "", livekitToken = "",
                    livekitConfigured = false, matchedCount = 0, matchRatio = 0.0,
                    peers = emptyList(), rawJson = "{}",
                    error = "Insuficientes nombres detectados en el draft"
                )
            )
            return
        }

        thread(name = "VoiceDraftSync") {
            var conn: HttpURLConnection? = null
            try {
                val url = URL("${baseUrl.trimEnd('/')}/api/v1/voice/sync-draft")
                conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 10_000
                    readTimeout = 12_000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("Authorization", "Bearer $sessionToken")
                }

                val slotsArr = JSONArray()
                val playersArr = JSONArray()
                for (s in slots) {
                    slotsArr.put(s.toJson())
                    playersArr.put(s.nickname)
                }
                val payload = JSONObject().apply {
                    put("slots", slotsArr)
                    put("players", playersArr)
                }
                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                    writer.write(payload.toString())
                }

                val code = conn.responseCode
                val body = (if (code in 200..299) conn.inputStream else conn.errorStream)
                    ?.bufferedReader()?.use { it.readText() } ?: "{}"

                if (code !in 200..299) {
                    onResult(
                        DraftSyncResponse(
                            ok = false, synced = false, waiting = false,
                            roomId = "", livekitUrl = "", livekitToken = "",
                            livekitConfigured = false, matchedCount = 0, matchRatio = 0.0,
                            peers = emptyList(), rawJson = body, error = "HTTP $code: $body"
                        )
                    )
                    return@thread
                }

                val json = JSONObject(body)
                val synced = json.optBoolean("synced", false)
                val waiting = json.optBoolean("waiting", false)
                val peerArray = json.optJSONArray("participants")
                    ?: json.optJSONArray("candidates_notified")
                    ?: JSONArray()

                val peers = mutableListOf<VoicePeerInfo>()
                for (i in 0 until peerArray.length()) {
                    val obj = peerArray.optJSONObject(i) ?: continue
                    peers.add(
                        VoicePeerInfo(
                            userId = obj.optString("user_id", ""),
                            nickname = obj.optString("wr_nickname", "Aliado"),
                            tag = obj.optString("wr_tag", ""),
                            cardColor = obj.optString("card_color", "blue"),
                            voicePoints = obj.optInt("voice_points", 80),
                            champion = obj.optString("champion", ""),
                            role = obj.optString("role", "")
                        )
                    )
                }

                val matchedCount = if (synced) {
                    peers.size.coerceAtLeast(json.optInt("matched_names", 0))
                } else {
                    json.optInt("candidates_count", peers.size)
                }

                onResult(
                    DraftSyncResponse(
                        ok = true,
                        synced = synced,
                        waiting = waiting,
                        roomId = json.optString("room_id", ""),
                        livekitUrl = json.optString("livekit_url", ""),
                        livekitToken = json.optString("livekit_token", ""),
                        livekitConfigured = json.optBoolean("livekit_configured", false),
                        matchedCount = matchedCount,
                        matchRatio = json.optDouble("match_ratio", 0.0),
                        peers = peers,
                        rawJson = body
                    )
                )
            } catch (e: Exception) {
                Log.e(TAG, "Error en syncDraftSlotsAsync: ${e.message}", e)
                onResult(
                    DraftSyncResponse(
                        ok = false, synced = false, waiting = false,
                        roomId = "", livekitUrl = "", livekitToken = "",
                        livekitConfigured = false, matchedCount = 0, matchRatio = 0.0,
                        peers = emptyList(), rawJson = "{}", error = e.message
                    )
                )
            } finally {
                conn?.disconnect()
            }
        }
    }
}
