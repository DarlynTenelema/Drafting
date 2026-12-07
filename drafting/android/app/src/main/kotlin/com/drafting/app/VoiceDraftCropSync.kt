package com.drafting.app

import android.graphics.Bitmap
import android.util.Base64
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

/**
 * Recorta a escala 1:1 (sin pérdida de nitidez ni reescalado) la columna izquierda
 * del draft aliado de Wild Rift (x: 11%..31%, y: 11%..81%) y la envía al backend
 * para que Gemini 2.5 Flash lea los nicknames EXACTOS en cualquier idioma/alfabeto
 * (latino, ruso, chino, japonés, coreano, símbolos) usando 1 solo tile de imagen (258 tokens).
 */
object VoiceDraftCropSync {

    private const val TAG = "VoiceDraftCropSync"

    // Coordenadas calibradas sobre captura real de Wild Rift (solo columna de nombres aliados)
    private const val CROP_X_START = 0.11f
    private const val CROP_X_END = 0.31f
    private const val CROP_Y_START = 0.11f
    private const val CROP_Y_END = 0.81f

    data class VoicePeerInfo(
        val userId: String,
        val nickname: String,
        val tag: String,
        val cardColor: String,
        val voicePoints: Int,
        val champion: String,
        val role: String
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
        val detectedPlayers: List<String>,
        val peers: List<VoicePeerInfo>,
        val rawJson: String,
        val error: String? = null
    )

    /**
     * Recorta estrictamente la franja de nicknames aliados a resolución nativa 1:1.
     */
    fun cropAlliedRosterRegion(source: Bitmap): Bitmap? {
        val w = source.width
        val h = source.height
        if (w < 200 || h < 120) return null

        val x0 = (w * CROP_X_START).toInt().coerceIn(0, w - 2)
        val x1 = (w * CROP_X_END).toInt().coerceIn(x0 + 1, w)
        val y0 = (h * CROP_Y_START).toInt().coerceIn(0, h - 2)
        val y1 = (h * CROP_Y_END).toInt().coerceIn(y0 + 1, h)

        val cropW = (x1 - x0).coerceAtLeast(1)
        val cropH = (y1 - y0).coerceAtLeast(1)
        return try {
            Bitmap.createBitmap(source, x0, y0, cropW, cropH)
        } catch (e: Throwable) {
            Log.e(TAG, "Error recortando columna de nicknames: ${e.message}", e)
            null
        }
    }

    /**
     * Codifica el recorte en PNG sin pérdida para preservar al 100% la nitidez de caracteres finos.
     */
    fun encodeCropPngBase64(crop: Bitmap): String {
        val baos = ByteArrayOutputStream()
        crop.compress(Bitmap.CompressFormat.PNG, 100, baos)
        return Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP)
    }

    /**
     * Envía el recorte 1:1 a POST /api/v1/voice/sync-draft para extracción con Gemini 2.5 Flash
     * y sincronización mutua del lobby de voz.
     */
    fun syncDraftCropAsync(
        baseUrl: String,
        sessionToken: String,
        cropBitmap: Bitmap,
        onResult: (DraftSyncResponse) -> Unit
    ) {
        if (baseUrl.isBlank() || sessionToken.isBlank()) {
            onResult(errorResponse("Sesión o servidor no configurado"))
            return
        }

        val cropBase64 = try {
            encodeCropPngBase64(cropBitmap)
        } catch (e: Throwable) {
            onResult(errorResponse("Error codificando recorte: ${e.message}"))
            return
        }

        thread(name = "VoiceDraftCropSync") {
            var conn: HttpURLConnection? = null
            try {
                val url = URL("${baseUrl.trimEnd('/')}/api/v1/voice/sync-draft")
                conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 10_000
                    readTimeout = 15_000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("Authorization", "Bearer $sessionToken")
                }

                val payload = JSONObject().apply {
                    put("crop_image_base64", cropBase64)
                    put("image_mime", "image/png")
                }
                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                    writer.write(payload.toString())
                }

                val code = conn.responseCode
                val body = (if (code in 200..299) conn.inputStream else conn.errorStream)
                    ?.bufferedReader()?.use { it.readText() } ?: "{}"

                if (code !in 200..299) {
                    onResult(errorResponse("HTTP $code: $body", rawJson = body))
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

                val detectedArr = json.optJSONArray("detected_players") ?: JSONArray()
                val detectedPlayers = List(detectedArr.length()) { i -> detectedArr.optString(i, "") }
                    .filter { it.isNotBlank() }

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
                        detectedPlayers = detectedPlayers,
                        peers = peers,
                        rawJson = body
                    )
                )
            } catch (e: Exception) {
                Log.e(TAG, "Error en syncDraftCropAsync: ${e.message}", e)
                onResult(errorResponse(e.message ?: "Error de red"))
            } finally {
                conn?.disconnect()
            }
        }
    }

    private fun errorResponse(error: String, rawJson: String = "{}") = DraftSyncResponse(
        ok = false,
        synced = false,
        waiting = false,
        roomId = "",
        livekitUrl = "",
        livekitToken = "",
        livekitConfigured = false,
        matchedCount = 0,
        matchRatio = 0.0,
        detectedPlayers = emptyList(),
        peers = emptyList(),
        rawJson = rawJson,
        error = error
    )
}
