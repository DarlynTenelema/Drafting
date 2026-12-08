package com.drafting.app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.util.Log
import androidx.core.content.ContextCompat
import io.livekit.android.ConnectOptions
import io.livekit.android.LiveKit
import io.livekit.android.RoomOptions
import io.livekit.android.events.RoomEvent
import io.livekit.android.events.collect
import io.livekit.android.room.Room
import io.livekit.android.room.track.LocalAudioTrackOptions
import io.livekit.android.room.track.RemoteTrackPublication
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.CopyOnWriteArraySet
import kotlin.concurrent.thread

/**
 * Gestor nativo de llamadas de voz en tiempo real (WebRTC vía LiveKit SFU).
 *
 * Incluye:
 *  - Audio-only optimizado para Wild Rift (cancelación de eco + supresión de ruido).
 *  - Detección en vivo de quién está hablando (`onActiveSpeakerChanged`) para el indicador en esquina.
 *  - Inicio y cierre automático de `LocalVoiceModerationEngine` (JSON diferido sin lag en partida).
 *  - Notificación a `POST /api/v1/voice/rooms/{roomId}/leave` para actualizar puntos 0–100.
 */
object VoiceCallManager {

    private const val TAG = "VoiceCallManager"
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    @Volatile
    private var activeRoom: Room? = null

    @Volatile
    private var eventsJob: Job? = null

    @Volatile
    private var appContextRef: Context? = null

    @Volatile
    var activeRoomId: String = ""
        private set

    @Volatile
    var isConnected: Boolean = false
        private set

    @Volatile
    private var isConnecting: Boolean = false

    @Volatile
    private var connectingRoomId: String = ""

    @Volatile
    var connectedSinceMs: Long = 0L
        private set

    @Volatile
    var isMuted: Boolean = false
        private set

    @Volatile
    var currentSpeakerName: String = ""
        private set

    @Volatile
    private var lastBaseUrl: String = ""

    @Volatile
    private var lastSessionToken: String = ""

    // Sala pendiente cuando el Jugador A captura primero y espera confirmación/tarjeta
    @Volatile
    var pendingRoomId: String = ""
        private set
    @Volatile
    var pendingLiveKitUrl: String = ""
        private set
    @Volatile
    var pendingLiveKitToken: String = ""
        private set
    @Volatile
    var pendingBaseUrl: String = ""
        private set
    @Volatile
    var pendingSessionToken: String = ""
        private set

    // Callbacks hacia CaptureService para actualizar UI flotante y notificación
    var onActiveSpeakerChanged: ((String) -> Unit)? = null
    var onCallStateChanged: ((Boolean) -> Unit)? = null
    var onMuteChanged: ((Boolean) -> Unit)? = null

    // Consentimiento mutuo por par:
    // - `allowedPeerIds`: pares con consentimiento mutuo A <-> B.
    // - `rejectedPeerIds`: pares rechazados en cualquier dirección (bloqueo bidireccional de audio, sin baneos).
    private val allowedPeerIds = CopyOnWriteArraySet<String>()
    private val rejectedPeerIds = CopyOnWriteArraySet<String>()

    @Volatile
    private var requireMutualAllow: Boolean = false

    fun allowPeerAudio(peerUserId: String) {
        val clean = peerUserId.trim()
        if (clean.isBlank()) return
        rejectedPeerIds.remove(clean)
        allowedPeerIds.add(clean)
        val room = activeRoom ?: return
        scope.launch {
            syncParticipantAudioSubscriptions(room, onlyPeerId = clean)
        }
    }

    fun markPeerRejectedLocally(peerUserId: String) {
        val clean = peerUserId.trim()
        if (clean.isBlank()) return
        allowedPeerIds.remove(clean)
        rejectedPeerIds.add(clean)
        val room = activeRoom ?: return
        scope.launch {
            syncParticipantAudioSubscriptions(room, onlyPeerId = clean)
        }
    }

    fun clearRejectedPeers() {
        allowedPeerIds.clear()
        rejectedPeerIds.clear()
        requireMutualAllow = false
    }

    private fun shouldSubscribeToPeer(peerId: String): Boolean {
        if (peerId in rejectedPeerIds) return false
        // Si estamos usando consentimiento mutuo por pares, exigir que el par esté explícitamente en allowedPeerIds
        if (requireMutualAllow || allowedPeerIds.isNotEmpty()) return peerId in allowedPeerIds
        return true
    }

