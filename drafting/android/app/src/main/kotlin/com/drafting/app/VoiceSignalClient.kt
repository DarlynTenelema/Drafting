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

    // Callbacks hacia CaptureService para las tarjetas independientes (50% -> 100% -> Consentimiento mutuo)
    var onDraftPingReceived: ((roomId: String, host: VoiceDraftCropSync.VoicePeerInfo) -> Unit)? = null
    var onPeerSyncedForCard: ((roomId: String, peer: VoiceDraftCropSync.VoicePeerInfo) -> Unit)? = null
    var onPairConnected: ((roomId: String, peerUserId: String, lkUrl: String, lkToken: String, lkConfigured: Boolean) -> Unit)? = null
    var onPairRejected: ((roomId: String, peerUserId: String) -> Unit)? = null
    var onPairWaiting: ((roomId: String, peerUserId: String) -> Unit)? = null
    var onParticipantLeft: ((roomId: String, peerUserId: String) -> Unit)? = null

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

    private fun buildWsUrl(httpBase: String): String {
        val wsBase = when {
            httpBase.startsWith("https://") -> "wss://" + httpBase.removePrefix("https://")
            httpBase.startsWith("http://") -> "ws://" + httpBase.removePrefix("http://")
            else -> "wss://$httpBase"
        }
        return "$wsBase/ws/voice"
    }

    private fun openSocket() {
        if (isStopped || currentBaseUrl.isBlank() || currentToken.isBlank()) return
        try {
            webSocket?.cancel()
        } catch (_: Throwable) {}

        val wsUrl = buildWsUrl(currentBaseUrl)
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
                    val roomId = payload.optString("room_id", "")
                    val hostNick = payload.optString("host_nickname", "Un aliado")
                    val hostCard = payload.optString("host_card_color", "blue")
                    VoiceHeadsUpNotifier.showDraftPing(ctx, hostNick, hostCard)

                    val hostPeer = VoiceDraftCropSync.VoicePeerInfo(
                        userId = payload.optString("host_user_id", ""),
                        nickname = hostNick,
                        tag = payload.optString("host_tag", ""),
                        cardColor = hostCard,
                        voicePoints = payload.optInt("host_points", 80),
                        champion = payload.optString("host_champion", ""),
                        role = payload.optString("host_role", ""),
                        profilePic = payload.optString("host_pic", "")
                    )
                    if (roomId.isNotBlank()) {
                        mainHandler.post {
                            onDraftPingReceived?.invoke(roomId, hostPeer)
                        }
                    }
                }

                "voice_participant_joined" -> {
                    val roomId = payload.optString("room_id", "")
                    val peer = VoiceDraftCropSync.VoicePeerInfo(
                        userId = payload.optString("user_id", ""),
                        nickname = payload.optString("wr_nickname", "Aliado"),
                        tag = payload.optString("wr_tag", ""),
                        cardColor = payload.optString("card_color", "blue"),
                        voicePoints = payload.optInt("voice_points", 80),
                        champion = payload.optString("champion", ""),
                        role = payload.optString("role", ""),
                        profilePic = payload.optString("profile_pic", "")
                    )

                    if (roomId.isNotBlank()) {
                        mainHandler.post {
                            onPeerSyncedForCard?.invoke(roomId, peer)
                        }
                    }
                }

                "voice_pair_connected" -> {
                    val roomId = payload.optString("room_id", "")
                    val peerUserId = payload.optString("peer_user_id", "")
                    val lkUrl = payload.optString("livekit_url", "")
                    val lkToken = payload.optString("livekit_token", "")
                    val lkConfigured = payload.optBoolean("livekit_configured", false)
                    if (roomId.isNotBlank() && peerUserId.isNotBlank()) {
                        mainHandler.post {
                            onPairConnected?.invoke(roomId, peerUserId, lkUrl, lkToken, lkConfigured)
                        }
                    }
                }

                "voice_pair_rejected" -> {
                    val roomId = payload.optString("room_id", "")
                    val peerUserId = payload.optString("peer_user_id", "")
                    if (peerUserId.isNotBlank()) {
                        mainHandler.post {
                            onPairRejected?.invoke(roomId, peerUserId)
                        }
                    }
                }

                "voice_pair_waiting" -> {
                    val roomId = payload.optString("room_id", "")
                    val peerUserId = payload.optString("peer_user_id", "")
                    if (peerUserId.isNotBlank()) {
                        mainHandler.post {
                            onPairWaiting?.invoke(roomId, peerUserId)
                        }
                    }
                }

                "voice_participant_left" -> {
                    val roomId = payload.optString("room_id", "")
                    val peerUserId = payload.optString("user_id", "")
                    if (peerUserId.isNotBlank()) {
                        mainHandler.post {
                            onParticipantLeft?.invoke(roomId, peerUserId)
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
