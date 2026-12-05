package com.drafting.app

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.widget.Toast
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.net.URLEncoder
import java.util.concurrent.TimeUnit

/**
 * Cliente WebSocket ligero (`/ws/voice`) que corre mientras CaptureService está activo.
 *
 * Funciones:
 *  1. Mantiene al jugador online durante el draft y la partida de Wild Rift.
 *  2. Recibe `voice_draft_ping` / `voice_invite` en < 50 ms y muestra el aviso superior estilo WhatsApp.
 *  3. Cuando llega `voice_participant_joined` para un lobby en espera, entrega la tarjeta del compañero
 *     (nombre, campeón, rol, color, puntos) a CaptureService para que el usuario elija (Rechazar) o (Conectar llamada).
 */
object VoiceSignalClient {

    private const val TAG = "VoiceSignalClient"

    private val client: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .pingInterval(25, TimeUnit.SECONDS)
            .readTimeout(0, TimeUnit.MILLISECONDS)
            .retryOnConnectionFailure(true)
            .build()
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var webSocket: WebSocket? = null

    @Volatile
    private var isStopped: Boolean = true

    @Volatile
    private var currentBaseUrl: String = ""

    @Volatile
    private var currentToken: String = ""

    private var appContext: Context? = null
    private var reconnectAttempt: Int = 0

    // Callback hacia CaptureService para mostrar la tarjeta de confirmación (Rechazar / Conectar)
    var onPeerSyncedForCard: ((roomId: String, peer: DraftRosterOcrParser.VoicePeerInfo) -> Unit)? = null

    fun connect(context: Context, baseUrl: String?, sessionToken: String?) {
        if (baseUrl.isNullOrBlank() || sessionToken.isNullOrBlank()) return
        appContext = context.applicationContext
        currentBaseUrl = baseUrl.trimEnd('/')
        currentToken = sessionToken.trim()
        isStopped = false
        reconnectAttempt = 0
        openSocket()
    }

    fun disconnect() {
        isStopped = true
        mainHandler.removeCallbacksAndMessages(null)
        try {
            webSocket?.close(1000, "service_stopped")
        } catch (_: Throwable) {}
        webSocket = null
    }

    private fun buildWsUrl(httpBase: String, token: String): String {
        val wsBase = when {
            httpBase.startsWith("https://") -> "wss://" + httpBase.removePrefix("https://")
            httpBase.startsWith("http://") -> "ws://" + httpBase.removePrefix("http://")
            else -> "wss://$httpBase"
        }
        val encoded = URLEncoder.encode(token, "UTF-8")
        return "$wsBase/ws/voice?token=$encoded"
    }

    private fun openSocket() {
        if (isStopped || currentBaseUrl.isBlank() || currentToken.isBlank()) return
        try {
            webSocket?.cancel()
        } catch (_: Throwable) {}

        val wsUrl = buildWsUrl(currentBaseUrl, currentToken)
        val request = Request.Builder()
            .url(wsUrl)
            .addHeader("Authorization", "Bearer $currentToken")
            .build()

        webSocket = client.newWebSocket(request, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                reconnectAttempt = 0
                Log.i(TAG, "Canal de señalización /ws/voice conectado")
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                handleIncomingEvent(text)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                Log.w(TAG, "Desconexión /ws/voice: ${t.message}")
                scheduleReconnect()
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                if (!isStopped) {
                    scheduleReconnect()
                }
            }
        })
    }

    private fun scheduleReconnect() {
        if (isStopped) return
        reconnectAttempt = (reconnectAttempt + 1).coerceAtMost(5)
        val delayMs = (reconnectAttempt * 4_000L).coerceAtMost(20_000L)
        mainHandler.postDelayed({ openSocket() }, delayMs)
    }

    private fun handleIncomingEvent(raw: String) {
        val ctx = appContext ?: return
        try {
            val envelope = JSONObject(raw)
            val type = envelope.optString("type", "")
            val payload = envelope.optJSONObject("payload") ?: JSONObject()

            when (type) {
                "voice_draft_ping", "voice_invite" -> {
                    val hostNick = payload.optString("host_nickname", "Un aliado")
                    val hostCard = payload.optString("host_card_color", "blue")
                    VoiceHeadsUpNotifier.showDraftPing(ctx, hostNick, hostCard)
                }

                "voice_participant_joined" -> {
                    val roomId = payload.optString("room_id", "")
                    val peer = DraftRosterOcrParser.VoicePeerInfo(
                        userId = payload.optString("user_id", ""),
                        nickname = payload.optString("wr_nickname", "Aliado"),
                        tag = payload.optString("wr_tag", ""),
                        cardColor = payload.optString("card_color", "blue"),
                        voicePoints = payload.optInt("voice_points", 80),
                        champion = payload.optString("champion", ""),
                        role = payload.optString("role", "")
                    )

                    if (VoiceCallManager.isConnected && roomId == VoiceCallManager.activeRoomId) {
                        mainHandler.post {
                            Toast.makeText(ctx, "🎙️ ${peer.nickname} entró a la llamada", Toast.LENGTH_SHORT).show()
                        }
                    } else if (roomId.isNotBlank() && roomId == VoiceCallManager.pendingRoomId) {
                        // Mostrar tarjeta de confirmación (Rechazar / Conectar llamada) con color y campeón
                        mainHandler.post {
                            onPeerSyncedForCard?.invoke(roomId, peer)
                        }
                    }
                }

                "voice_room_closed" -> {
                    val roomId = payload.optString("room_id", "")
                    if (roomId.isNotBlank() && roomId == VoiceCallManager.activeRoomId) {
                        VoiceCallManager.disconnect(reason = "room_closed")
                    }
                }
            }
        } catch (e: Throwable) {
            Log.w(TAG, "Error procesando evento /ws/voice: ${e.message}")
        }
    }
}