    private fun syncParticipantAudioSubscriptions(room: Room, onlyPeerId: String? = null) {
        try {
            for (remote in room.remoteParticipants.values) {
                val id = remote.identity?.value ?: continue
                if (onlyPeerId != null && id != onlyPeerId) continue
                val allow = shouldSubscribeToPeer(id)
                remote.audioTrackPublications.forEach { (pub, _) ->
                    (pub as? RemoteTrackPublication)?.setSubscribed(allow)
                }
            }
        } catch (e: Throwable) {
            Log.w(TAG, "No se pudo sincronizar suscripción de audio: ${e.message}")
        }
    }

    fun hasMicrophonePermission(context: Context): Boolean {
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.RECORD_AUDIO
        ) == PackageManager.PERMISSION_GRANTED
    }

    fun stagePendingRoom(
        roomId: String,
        livekitUrl: String,
        livekitToken: String,
        baseUrl: String,
        sessionToken: String
    ) {
        pendingRoomId = roomId
        pendingLiveKitUrl = livekitUrl
        pendingLiveKitToken = livekitToken
        pendingBaseUrl = baseUrl
        pendingSessionToken = sessionToken
    }

    fun connectPendingIfMatches(
        context: Context,
        roomId: String,
        onResult: ((Boolean, String) -> Unit)? = null
    ) {
        if (roomId.isBlank() || roomId != pendingRoomId) return
        if (pendingLiveKitUrl.isBlank() || pendingLiveKitToken.isBlank()) return
        if (isConnected && activeRoomId == roomId) return

        val url = pendingLiveKitUrl
        val token = pendingLiveKitToken
        val base = pendingBaseUrl
        val auth = pendingSessionToken
        clearPending()

        connect(
            context = context,
            livekitUrl = url,
            livekitToken = token,
            roomId = roomId,
            baseUrl = base,
            sessionToken = auth,
            onResult = onResult
        )
    }

    fun clearPending() {
        pendingRoomId = ""
        pendingLiveKitUrl = ""
        pendingLiveKitToken = ""
    }

    fun connect(
        context: Context,
        livekitUrl: String,
        livekitToken: String,
        roomId: String,
        baseUrl: String,
        sessionToken: String,
        requireMutualAllow: Boolean = false,
        initialAllowedPeerId: String? = null,
        onResult: ((Boolean, String) -> Unit)? = null
    ) {
        if (livekitUrl.isBlank() || livekitToken.isBlank()) {
            onResult?.invoke(false, "LiveKit aún no está configurado en el servidor.")
            return
        }
        if (!hasMicrophonePermission(context)) {
            onResult?.invoke(false, "Permiso de micrófono requerido para unirte al chat de voz.")
            return
        }

        // Evitar doble conexión simultánea a la misma sala (previene DUPLICATE_IDENTITY en LiveKit)
        if ((isConnected && activeRoomId == roomId) || (isConnecting && connectingRoomId == roomId)) {
            if (!initialAllowedPeerId.isNullOrBlank()) {
                allowPeerAudio(initialAllowedPeerId)
            }
            onResult?.invoke(true, "Conectado al chat de voz")
            return
        }

        if (isConnected && activeRoomId.isNotEmpty() && activeRoomId != roomId) {
            disconnect(reason = "switched_room")
        }

        this.requireMutualAllow = requireMutualAllow
        if (!initialAllowedPeerId.isNullOrBlank()) {
            rejectedPeerIds.remove(initialAllowedPeerId.trim())
            allowedPeerIds.add(initialAllowedPeerId.trim())
        }
        isConnecting = true
        connectingRoomId = roomId
        appContextRef = context.applicationContext
        lastBaseUrl = baseUrl
        lastSessionToken = sessionToken

        scope.launch {
            try {
                val room = LiveKit.create(
                    appContext = context.applicationContext,
                    options = RoomOptions(
                        adaptiveStream = false,
                        dynacast = false,
                        audioTrackCaptureDefaults = LocalAudioTrackOptions(
                            noiseSuppression = true,
                            echoCancellation = true,
                            autoGainControl = true
                        )
                    )
                )

                // autoSubscribe = false evita fugas de audio hacia pares no aceptados o rechazados
                room.connect(
                    url = livekitUrl,
                    token = livekitToken,
                    options = ConnectOptions(
                        autoSubscribe = false,
                        audio = true,
                        video = false
                    )
                )
                room.localParticipant.setMicrophoneEnabled(true)

                // Suscribirse manualmente solo a los participantes permitidos por consentimiento mutuo
                syncParticipantAudioSubscriptions(room)

                activeRoom = room
                activeRoomId = roomId
                isConnected = true
                isConnecting = false
                connectingRoomId = ""
                connectedSinceMs = System.currentTimeMillis()
                isMuted = false
                currentSpeakerName = ""

                // Iniciar registro diferido de moderación local (0% lag durante partida) + puente STT offline
                LocalVoiceModerationEngine.startSession(context.applicationContext, roomId)
                LocalVoiceSttBridge.start(context.applicationContext)

                // Escuchar quién está hablando en tiempo real para el indicador de esquina
                eventsJob?.cancel()
                eventsJob = scope.launch {
                    room.events.collect { event ->
                        when (event) {
                            is RoomEvent.ActiveSpeakersChanged -> {
                                val names = event.speakers
                                    .filter { p -> shouldSubscribeToPeer(p.identity?.value ?: "") }
                                    .mapNotNull { p -> p.name?.takeIf { it.isNotBlank() } ?: p.identity?.value }
                                    .distinct()
                                val display = names.take(2).joinToString(", ")
                                currentSpeakerName = display
                                onActiveSpeakerChanged?.invoke(display)
                            }
                            is RoomEvent.TrackPublished -> {
                                val peerId = event.participant.identity?.value
                                if (!peerId.isNullOrBlank()) {
                                    (event.publication as? RemoteTrackPublication)?.setSubscribed(shouldSubscribeToPeer(peerId))
                                }
                            }
                            is RoomEvent.TrackSubscribed -> {
                                val peerId = event.participant.identity?.value
                                if (!peerId.isNullOrBlank() && !shouldSubscribeToPeer(peerId)) {
                                    (event.publication as? RemoteTrackPublication)?.setSubscribed(false)
                                }
                            }
                            is RoomEvent.Disconnected -> {
                                // Si LiveKit se desconecta por red/servidor, limpiar estado para no dejar la UI trabada
                                if (activeRoom === room) {
                                    LocalVoiceSttBridge.stop()
                                    activeRoom = null
                                    activeRoomId = ""
                                    isConnected = false
                                    isConnecting = false
                                    connectingRoomId = ""
                                    connectedSinceMs = 0L
                                    isMuted = false
                                    currentSpeakerName = ""
                                    onActiveSpeakerChanged?.invoke("")
                                    onCallStateChanged?.invoke(false)
                                }
                            }
                            else -> {}
                        }
                    }
                }

                onCallStateChanged?.invoke(true)
                Log.i(TAG, "Conectado a sala de voz LiveKit: roomId=$roomId")
                onResult?.invoke(true, "Conectado al chat de voz")
            } catch (e: Throwable) {
                Log.e(TAG, "Error conectando a LiveKit: ${e.message}", e)
                isConnected = false
                isConnecting = false
                connectingRoomId = ""
                connectedSinceMs = 0L
                activeRoom = null
                onCallStateChanged?.invoke(false)
                onResult?.invoke(false, e.message ?: "Error de conexión de voz")
            }
        }
    }

    fun toggleMute(): Boolean {
        val room = activeRoom ?: return isMuted
        val nextMuted = !isMuted
        isMuted = nextMuted
        LocalVoiceSttBridge.setMuted(nextMuted)
        onMuteChanged?.invoke(nextMuted)
        scope.launch {
            try {
                room.localParticipant.setMicrophoneEnabled(!nextMuted)
            } catch (e: Throwable) {
                Log.e(TAG, "Error cambiando mute: ${e.message}")
            }
        }
        return nextMuted
    }

    /**
     * Desconecta/silencia a UN compañero específico desde tu dispositivo sin salir de la llamada
     * con los demás aliados, y notifica al backend para descontar -1 punto al jugador desconectado.
     */
    fun disconnectPeerLocally(peerUserId: String, reason: String = "peer_disconnect"): Boolean {
        val room = activeRoom
        val roomId = activeRoomId
        if (peerUserId.isBlank()) return false

        // 1. Marcar como rechazado localmente y dejar de recibir audio de ese participante en LiveKit inmediatamente
        allowedPeerIds.remove(peerUserId.trim())
        rejectedPeerIds.add(peerUserId.trim())
        if (room != null) {
            scope.launch {
                syncParticipantAudioSubscriptions(room, onlyPeerId = peerUserId.trim())
            }
        }

        // 2. Notificar al backend POST /api/v1/voice/rooms/{roomId}/disconnect-peer
        val base = lastBaseUrl
        val token = lastSessionToken
        if (roomId.isNotBlank() && base.isNotBlank() && token.isNotBlank()) {
            notifyBackendPeerDisconnectAsync(base, token, roomId, peerUserId, reason)
        }
        return true
    }

    fun disconnect(reason: String = "normal", targetUserId: String? = null) {
        val roomToClose = activeRoom
        val roomIdToLeave = activeRoomId
        val base = lastBaseUrl
        val token = lastSessionToken
        val ctx = appContextRef

        LocalVoiceSttBridge.stop()
        eventsJob?.cancel()
        eventsJob = null
        activeRoom = null
        activeRoomId = ""
        isConnected = false
        isConnecting = false
        connectingRoomId = ""
        connectedSinceMs = 0L
        isMuted = false
        currentSpeakerName = ""
        clearRejectedPeers()
        clearPending()

        onActiveSpeakerChanged?.invoke("")
        onCallStateChanged?.invoke(false)

        scope.launch {
            try {
                roomToClose?.disconnect()
                roomToClose?.release()
            } catch (e: Throwable) {
                Log.w(TAG, "Error cerrando sala LiveKit: ${e.message}")
            }
        }

        // Ejecutar análisis post-partida del JSON oculto de moderación local
        if (ctx != null && roomIdToLeave.isNotBlank()) {
            LocalVoiceModerationEngine.flushAndAnalyzeAsync(ctx, roomIdToLeave, base, token)
        }

        if (roomIdToLeave.isNotBlank() && base.isNotBlank() && token.isNotBlank()) {
            notifyBackendLeaveAsync(base, token, roomIdToLeave, reason, targetUserId)
        }
    }

    fun getStateMap(): Map<String, Any> {
        val remoteCount = try {
            activeRoom?.remoteParticipants?.size ?: 0
        } catch (_: Throwable) {
            0
        }
        return mapOf(
            "isConnected" to isConnected,
            "isMuted" to isMuted,
            "roomId" to activeRoomId,
            "pendingRoomId" to pendingRoomId,
            "activeSpeaker" to currentSpeakerName,
            "participantCount" to (if (isConnected) remoteCount + 1 else 0)
        )
    }

    private fun notifyBackendPeerDisconnectAsync(
        baseUrl: String,
        sessionToken: String,
        roomId: String,
        targetUserId: String,
        reason: String
    ) {
        thread(name = "VoicePeerDisconnectSync") {
            var conn: HttpURLConnection? = null
            try {
                val url = URL("${baseUrl.trimEnd('/')}/api/v1/voice/rooms/$roomId/disconnect-peer")
                conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 6_000
                    readTimeout = 8_000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("Authorization", "Bearer $sessionToken")
                }
                val payload = JSONObject().apply {
                    put("target_user_id", targetUserId)
                    put("reason", reason)
                }
                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { it.write(payload.toString()) }
                conn.responseCode
            } catch (e: Exception) {
                Log.w(TAG, "No se pudo notificar disconnect-peer al backend: ${e.message}")
            } finally {
                conn?.disconnect()
            }
        }
    }

    private fun notifyBackendLeaveAsync(
        baseUrl: String,
        sessionToken: String,
        roomId: String,
        reason: String,
        targetUserId: String?
    ) {
        thread(name = "VoiceLeaveSync") {
            var conn: HttpURLConnection? = null
            try {
                val url = URL("${baseUrl.trimEnd('/')}/api/v1/voice/rooms/$roomId/leave")
                conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 6_000
                    readTimeout = 8_000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("Authorization", "Bearer $sessionToken")
                }
                val payload = JSONObject().apply {
                    put("reason", reason)
                    if (!targetUserId.isNullOrBlank()) {
                        put("target_user_id", targetUserId)
                    }
                }
                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { it.write(payload.toString()) }
                conn.responseCode
            } catch (e: Exception) {
                Log.w(TAG, "No se pudo notificar leave al backend: ${e.message}")
            } finally {
                conn?.disconnect()
            }
        }
    }
}
