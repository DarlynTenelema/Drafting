package com.drafting.app

import android.animation.AnimatorSet
import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.ImageReader
import android.media.MediaPlayer
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import java.io.File
import java.io.FileOutputStream
import android.net.ConnectivityManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Base64
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.LayoutInflater
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.Locale
import java.util.concurrent.atomic.AtomicLong
import kotlin.concurrent.thread
import kotlin.math.abs
import kotlin.math.hypot

class CaptureService : Service() {
    companion object {
        const val ACTION_SHOW_BUBBLE = "com.drafting.app.ACTION_SHOW_BUBBLE"
        const val ACTION_STOP_SERVICE = "com.drafting.app.ACTION_STOP_SERVICE"
        const val ACTION_TOGGLE_MUTE = "com.drafting.app.ACTION_TOGGLE_MUTE"
        const val ACTION_HANGUP_VOICE = "com.drafting.app.ACTION_HANGUP_VOICE"
    }

    private val NOTIFICATION_ID = 101
    // v2 con IMPORTANCE_DEFAULT silencioso para que Android 12-16 siempre muestre la tarjeta
    // inmediatamente al mandar los botones flotantes a la (X) (Android cachea la importancia por ID).
    private val CHANNEL_ID = "DraftingCaptureChannel_v2"

    private lateinit var windowManager: WindowManager
    private lateinit var floatingView: View
    private var dismissOverlayView: FrameLayout? = null
    private var dismissCircleView: TextView? = null
    private var speakerCornerBadge: TextView? = null
    private var voiceCardsOverlay: VoiceCardsOverlayController? = null
    private var tierGridOverlay: TierGridOverlayController? = null
    private var overlayParams: WindowManager.LayoutParams? = null
    private var pendingVoiceCardPeer: VoiceDraftCropSync.VoicePeerInfo? = null
    private var pendingVoiceCardSync: VoiceDraftCropSync.DraftSyncResponse? = null
    private val syncedVoicePeers = mutableListOf<VoiceDraftCropSync.VoicePeerInfo>()

    private var mediaProjection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var imageReader: ImageReader? = null
    private var captureWidth: Int = 0
    private var captureHeight: Int = 0

    private var baseUrl: String? = null
    private var sessionToken: String? = null
    private var mainRole: String = "Auto"
    private var secondaryRole: String = "Auto"
    private var autofillRole: String = "Auto"
    private var gameMode: String = "wild_rift"
    private var isPremium: Boolean = false
    private var planTier: String = "plus"
    private var otpChampions: String = ""
    private var activeCreatorId: String? = null
    private var language: String = "es"
    private var modelTier: String = "local" // "local" por defecto (IA Híbrida + Voz Local)

    // Memoria de contexto de la captura actual (se borra al arrastrar la burbuja al círculo X)
    private var lastCapturedBase64: String? = null
    private var lastDraftContext: String? = null
    private val seenChampionsInDraft = mutableListOf<String>()
    private var hasCapturedInCurrentMatch: Boolean = false
    private var lockedMatchRole: String? = null
    private var lastVisionResult: LocalDraftVisionEngine.LocalVisionResult? = null
    private var currentVisualLoadout: DraftMathEngine.VisualLoadoutResult? = null
    private var lastBuildStateKey: String? = null
    private var currentStrategyText: String? = null
    private var isStrategyLoading: Boolean = false
    private var lastCaptureTimestampMs: Long = 0L
    private val matchMemoryTtlMs: Long = 12L * 60L * 1000L

    // Control de concurrencia para evitar múltiples análisis simultáneos y reinicios de voz
    private val analysisRequestSeq = AtomicLong(0L)
    @Volatile
    private var isAnalyzingDraft = false

    // Vigilante silencioso (Opción 2): tras mostrar los badges S+..D, detecta automáticamente
    // en segundo plano qué campeón toca el usuario en su slot dorado para abrir su build local ($0 Cloud).
    private val autoPickWatchSeq = AtomicLong(0L)
    private val captureAttemptSeq = AtomicLong(0L)
    private var captureWaitAnimator: AnimatorSet? = null
    private var captureWaitAnimatedView: View? = null
    @Volatile
    private var isAutoPickWatching = false

    private fun stopAutoPickWatcher() {
        autoPickWatchSeq.incrementAndGet()
        isAutoPickWatching = false
    }

    // Variables de Narrador Táctico (TTS local + WaveNet MediaPlayer para Aureon 1.0)
    private var tts: TextToSpeech? = null
    private var isTtsInitialized = false
    private var isTtsSpeaking = false
    private var pendingTtsAfterInit = false
    private var lastRecommendationText: String? = null
    private var lastVoiceScriptText: String? = null
    private var lastWaveNetAudioBase64: String? = null
    private var waveNetPlayer: MediaPlayer? = null
    private var ttsSpeechRate: Float = 1.38f

    private val urlRegex = Regex("""(?i)(https?://|www\.|[a-z0-9-]+\.(com|net|org|gg|io|me|tv|co|xyz|app|link|ly|be)(/|\b))""")
    private val offensiveWords = setOf(
        "puto", "puta", "putos", "putas", "mierda", "pendejo", "pendeja", "cabron", "cabrón",
        "marica", "maricon", "maricón", "verga", "chinga", "chingar", "culero", "idiota",
        "imbecil", "imbécil", "estupido", "estúpido", "zorra", "malparido", "gonorrea",
        "hijueputa", "hdp", "ctm", "ptm", "spcrf", "alv", "mmg", "mamaguevo", "coño",
        "gilipollas", "subnormal", "retrasado", "pelotudo", "boludo", "conchudo", "pajero",
        "porra", "caralho", "merda", "buceta", "viado", "fdp", "arrombado", "babaca", "vtmnc",
        "fuck", "fucking", "shit", "bitch", "asshole", "bastard", "dick", "pussy", "cunt",
        "retard", "faggot", "nigger", "nigga", "whore", "slut", "stfu", "gtfo", "kys",
        "putain", "connard", "salope", "encule", "enculé", "batard", "bâtard", "ntm"
    )
    private val allowedShortGamingTerms = setOf(
        "xd", "gg", "wp", "ff", "afk", "fps", "ms", "jg", "cc", "cd", "cdr",
        "hp", "mr", "vs", "wr", "pc", "tp", "qss", "dps", "lvl"
    )

    private val prefsListener = android.content.SharedPreferences.OnSharedPreferenceChangeListener { sharedPrefs, key ->
        if (key == "language" || key == "model_tier") {
            if (key == "language") {
                val updated = sharedPrefs.getString("language", "es") ?: "es"
                language = updated.lowercase().take(2)
            }
            if (key == "model_tier") {
                modelTier = "local"
            }
            Handler(Looper.getMainLooper()).post {
                refreshOverlayTexts()
                updateForegroundNotification()
            }
        }
    }

    private fun getCurrentModelTier(): String {
        modelTier = "local"
        return "local"
    }

    private fun getModelDisplayLabel(tier: String): String = "LOCAL ∞"

    private fun getCurrentLang(): String {
        val saved = try {
            getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE).getString("language", null)
        } catch (_: Exception) {
            null
        }
        if (!saved.isNullOrBlank()) {
            language = saved.lowercase().take(2)
        }
        return language.lowercase().take(2)
    }

    private fun refreshOverlayTexts() {
        if (!::floatingView.isInitialized) return
        val tier = getCurrentModelTier()
        floatingView.findViewById<TextView>(R.id.messageTitle)?.text = "${overlayTr("title")} • ${getModelDisplayLabel(tier)}"
        floatingView.findViewById<TextView>(R.id.loadingTextView)?.text = overlayTr("analyzing_match")
        floatingView.findViewById<EditText>(R.id.chatInputEditText)?.hint = overlayTr("chat_hint")

        // Chat desactivado en el MVP: una sola respuesta automatizada con 3 campeones + estrategia + runas
        val showChat = false
        val chatVis = if (showChat) View.VISIBLE else View.GONE
        floatingView.findViewById<ImageButton>(R.id.btnCollapseChatBar)?.visibility = chatVis
        floatingView.findViewById<EditText>(R.id.chatInputEditText)?.visibility = chatVis
        floatingView.findViewById<ImageButton>(R.id.btnSendChat)?.visibility = chatVis
        enableOverlayKeyboardFocus(false)
    }

    private fun overlayTr(key: String): String {
        val lang = getCurrentLang()
        return when (lang) {
            "pt" -> when (key) {
                "title" -> "RECOMENDAÇÃO IA"
                "analyzing_match" -> "Analisando partida..."
                "reconsulting" -> "Pensando em alternativas..."
                "chatting" -> "Consultando treinador IA..."
                "analyzing_toast" -> "Analisando..."
                "copied" -> "Recomendação copiada para a área de transferência!"
                "view_translucent" -> "Visão: Translúcida (65%)"
                "view_solid" -> "Visão: Sólida (94%)"
                "size_compact" -> "Tamanho: Compacto"
                "size_standard" -> "Tamanho: Padrão"
                "size_wide" -> "Tamanho: Amplo"
                "chat_hint" -> "Pergunte sobre runas, itens ou dúvidas..."
                "guard_offensive" -> "Não podemos permitir palavras ofensivas, por favor seja educado."
                "guard_links" -> "Não é permitido enviar links no chat."
                "guard_words" -> "Máximo de 50 palavras permitido por mensagem."
                "memory_cleared" -> "Bolha ocultada e dados da partida limpos. Toque na notificação para chamá-la novamente."
                "notif_title" -> "Drafting ativo (Toque para chamar a bolha)"
                "notif_text" -> "Arraste a bolha até o (X) para ocultá-la ou toque em Desligar"
                "notif_show_bubble" -> "Chamar Bolha"
                "notif_power_off" -> "Desligar"
                "err_429" -> "Limite temporário atingido. Aguarde alguns instantes."
                "err_401" -> "Sua sessão expirou. Abra o app Drafting e faça login novamente."
                "err_402" -> "Sem consultas disponíveis. Abra o Drafting e toque em 'Obter consultas'."
                "err_net" -> "Sem conexão com o servidor. Verifique seu WiFi/dados ou Modo Jogo."
                "err_timeout" -> "O servidor demorou para responder. Tente novamente."
                else -> key
            }
            "en" -> when (key) {
                "title" -> "AI RECOMMENDATION"
                "analyzing_match" -> "Analyzing match..."
                "reconsulting" -> "Thinking of alternatives..."
                "chatting" -> "Asking AI coach..."
                "analyzing_toast" -> "Analyzing..."
                "copied" -> "Recommendation copied to clipboard!"
                "view_translucent" -> "View: Translucent (65%)"
                "view_solid" -> "View: Solid (94%)"
                "size_compact" -> "Size: Compact"
                "size_standard" -> "Size: Standard"
                "size_wide" -> "Size: Wide"
                "chat_hint" -> "Ask about runes, items, or strategy..."
                "guard_offensive" -> "We cannot allow offensive words, please be polite."
                "guard_links" -> "Links are not allowed in chat."
                "guard_words" -> "Maximum 50 words allowed per message."
                "memory_cleared" -> "Bubble hidden and match data cleared. Tap the notification to call it back."
                "notif_title" -> "Drafting active (Tap to summon bubble)"
                "notif_text" -> "Drag bubble to (X) to hide or tap Turn Off to stop"
                "notif_show_bubble" -> "Summon Bubble"
                "notif_power_off" -> "Turn Off"
                "err_429" -> "Temporary rate limit reached. Please wait a moment."
                "err_401" -> "Your session has expired. Open Drafting and sign in again."
                "err_402" -> "No queries available. Open Drafting and tap 'Get queries'."
                "err_net" -> "No connection to server. Check your WiFi/data or Game Mode restrictions."
                "err_timeout" -> "Server took too long to respond. Please try again."
                else -> key
            }
            "fr" -> when (key) {
                "title" -> "RECOMMANDATION IA"
                "analyzing_match" -> "Analyse de la partie..."
                "reconsulting" -> "Recherche d'alternatives..."
                "chatting" -> "Consultation du coach IA..."
                "analyzing_toast" -> "Analyse en cours..."
                "copied" -> "Recommandation copiée dans le presse-papiers !"
                "view_translucent" -> "Vue : Translucide (65%)"
                "view_solid" -> "Vue : Solide (94%)"
                "size_compact" -> "Taille : Compacte"
                "size_standard" -> "Taille : Standard"
                "size_wide" -> "Taille : Large"
                "chat_hint" -> "Demandez des runes, objets ou conseils..."
                "guard_offensive" -> "Nous ne pouvons pas autoriser les mots offensants, veuillez être poli."
                "guard_links" -> "Les liens ne sont pas autorisés dans le chat."
                "guard_words" -> "Maximum 50 mots autorisés par message."
                "memory_cleared" -> "Bulle masquée et données effacées. Appuyez sur la notification pour la rappeler."
                "notif_title" -> "Drafting actif (Appuyez pour afficher la bulle)"
                "notif_text" -> "Glissez la bulle vers (X) pour masquer ou appuyez sur Arrêter"
                "notif_show_bubble" -> "Afficher la bulle"
                "notif_power_off" -> "Arrêter"
                "err_429" -> "Limite temporaire atteinte. Veuillez patienter un instant."
                "err_401" -> "Votre session a expiré. Ouvrez Drafting et reconnectez-vous."
                "err_402" -> "Aucune requête disponible. Ouvrez Drafting et appuyez sur 'Obtenir des requêtes'."
                "err_net" -> "Aucune connexion au serveur. Vérifiez votre WiFi/données ou le Mode Jeu."
                "err_timeout" -> "Le serveur a mis trop de temps à répondre. Veuillez réessayer."
                else -> key
            }
            else -> when (key) {
                "title" -> "RECOMENDACIÓN AI"
                "analyzing_match" -> "Analizando partida..."
                "reconsulting" -> "Pensando en nuevas alternativas..."
                "chatting" -> "Consultando al entrenador IA..."
                "analyzing_toast" -> "Analizando..."
                "copied" -> "¡Recomendación copiada al portapapeles!"
                "view_translucent" -> "Vista: Traslúcida (65%)"
                "view_solid" -> "Vista: Sólida (94%)"
                "size_compact" -> "Tamaño: Compacto"
                "size_standard" -> "Tamaño: Estándar"
                "size_wide" -> "Tamaño: Amplio"
                "chat_hint" -> "Pregunta por runas, objetos o dudas..."
                "guard_offensive" -> "No podemos permitir palabras ofensivas, por favor sé educado."
                "guard_links" -> "No está permitido enviar links en el chat."
                "guard_words" -> "Máximo 50 palabras permitidas por mensaje."
                "memory_cleared" -> "Burbuja retirada y datos de la partida borrados. Toca la notificación para volver a llamarla."
                "notif_title" -> "Drafting activo (Toca para llamar a la burbuja)"
                "notif_text" -> "Lleva la burbuja al círculo (X) para retirarla o toca Apagar"
                "notif_show_bubble" -> "Llamar Burbuja"
                "notif_power_off" -> "Apagar"
                "err_429" -> "Has alcanzado el límite temporal. Espera unos minutos."
                "err_401" -> "Tu sesión ha expirado. Abre la app Drafting e inicia sesión nuevamente."
                "err_402" -> "Sin consultas disponibles. Abre Drafting y toca 'Obtener consultas'."
                "err_net" -> "Sin conexión con el servidor. Revisa tu WiFi/datos o la restricción de red en segundo plano del Modo Juego."
                "err_timeout" -> "El servidor tardó en responder. Por favor intenta de nuevo."
                else -> key
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun startForegroundSafely(includeMicrophone: Boolean = false): Boolean {
        return try {
            val notification = buildNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                if (includeMicrophone &&
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
                    VoiceCallManager.hasMicrophonePermission(applicationContext)
                ) {
                    try {
                        startForeground(
                            NOTIFICATION_ID,
                            notification,
                            android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION or
                                android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                        )
                        return true
                    } catch (_: SecurityException) {
                        // Fallback a solo MEDIA_PROJECTION si el SO bloquea MICROPHONE en segundo plano
                    }
                }
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            true
        } catch (se: SecurityException) {
            android.util.Log.e("CaptureService", "SecurityException en startForeground: ${se.message}", se)
            false
        } catch (t: Throwable) {
            android.util.Log.e("CaptureService", "Error en startForeground: ${t.message}", t)
            false
        }
    }

    override fun onCreate() {
        super.onCreate()
        try {
            getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE)
                .registerOnSharedPreferenceChangeListener(prefsListener)
        } catch (_: Exception) {}
        createNotificationChannel()
        initTts()
        // NOTA Android 14+ (API 34+): NO llamar startForeground(MEDIA_PROJECTION) en onCreate().
        // Si el servicio se instancia por una notificación residual o sin token válido de MediaProjection,
        // Android 14+ lanza java.lang.SecurityException. Se inicia de forma segura en onStartCommand().
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) {
            notifyCaptureError("Capture service started without intent.")
            stopSelf()
            return START_NOT_STICKY
        }

        // Acciones desde la tarjeta de notificación estilo Shazam (Punto 1.3)
        when (intent.action) {
            ACTION_STOP_SERVICE -> {
                try {
                    getSystemService(NotificationManager::class.java)?.cancel(NOTIFICATION_ID)
                } catch (_: Exception) {}
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_SHOW_BUBBLE -> {
                if (mediaProjection == null && !::floatingView.isInitialized) {
                    try {
                        getSystemService(NotificationManager::class.java)?.cancel(NOTIFICATION_ID)
                    } catch (_: Exception) {}
                    stopSelf()
                    return START_NOT_STICKY
                }
                Handler(Looper.getMainLooper()).post {
                    summonBubbleFromNotification()
                }
                return START_NOT_STICKY
            }
            ACTION_TOGGLE_MUTE -> {
                if (mediaProjection == null && !VoiceCallManager.isConnected) {
                    stopSelf()
                    return START_NOT_STICKY
                }
                Handler(Looper.getMainLooper()).post {
                    val muted = VoiceCallManager.toggleMute()
                    if (::floatingView.isInitialized) {
                        floatingView.findViewById<Button>(R.id.btnVoiceMute)?.text =
                            if (muted) "Activar Mic" else "Silenciar"
                    }
                    updateForegroundNotification()
                }
                return START_NOT_STICKY
            }
            ACTION_HANGUP_VOICE -> {
                if (mediaProjection == null && !VoiceCallManager.isConnected) {
                    stopSelf()
                    return START_NOT_STICKY
                }
                Handler(Looper.getMainLooper()).post {
                    VoiceCallManager.disconnect(reason = "normal", targetUserId = null)
                    voiceCardsOverlay?.clearAll()
                    hideSpeakerCornerBadge()
                    if (::floatingView.isInitialized) {
                        floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer)?.visibility = View.GONE
                    }
                    pendingVoiceCardPeer = null
                    pendingVoiceCardSync = null
                    syncedVoicePeers.clear()
                    updateForegroundNotification()
                    Toast.makeText(applicationContext, "Llamada finalizada", Toast.LENGTH_SHORT).show()
                }
                return START_NOT_STICKY
            }
        }

        val code = intent.getIntExtra("code", 0)
        val data = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra("data", Intent::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra<Intent>("data")
        }

        // Validar permiso de MediaProjection ANTES de llamar startForeground en Android 14+
        if (code != android.app.Activity.RESULT_OK || data == null) {
            notifyCaptureError("Invalid capture permission data.")
            stopSelf()
            return START_NOT_STICKY
        }

        if (!startForegroundSafely(includeMicrophone = false)) {
            notifyCaptureError("Permiso de captura expirado o denegado. Activa el escáner nuevamente.")
            stopSelf()
            return START_NOT_STICKY
        }
        val incomingBaseUrl = intent.getStringExtra("baseUrl")
        if (!incomingBaseUrl.isNullOrBlank()) {
            baseUrl = incomingBaseUrl
            getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE).edit().putString("base_url", incomingBaseUrl).apply()
        }
        val incomingSessionToken = intent.getStringExtra("sessionToken")
        if (!incomingSessionToken.isNullOrBlank()) {
            sessionToken = incomingSessionToken
            getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE).edit().putString("session_token", incomingSessionToken).apply()
        }
        // Conectar señalización ligera de voz (/ws/voice) para tarjetas 50% -> 100% y consentimiento mutuo
        VoiceSignalClient.onDraftPingReceived = { roomId, hostPeer ->
            Handler(Looper.getMainLooper()).post {
                voiceCardsOverlay?.showPreview50(roomId, hostPeer)
            }
        }
        VoiceSignalClient.onPeerSyncedForCard = { roomId, peer ->
            Handler(Looper.getMainLooper()).post {
                floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer)?.visibility = View.GONE
                voiceCardsOverlay?.showVerified100(roomId, peer)
            }
        }
        VoiceSignalClient.onPairWaiting = { _, peerUserId ->
            Handler(Looper.getMainLooper()).post {
                voiceCardsOverlay?.markPeerWantsToConnect(peerUserId)
            }
        }
        VoiceSignalClient.onPairRejected = { _, peerUserId ->
            Handler(Looper.getMainLooper()).post {
                VoiceCallManager.markPeerRejectedLocally(peerUserId)
                voiceCardsOverlay?.removeCard(peerUserId)
                syncedVoicePeers.removeAll { it.userId == peerUserId }
            }
        }
        VoiceSignalClient.onParticipantLeft = { _, peerUserId ->
            Handler(Looper.getMainLooper()).post {
                VoiceCallManager.markPeerRejectedLocally(peerUserId)
                voiceCardsOverlay?.removeCard(peerUserId)
                syncedVoicePeers.removeAll { it.userId == peerUserId }
                updateForegroundNotification()
            }
        }
        VoiceSignalClient.onPairConnected = { roomId, peerUserId, lkUrl, lkToken, lkConfigured ->
            Handler(Looper.getMainLooper()).post {
                handleMutualPairConnected(roomId, peerUserId, lkUrl, lkToken, lkConfigured)
            }
        }
        VoiceCallManager.onActiveSpeakerChanged = { speakerName ->
            Handler(Looper.getMainLooper()).post {
                updateSpeakerCornerBadge(speakerName)
                if (VoiceCallManager.isConnected) {
                    updateForegroundNotification()
                }
            }
        }
        VoiceCallManager.onMuteChanged = { _ ->
            Handler(Looper.getMainLooper()).post {
                updateForegroundNotification()
            }
        }
        VoiceCallManager.onCallStateChanged = { connected ->
            Handler(Looper.getMainLooper()).post {
                updateVoiceOverlayButtons(connected)
                if (!connected) {
                    hideSpeakerCornerBadge()
                    voiceCardsOverlay?.clearAll()
                }
                updateForegroundNotification()
            }
        }
        VoiceSignalClient.connect(applicationContext, baseUrl, sessionToken)
        // Recuperar tarjetas al 50% pendientes si el usuario activó la burbuja tras recibir el push
        if (!baseUrl.isNullOrBlank() && !sessionToken.isNullOrBlank()) {
            VoiceDraftCropSync.fetchPendingPingsAsync(baseUrl!!, sessionToken!!) { pings ->
                Handler(Looper.getMainLooper()).post {
                    for (p in pings) {
                        voiceCardsOverlay?.showPreview50(p.roomId, p.host)
                    }
                }
            }
        }
        // Detección 100% automática de rol desde pantalla (sin selección manual)
        mainRole = "Auto"
        secondaryRole = "Auto"
        autofillRole = "Auto"
        isPremium = intent.getBooleanExtra("isPremium", false)
        planTier = intent.getStringExtra("planTier") ?: "plus"
        otpChampions = intent.getStringExtra("otpChampions") ?: ""
        activeCreatorId = intent.getStringExtra("activeCreatorId")
        val incomingGameMode = intent.getStringExtra("gameMode")
        if (!incomingGameMode.isNullOrBlank()) {
            gameMode = incomingGameMode.lowercase()
            getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE).edit().putString("game_mode", gameMode).apply()
        } else {
            gameMode = getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE).getString("game_mode", "wild_rift") ?: "wild_rift"
        }
        val incomingLang = intent.getStringExtra("language")
        if (!incomingLang.isNullOrBlank()) {
            language = incomingLang.lowercase().take(2)
            getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE).edit().putString("language", language).apply()
        } else {
            language = getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE).getString("language", "es") ?: "es"
        }
        modelTier = "local"
        getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE).edit().putString("model_tier", "local").apply()

        updateForegroundNotification()

        if (!Settings.canDrawOverlays(this)) {
            notifyCaptureError("Overlay permission is required to show the capture bubble.")
            stopSelf()
            return START_NOT_STICKY
        }

        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager

        Handler(Looper.getMainLooper()).postDelayed({
            try {
                mediaProjection = mpm.getMediaProjection(code, data)
                if (mediaProjection == null) {
                    notifyCaptureError("MediaProjection is null.")
                    stopSelf()
                    return@postDelayed
                }

                mediaProjection?.registerCallback(object : MediaProjection.Callback() {
                    override fun onStop() {
                        super.onStop()
                        stopSelf()
                    }
                }, null)

                setupVirtualDisplay()
                showFloatingBubble()
                if (getCurrentModelTier() == "local") {
                    LocalLlmEngine.warmupAsync(applicationContext)
                }
            } catch (e: Throwable) {
                notifyCaptureError("Failed to start capture: ${e.message}")
                stopSelf()
            }
        }, 200)

        return START_NOT_STICKY
    }

    private fun summonBubbleFromNotification() {
        hideSpeakerCornerBadge()
        if (!::floatingView.isInitialized) {
            showFloatingBubble()
            return
        }
        floatingView.visibility = View.VISIBLE
        val expandedContainer = floatingView.findViewById<LinearLayout>(R.id.expandedContainer)
        val btnCollapsedBubble = floatingView.findViewById<ImageButton>(R.id.btnCollapsedBubble)
        btnCollapsedBubble?.visibility = View.GONE
        expandedContainer?.visibility = View.VISIBLE
        if (voiceCardsOverlay?.hasAnyCards() == true) {
            voiceCardsOverlay?.setVisible(true)
        }
        if (!VoiceCallManager.isConnected) {
            resetDraftMemoryAndUI(showToastMsg = false)
        }
        updateForegroundNotification()
    }

    /**
     * Punto 1.2 Nota: Al llevar la burbuja al círculo con la (X), el sistema retira la burbuja
     * y borra todos los datos que dejó la imagen de la primera consulta para que no alucine
     * y esté 100% fresco para otra partida.
     */
    private fun resetDraftMemoryAndUI(showToastMsg: Boolean = true) {
        analysisRequestSeq.incrementAndGet()
        isAnalyzingDraft = false
        stopTts()
        enableOverlayKeyboardFocus(false)
        lastCapturedBase64 = null
        lastDraftContext = null
        lastRecommendationText = null
        seenChampionsInDraft.clear()
        hasCapturedInCurrentMatch = false
        lockedMatchRole = null
        lastVisionResult = null
        currentVisualLoadout = null
        lastBuildStateKey = null
        currentStrategyText = null
        isStrategyLoading = false
        lastCaptureTimestampMs = 0L

        if (::floatingView.isInitialized) {
            floatingView.findViewById<ImageButton>(R.id.btnCaptureGeneral)?.visibility = View.VISIBLE
            floatingView.findViewById<ImageButton>(R.id.btnRefreshDraft)?.visibility = View.GONE
            floatingView.findViewById<ImageButton>(R.id.btnTtsPlayPause)?.visibility = View.GONE
            floatingView.findViewById<ImageButton>(R.id.btnQuickChatBubble)?.visibility = View.GONE
            floatingView.findViewById<FrameLayout>(R.id.messageContainer)?.visibility = View.GONE
            floatingView.findViewById<EditText>(R.id.chatInputEditText)?.setText("")
            floatingView.findViewById<TextView>(R.id.resultTextView)?.text = ""
        }

        if (showToastMsg) {
            showToast(overlayTr("memory_cleared"))
        }
    }

    /**
     * Obtiene las dimensiones físicas reales de la pantalla (incluyendo notch/cutout y barras
     * ocultas en modo juego), evitando desfases en Xiaomi/Samsung/Motorola donde
     * Service.resources.displayMetrics queda congelado o recortado al rotar a horizontal.
     */
    private fun getRealDisplayDimensions(): Triple<Int, Int, Int> {
        val density = resources.displayMetrics.densityDpi
        return try {
            val wm = getSystemService(WINDOW_SERVICE) as? WindowManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && wm != null) {
                val bounds = wm.maximumWindowMetrics.bounds
                val w = bounds.width()
                val h = bounds.height()
                if (w > 0 && h > 0) return Triple(w, h, density)
            }
            if (wm != null) {
                val dm = android.util.DisplayMetrics()
                @Suppress("DEPRECATION")
                wm.defaultDisplay?.getRealMetrics(dm)
                if (dm.widthPixels > 0 && dm.heightPixels > 0) {
                    return Triple(dm.widthPixels, dm.heightPixels, dm.densityDpi.takeIf { it > 0 } ?: density)
                }
            }
            Triple(resources.displayMetrics.widthPixels, resources.displayMetrics.heightPixels, density)
        } catch (_: Throwable) {
            Triple(resources.displayMetrics.widthPixels, resources.displayMetrics.heightPixels, density)
        }
    }

    private fun setupVirtualDisplay() {
        try {
            val (width, height, density) = getRealDisplayDimensions()
            captureWidth = width
            captureHeight = height

            imageReader = ImageReader.newInstance(width, height, PixelFormat.RGBA_8888, 2)
            virtualDisplay = mediaProjection?.createVirtualDisplay(
                "DraftingCapture",
                width, height, density,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                imageReader?.surface, null, null
            )

            if (virtualDisplay == null) {
                notifyCaptureError("Unable to create virtual display.")
                stopSelf()
            }
        } catch (e: Throwable) {
            notifyCaptureError("Virtual display error: ${e.message}")
            stopSelf()
        }
    }

    /**
     * Si el servicio se inició en vertical (Drafting) y el usuario rotó a horizontal (Wild Rift),
     * redimensiona el VirtualDisplay y el ImageReader al tamaño real actual para evitar barras negras
     * (letterboxing) que desplazan todas las coordenadas de bans y picks.
     */
    private fun syncVirtualDisplayOrientationIfNeeded(): Boolean {
        val vd = virtualDisplay ?: return false
        val (newW, newH, density) = getRealDisplayDimensions()
        if (newW <= 0 || newH <= 0 || (newW == captureWidth && newH == captureHeight)) {
            return false
        }
        return try {
            val newReader = ImageReader.newInstance(newW, newH, PixelFormat.RGBA_8888, 2)
            vd.resize(newW, newH, density)
            vd.surface = newReader.surface
            val oldReader = imageReader
            imageReader = newReader
            captureWidth = newW
            captureHeight = newH
            try {
                oldReader?.close()
            } catch (_: Exception) {}
            android.util.Log.i("CaptureService", "VirtualDisplay actualizado a orientación real: ${newW}x${newH}")
            true
        } catch (e: Throwable) {
            android.util.Log.w("CaptureService", "No se pudo redimensionar VirtualDisplay: ${e.message}")
            false
        }
    }

    override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {
        super.onConfigurationChanged(newConfig)
        syncVirtualDisplayOrientationIfNeeded()
    }

    /**
     * Recorta automáticamente bordes negros de letterboxing (arriba/abajo o izquierda/derecha)
     * cuando una captura viene de rotación o galería, garantizando coordenadas exactas de Wild Rift.
     */
    private fun trimLetterboxBars(src: Bitmap): Bitmap {
        val w = src.width
        val h = src.height
        if (w < 200 || h < 200) return src

        fun isRowBlack(y: Int): Boolean {
            var x = w / 8
            val endX = (w * 7) / 8
            val step = (w / 32).coerceAtLeast(4)
            while (x < endX) {
                val c = src.getPixel(x, y)
                if (Color.red(c) > 14 || Color.green(c) > 14 || Color.blue(c) > 14) return false
                x += step
            }
            return true
        }

        fun isColBlack(x: Int, topY: Int, botY: Int): Boolean {
            var y = topY + (botY - topY) / 8
            val endY = botY - (botY - topY) / 8
            val step = ((botY - topY) / 32).coerceAtLeast(4)
            while (y < endY) {
                val c = src.getPixel(x, y)
                if (Color.red(c) > 14 || Color.green(c) > 14 || Color.blue(c) > 14) return false
                y += step
            }
            return true
        }

        var top = 0
        while (top < h / 2 && isRowBlack(top)) top += 2
        var bottom = h - 1
        while (bottom > top + h / 4 && isRowBlack(bottom)) bottom -= 2

        var left = 0
        while (left < w / 3 && isColBlack(left, top, bottom)) left += 2
        var right = w - 1
        while (right > left + w / 3 && isColBlack(right, top, bottom)) right -= 2

        val newW = (right - left + 1).coerceAtLeast(1)
        val newH = (bottom - top + 1).coerceAtLeast(1)
        val trimmedEnough = (w - newW) > 16 || (h - newH) > 16
        if (!trimmedEnough || newW < 200 || newH < 120) return src

        return try {
            val out = Bitmap.createBitmap(src, left, top, newW, newH)
            android.util.Log.i("CaptureService", "Letterbox recortado: ${w}x${h} -> ${newW}x${newH}")
            out
        } catch (_: Exception) {
            src
        }
    }

    /**
     * Crea el círculo inferior con la (X) estilo Messenger / Shazam (Punto 1.1)
     */
    private fun setupDismissTargetOverlay(layoutFlag: Int) {
        if (dismissOverlayView != null) {
            try {
                windowManager.removeView(dismissOverlayView)
            } catch (_: Exception) {}
            dismissOverlayView = null
        }

        val container = FrameLayout(this).apply {
            visibility = View.GONE
        }

        val circleSize = dpToPx(64)
        val circleBg = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(Color.parseColor("#D91E293B"))
            setStroke(dpToPx(2), Color.parseColor("#EF4444"))
        }

        val xCircle = TextView(this).apply {
            text = "✕"
            setTextColor(Color.parseColor("#EF4444"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 24f)
            gravity = Gravity.CENTER
            background = circleBg
            elevation = dpToPx(10).toFloat()
        }

        val lp = FrameLayout.LayoutParams(circleSize, circleSize).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            bottomMargin = dpToPx(38)
        }
        container.addView(xCircle, lp)

        val dismissParams = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            dpToPx(140),
            layoutFlag,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
        }

        try {
            windowManager.addView(container, dismissParams)
            dismissOverlayView = container
            dismissCircleView = xCircle
        } catch (_: Exception) {}
    }

    private fun updateDismissCircleHighlight(isHovering: Boolean) {
        val circle = dismissCircleView ?: return
        val bg = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            if (isHovering) {
                setColor(Color.parseColor("#EF4444"))
                setStroke(dpToPx(3), Color.parseColor("#FFFFFF"))
            } else {
                setColor(Color.parseColor("#D91E293B"))
                setStroke(dpToPx(2), Color.parseColor("#EF4444"))
            }
        }
        circle.background = bg
        circle.setTextColor(if (isHovering) Color.WHITE else Color.parseColor("#EF4444"))
        circle.scaleX = if (isHovering) 1.18f else 1.0f
        circle.scaleY = if (isHovering) 1.18f else 1.0f
    }

    private fun isInsideDismissCircle(rawX: Float, rawY: Float): Boolean {
        val metrics = resources.displayMetrics
        val centerX = metrics.widthPixels / 2f
        val centerY = metrics.heightPixels - dpToPx(64).toFloat()
        val distance = hypot((rawX - centerX).toDouble(), (rawY - centerY).toDouble())
        return distance <= dpToPx(48)
    }

    private fun enableOverlayKeyboardFocus(focusable: Boolean) {
        val params = overlayParams ?: return
        if (!::floatingView.isInitialized || !floatingView.isAttachedToWindow) return

        val newFlags = if (focusable) {
            params.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE.inv()
        } else {
            params.flags or WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
        }

        if (params.flags != newFlags) {
            params.flags = newFlags
            try {
                windowManager.updateViewLayout(floatingView, params)
            } catch (_: Exception) {}
        }

        if (!focusable) {
            val chatInput = floatingView.findViewById<EditText>(R.id.chatInputEditText)
            val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            if (chatInput != null) {
                imm?.hideSoftInputFromWindow(chatInput.windowToken, 0)
                chatInput.clearFocus()
            }
        }
    }

    private fun showFloatingBubble() {
        if (!Settings.canDrawOverlays(this)) {
            notifyCaptureError("Overlay permission is missing.")
            stopSelf()
            return
        }

        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager

        if (::floatingView.isInitialized) {
            try {
                windowManager.removeView(floatingView)
            } catch (_: Exception) {}
        }

        val layoutFlag: Int = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        setupDismissTargetOverlay(layoutFlag)

        voiceCardsOverlay?.clearAll()
        voiceCardsOverlay = VoiceCardsOverlayController(
            context = this,
            windowManager = windowManager,
            onAcceptClicked = { roomId, peer -> submitVoicePairDecision(roomId, peer, "accept") },
            onRejectClicked = { roomId, peer -> submitVoicePairDecision(roomId, peer, "reject") },
            onDisconnectPeerClicked = { _, peer ->
                if (peer.userId.isNotBlank()) {
                    VoiceCallManager.disconnectPeerLocally(peer.userId)
                }
            },
            onToggleMuteClicked = { VoiceCallManager.toggleMute() },
            onHideCardsClicked = {
                if (::floatingView.isInitialized) {
                    floatingView.visibility = View.GONE
                    floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer)?.visibility = View.GONE
                }
                hideSpeakerCornerBadge()
                updateForegroundNotification()
                Toast.makeText(
                    applicationContext,
                    "🎙️ Controles en la barra de notificaciones. Tu llamada sigue activa.",
                    Toast.LENGTH_SHORT
                ).show()
            },
            onHangupAllClicked = {
                VoiceCallManager.disconnect(reason = "normal", targetUserId = null)
                voiceCardsOverlay?.clearAll()
                hideSpeakerCornerBadge()
            }
        )

        val inflater = getSystemService(Context.LAYOUT_INFLATER_SERVICE) as LayoutInflater
        floatingView = inflater.inflate(R.layout.layout_overlay, null)

        val expandedContainer = floatingView.findViewById<LinearLayout>(R.id.expandedContainer)
        val btnCollapsedBubble = floatingView.findViewById<ImageButton>(R.id.btnCollapsedBubble)
        val btnCaptureGeneral = floatingView.findViewById<ImageButton>(R.id.btnCaptureGeneral)
        val btnBuildStrategist = floatingView.findViewById<ImageButton>(R.id.btnBuildStrategist)
        val btnVoiceCall = floatingView.findViewById<ImageButton>(R.id.btnVoiceCall)
        val voiceCardContainer = floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer)
        val btnVoiceReject = floatingView.findViewById<Button>(R.id.btnVoiceReject)
        val btnVoiceAccept = floatingView.findViewById<Button>(R.id.btnVoiceAccept)
        val btnVoiceMute = floatingView.findViewById<Button>(R.id.btnVoiceMute)
        val btnVoiceHangup = floatingView.findViewById<Button>(R.id.btnVoiceHangup)
        val btnRefreshDraft = floatingView.findViewById<ImageButton>(R.id.btnRefreshDraft)
        val btnTtsPlayPause = floatingView.findViewById<ImageButton>(R.id.btnTtsPlayPause)
        val btnHeaderTts = floatingView.findViewById<ImageButton>(R.id.btnHeaderTts)
        val btnQuickChatBubble = floatingView.findViewById<ImageButton>(R.id.btnQuickChatBubble)
        val btnCloseMessage = floatingView.findViewById<ImageButton>(R.id.btnCloseMessage)
        val btnCopyMessage = floatingView.findViewById<ImageButton>(R.id.btnCopyMessage)
        val btnCollapseChatBar = floatingView.findViewById<ImageButton>(R.id.btnCollapseChatBar)
        val chatInputEditText = floatingView.findViewById<EditText>(R.id.chatInputEditText)
        val btnSendChat = floatingView.findViewById<ImageButton>(R.id.btnSendChat)

        btnTtsPlayPause?.setOnClickListener {
            toggleTts()
        }

        btnHeaderTts?.setOnClickListener {
            toggleTts()
        }

        // Botón 1: Pintar Tiers (S+ a D) directamente en la esquina de cada campeón disponible en Wild Rift
        btnCaptureGeneral?.setOnClickListener {
            if (isAnalyzingDraft) {
                showToast(overlayTr("analyzing_toast"))
                return@setOnClickListener
            }
            stopTts()
            enableOverlayKeyboardFocus(false)
            seenChampionsInDraft.clear()
            captureScreenAndSend("tier_list", 0)
        }

        // Botón 2: Mostrar Runas + Objetos visuales y cargar Estrategia en paralelo
        btnBuildStrategist?.setOnClickListener {
            if (isAnalyzingDraft) {
                showToast(overlayTr("analyzing_toast"))
                return@setOnClickListener
            }
            stopTts()
            enableOverlayKeyboardFocus(false)
            captureScreenAndSend("build_strategist", 0)
        }

        // Botón Independiente de Activar Llamada de Voz (Escanea Draft JSON exacto + Tarjeta Rechazar/Conectar)
        btnVoiceCall?.setOnClickListener {
            enableOverlayKeyboardFocus(false)
            if (VoiceCallManager.isConnected) {
                if (voiceCardsOverlay?.hasAnyCards() == true) {
                    val currentlyVisible = voiceCardsOverlay?.isVisible() == true
                    voiceCardsOverlay?.setVisible(!currentlyVisible)
                } else {
                    val card = floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer)
                    if (card?.visibility == View.VISIBLE) {
                        card.visibility = View.GONE
                    } else {
                        showActiveVoiceCallCard()
                    }
                }
            } else {
                captureScreenForVoiceCall(0)
            }
        }

        btnVoiceReject?.setOnClickListener {
            floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer)?.visibility = View.GONE
            pendingVoiceCardPeer = null
            pendingVoiceCardSync = null
            syncedVoicePeers.clear()
            VoiceCallManager.clearPending()
            Toast.makeText(applicationContext, "Llamada rechazada", Toast.LENGTH_SHORT).show()
        }

        btnVoiceAccept?.setOnClickListener {
            acceptPendingVoiceCall()
        }

        btnVoiceMute?.setOnClickListener {
            val muted = VoiceCallManager.toggleMute()
            btnVoiceMute.text = if (muted) "Activar Mic" else "Silenciar"
            Toast.makeText(
                applicationContext,
                if (muted) "🎙️ Micrófono silenciado" else "🎙️ Micrófono activo",
                Toast.LENGTH_SHORT
            ).show()
        }

        btnVoiceHangup?.setOnClickListener {
            VoiceCallManager.disconnect(reason = "normal", targetUserId = null)
            floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer)?.visibility = View.GONE
            voiceCardsOverlay?.clearAll()
            hideSpeakerCornerBadge()
            pendingVoiceCardPeer = null
            pendingVoiceCardSync = null
            syncedVoicePeers.clear()
            updateForegroundNotification()
            Toast.makeText(applicationContext, "Llamada finalizada", Toast.LENGTH_SHORT).show()
        }

        // Botón de Reconsultar (Punto 1.2 y 1.6): NO toma otra captura, usa los datos que dejó la primera imagen
        btnRefreshDraft?.setOnClickListener {
            if (isAnalyzingDraft) {
                showToast(overlayTr("reconsulting"))
                return@setOnClickListener
            }
            stopTts()
            enableOverlayKeyboardFocus(false)
            if (!lastDraftContext.isNullOrBlank()) {
                Handler(Looper.getMainLooper()).post {
                    refreshOverlayTexts()
                    floatingView.findViewById<TextView>(R.id.loadingTextView)?.text = overlayTr("reconsulting")
                    adjustMessageContainerPosition()
                    floatingView.findViewById<FrameLayout>(R.id.messageContainer)?.visibility = View.VISIBLE
                    floatingView.findViewById<LinearLayout>(R.id.loadingLayout)?.visibility = View.VISIBLE
                    floatingView.findViewById<ScrollView>(R.id.resultScrollView)?.visibility = View.GONE
                }
                sendReconsultToBackend(lastDraftContext!!, seenChampionsInDraft.joinToString(", "))
            } else if (lastCapturedBase64 != null) {
                Handler(Looper.getMainLooper()).post {
                    refreshOverlayTexts()
                    floatingView.findViewById<TextView>(R.id.loadingTextView)?.text = overlayTr("reconsulting")
                    adjustMessageContainerPosition()
                    floatingView.findViewById<FrameLayout>(R.id.messageContainer)?.visibility = View.VISIBLE
                    floatingView.findViewById<LinearLayout>(R.id.loadingLayout)?.visibility = View.VISIBLE
                    floatingView.findViewById<ScrollView>(R.id.resultScrollView)?.visibility = View.GONE
                }
                sendToBackend(lastCapturedBase64!!, "draft", seenChampionsInDraft.joinToString(", "))
            } else {
                seenChampionsInDraft.clear()
                captureScreenAndSend("draft", 0)
            }
        }

        btnCollapsedBubble?.setOnClickListener {
            btnCollapsedBubble.visibility = View.GONE
            expandedContainer?.visibility = View.VISIBLE
        }

        // Convertir el panel/chat en un botón pequeño para que no estorbe en la pantalla (Punto 1.8)
        btnCloseMessage?.setOnClickListener {
            enableOverlayKeyboardFocus(false)
            floatingView.findViewById<FrameLayout>(R.id.messageContainer)?.visibility = View.GONE
            btnQuickChatBubble?.visibility = View.VISIBLE
        }

        btnQuickChatBubble?.setOnClickListener {
            val msgContainer = floatingView.findViewById<FrameLayout>(R.id.messageContainer)
            if (msgContainer?.visibility == View.VISIBLE) {
                enableOverlayKeyboardFocus(false)
                msgContainer.visibility = View.GONE
            } else {
                adjustMessageContainerPosition()
                msgContainer?.visibility = View.VISIBLE
            }
        }

        btnCollapseChatBar?.setOnClickListener {
            val input = floatingView.findViewById<EditText>(R.id.chatInputEditText)
            val sendBtn = floatingView.findViewById<ImageButton>(R.id.btnSendChat)
            if (input?.visibility == View.VISIBLE) {
                enableOverlayKeyboardFocus(false)
                input.visibility = View.GONE
                sendBtn?.visibility = View.GONE
            } else {
                input?.visibility = View.VISIBLE
                sendBtn?.visibility = View.VISIBLE
            }
        }

        // Chatbot en Tiempo Real (Punto 1.8)
        chatInputEditText?.setOnTouchListener { v, event ->
            if (event.action == MotionEvent.ACTION_DOWN) {
                enableOverlayKeyboardFocus(true)
                v.requestFocus()
                Handler(Looper.getMainLooper()).postDelayed({
                    val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
                    imm?.showSoftInput(v, InputMethodManager.SHOW_IMPLICIT)
                }, 80)
            }
            false
        }

        chatInputEditText?.setOnEditorActionListener { _, actionId, event ->
            if (actionId == EditorInfo.IME_ACTION_SEND ||
                (event != null && event.keyCode == KeyEvent.KEYCODE_ENTER && event.action == KeyEvent.ACTION_DOWN)
            ) {
                submitChatQuestion()
                true
            } else {
                false
            }
        }

        btnSendChat?.setOnClickListener {
            submitChatQuestion()
        }

        btnCopyMessage?.setOnClickListener {
            val resultTextView = floatingView.findViewById<TextView>(R.id.resultTextView)
            val textToCopy = resultTextView?.text?.toString()?.trim() ?: ""
            if (textToCopy.isNotEmpty()) {
                val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                val clip = ClipData.newPlainText("Drafting", textToCopy)
                clipboard.setPrimaryClip(clip)
                Toast.makeText(applicationContext, overlayTr("copied"), Toast.LENGTH_SHORT).show()
            }
        }

        val messageContainer = floatingView.findViewById<FrameLayout>(R.id.messageContainer)
        val btnToggleOpacity = floatingView.findViewById<ImageButton>(R.id.btnToggleOpacity)
        val btnToggleSize = floatingView.findViewById<ImageButton>(R.id.btnToggleSize)
        val btnResizeCorner = floatingView.findViewById<ImageView>(R.id.btnResizeCorner)
        val prefs = getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE)

        // 1. Restaurar Opacidad guardada
        var isLowOpacity = prefs.getBoolean("overlay_low_opacity", false)
        messageContainer?.alpha = if (isLowOpacity) 0.65f else 0.94f

        btnToggleOpacity?.setOnClickListener {
            isLowOpacity = !isLowOpacity
            messageContainer?.alpha = if (isLowOpacity) 0.65f else 0.94f
            prefs.edit().putBoolean("overlay_low_opacity", isLowOpacity).apply()
            showToast(if (isLowOpacity) overlayTr("view_translucent") else overlayTr("view_solid"))
        }

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            layoutFlag,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT
        )
        overlayParams = params

        params.gravity = Gravity.TOP or Gravity.START
        params.x = prefs.getInt("overlay_pos_x", 0)
        params.y = prefs.getInt("overlay_pos_y", 100)

        // 2. Restaurar y controlar Tamaño
        fun applyContainerSize(widthPx: Int, heightPx: Int) {
            if (messageContainer == null) return
            val lp = messageContainer.layoutParams
            lp.width = widthPx
            lp.height = heightPx
            messageContainer.layoutParams = lp
            try {
                if (floatingView.isAttachedToWindow) {
                    windowManager.updateViewLayout(floatingView, params)
                }
            } catch (_: Exception) {}
        }

        var sizeIndex = prefs.getInt("overlay_size_index", 1)
        val savedCustomWidth = prefs.getInt("overlay_custom_width", 0)
        val savedCustomHeight = prefs.getInt("overlay_custom_height", 0)

        if (savedCustomWidth > 0 && savedCustomHeight > 0) {
            applyContainerSize(savedCustomWidth, savedCustomHeight)
        } else {
            val (wDp, hDp) = when (sizeIndex) {
                0 -> Pair(290, 210)
                2 -> Pair(420, 320)
                else -> Pair(340, 260)
            }
            applyContainerSize(dpToPx(wDp), dpToPx(hDp))
        }

        btnToggleSize?.setOnClickListener {
            sizeIndex = (sizeIndex + 1) % 3
            prefs.edit().putInt("overlay_size_index", sizeIndex)
                .remove("overlay_custom_width")
                .remove("overlay_custom_height").apply()
            val (wDp, hDp, label) = when (sizeIndex) {
                0 -> Triple(290, 210, overlayTr("size_compact"))
                2 -> Triple(420, 320, overlayTr("size_wide"))
                else -> Triple(340, 260, overlayTr("size_standard"))
            }
            applyContainerSize(dpToPx(wDp), dpToPx(hDp))
            showToast(label)
        }

        // 3. Redimensionar libremente arrastrando desde la esquina
        btnResizeCorner?.setOnTouchListener(object : View.OnTouchListener {
            private var initW: Int = 0
            private var initH: Int = 0
            private var touchX: Float = 0f
            private var touchY: Float = 0f

            override fun onTouch(v: View, event: MotionEvent): Boolean {
                if (messageContainer == null) return false
                when (event.action) {
                    MotionEvent.ACTION_DOWN -> {
                        initW = messageContainer.width
                        initH = messageContainer.height
                        touchX = event.rawX
                        touchY = event.rawY
                        return true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = (event.rawX - touchX).toInt()
                        val dy = (event.rawY - touchY).toInt()
                        val minW = dpToPx(260)
                        val minH = dpToPx(180)
                        val maxW = dpToPx(550)
                        val maxH = dpToPx(420)

                        val newW = (initW + dx).coerceIn(minW, maxW)
                        val newH = (initH + dy).coerceIn(minH, maxH)

                        applyContainerSize(newW, newH)
                        return true
                    }
                    MotionEvent.ACTION_UP -> {
                        prefs.edit().putInt("overlay_custom_width", messageContainer.width)
                            .putInt("overlay_custom_height", messageContainer.height).apply()
                        return true
                    }
                }
                return false
            }
        })

        refreshOverlayTexts()

        // Hacer arrastrable los botones de control y el encabezado (NO todo voiceCardContainer para no interferir con Conectar/Rechazar)
        if (btnCaptureGeneral != null) setupDragWithDismiss(btnCaptureGeneral, params)
        if (btnBuildStrategist != null) setupDragWithDismiss(btnBuildStrategist, params)
        if (btnVoiceCall != null) setupDragWithDismiss(btnVoiceCall, params)
        floatingView.findViewById<TextView>(R.id.voiceCardBadge)?.let { setupDragWithDismiss(it, params) }
        if (btnRefreshDraft != null) setupDragWithDismiss(btnRefreshDraft, params)
        if (btnCollapsedBubble != null) setupDragWithDismiss(btnCollapsedBubble, params)
        floatingView.findViewById<TextView>(R.id.messageTitle)?.let { setupDragWithDismiss(it, params) }

        adjustMessageContainerPosition()

        try {
            windowManager.addView(floatingView, params)
        } catch (e: Exception) {
            notifyCaptureError("Overlay view could not be displayed: ${e.message}")
            stopSelf()
        }
    }

    private fun dpToPx(dp: Int): Int {
        return (dp * resources.displayMetrics.density).toInt()
    }

    /**
     * Punto 1.1 y 1.2 Nota: Al arrastrar la burbuja muestra el círculo inferior con una (X).
     * Al soltarla dentro del círculo, retira la burbuja de la pantalla y borra todos los datos
     * de la primera consulta para que no alucine en la siguiente partida.
     */
    private fun setupDragWithDismiss(view: View, params: WindowManager.LayoutParams) {
        view.setOnTouchListener(object : View.OnTouchListener {
            private var initialX: Int = 0
            private var initialY: Int = 0
            private var initialTouchX: Float = 0f
            private var initialTouchY: Float = 0f
            private var isDragging = false
            private val CLICK_DRAG_TOLERANCE = dpToPx(14).toFloat()

            override fun onTouch(v: View, event: MotionEvent): Boolean {
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        initialX = params.x
                        initialY = params.y
                        initialTouchX = event.rawX
                        initialTouchY = event.rawY
                        isDragging = false
                        return true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = event.rawX - initialTouchX
                        val dy = event.rawY - initialTouchY
                        if (!isDragging && (abs(dx) > CLICK_DRAG_TOLERANCE || abs(dy) > CLICK_DRAG_TOLERANCE)) {
                            isDragging = true
                            dismissOverlayView?.visibility = View.VISIBLE
                        }
                        if (isDragging) {
                            val metrics = resources.displayMetrics
                            val maxX = (metrics.widthPixels - dpToPx(56)).coerceAtLeast(0)
                            val maxY = (metrics.heightPixels - dpToPx(56)).coerceAtLeast(0)
                            params.x = (initialX + dx.toInt()).coerceIn(0, maxX)
                            params.y = (initialY + dy.toInt()).coerceIn(0, maxY)
                            try {
                                windowManager.updateViewLayout(floatingView, params)
                            } catch (_: Exception) {}
                            updateDismissCircleHighlight(isInsideDismissCircle(event.rawX, event.rawY))
                        }
                        return true
                    }
                    MotionEvent.ACTION_CANCEL -> {
                        dismissOverlayView?.visibility = View.GONE
                        updateDismissCircleHighlight(false)
                        isDragging = false
                        return true
                    }
                    MotionEvent.ACTION_UP -> {
                        dismissOverlayView?.visibility = View.GONE
                        updateDismissCircleHighlight(false)

                        val dx = event.rawX - initialTouchX
                        val dy = event.rawY - initialTouchY
                        if (!isDragging && abs(dx) < CLICK_DRAG_TOLERANCE && abs(dy) < CLICK_DRAG_TOLERANCE) {
                            v.performClick()
                        } else if (isDragging && isInsideDismissCircle(event.rawX, event.rawY)) {
                            // Estilo Shazam / WhatsApp: jamás cortar el servicio ni la llamada.
                            // Solo retirar todos los botones y tarjetas de la pantalla y pasar el control a la notificación superior.
                            captureAttemptSeq.incrementAndGet()
                            stopCaptureWaitAnimation()
                            stopAutoPickWatcher()
                            tierGridOverlay?.clear()
                            floatingView.visibility = View.GONE
                            floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer)?.visibility = View.GONE
                            voiceCardsOverlay?.setVisible(false)
                            hideSpeakerCornerBadge()
                            if (VoiceCallManager.isConnected) {
                                updateForegroundNotification()
                                Toast.makeText(
                                    applicationContext,
                                    "🎙️ Botones ocultos. Tu llamada sigue activa en la notificación superior.",
                                    Toast.LENGTH_SHORT
                                ).show()
                            } else {
                                resetDraftMemoryAndUI(showToastMsg = false)
                                updateForegroundNotification()
                                Toast.makeText(
                                    applicationContext,
                                    "Botones ocultos. Toca la notificación de Drafting arriba para volver a mostrarlos.",
                                    Toast.LENGTH_SHORT
                                ).show()
                            }
                        } else if (isDragging) {
                            getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE).edit()
                                .putInt("overlay_pos_x", params.x)
                                .putInt("overlay_pos_y", params.y).apply()
                            adjustMessageContainerPosition()
                        }
                        isDragging = false
                        return true
                    }
                }
                return false
            }
        })
    }

    /**
     * Validador local del Asistente Puente (Punto 1.8):
     * - Prohibido enviar links
     * - Máximo 50 palabras
     * - Prohibido palabras groseras o mensajes de solo iniciales como SPCRF
     */
    private fun validateChatInputLocally(rawText: String): String? {
        val text = rawText.trim()
        if (urlRegex.containsMatchIn(text)) {
            return overlayTr("guard_links")
        }
        val words = text.split(Regex("""\s+""")).filter { it.isNotEmpty() }
        if (words.size > 50) {
            return overlayTr("guard_words")
        }

        // Revisar palabras ofensivas o siglas sin vocales como SPCRF
        val normalized = text.lowercase()
            .replace("0", "o").replace("1", "i").replace("3", "e")
            .replace("4", "a").replace("@", "a").replace("$", "s")
        val cleanTokens = normalized.split(Regex("""[^a-záéíóúüñç]+""")).filter { it.isNotEmpty() }

        for (token in cleanTokens) {
            if (offensiveWords.contains(token)) {
                return overlayTr("guard_offensive")
            }
            if (token.length >= 2 && !allowedShortGamingTerms.contains(token)) {
                val hasVowel = token.any { it in "aeiouyáéíóúäëïöü" }
                if (!hasVowel) {
                    return overlayTr("guard_offensive")
                }
            }
        }
        return null
    }

    private fun submitChatQuestion() {
        if (!::floatingView.isInitialized) return
        val inputView = floatingView.findViewById<EditText>(R.id.chatInputEditText) ?: return
        val message = inputView.text?.toString()?.trim() ?: ""
        if (message.isEmpty()) return

        stopTts()
        enableOverlayKeyboardFocus(false)

        // Puente guardián local (ahorra llamada de red y tokens si hay insulto, SPCRF, link o > 50 palabras)
        val guardError = validateChatInputLocally(message)
        if (guardError != null) {
            inputView.setText("")
            showResultOnUI(guardError, autoSpeak = true)
            return
        }

        inputView.setText("")
        Handler(Looper.getMainLooper()).post {
            refreshOverlayTexts()
            floatingView.findViewById<TextView>(R.id.loadingTextView)?.text = overlayTr("chatting")
            adjustMessageContainerPosition()
            floatingView.findViewById<FrameLayout>(R.id.messageContainer)?.visibility = View.VISIBLE
            floatingView.findViewById<LinearLayout>(R.id.loadingLayout)?.visibility = View.VISIBLE
            floatingView.findViewById<ScrollView>(R.id.resultScrollView)?.visibility = View.GONE
        }

        sendChatToBackend(message, lastDraftContext ?: "")
    }

    private fun startCaptureWaitAnimation(queryType: String) {
        Handler(Looper.getMainLooper()).post {
            if (!::floatingView.isInitialized) return@post
            val targetId = when (queryType) {
                "tier_list" -> R.id.btnCaptureGeneral
                "build_strategist" -> R.id.btnBuildStrategist
                else -> R.id.btnCaptureGeneral
            }
            val target = floatingView.findViewById<View>(targetId) ?: return@post
            if (captureWaitAnimator?.isRunning == true && captureWaitAnimatedView === target) {
                return@post
            }
            stopCaptureWaitAnimationImmediate()
            captureWaitAnimatedView = target
            val alphaAnim = ObjectAnimator.ofFloat(target, View.ALPHA, 1f, 0.45f).apply {
                duration = 320L
                repeatMode = ValueAnimator.REVERSE
                repeatCount = ValueAnimator.INFINITE
            }
            val scaleXAnim = ObjectAnimator.ofFloat(target, View.SCALE_X, 1f, 0.90f).apply {
                duration = 320L
                repeatMode = ValueAnimator.REVERSE
                repeatCount = ValueAnimator.INFINITE
            }
            val scaleYAnim = ObjectAnimator.ofFloat(target, View.SCALE_Y, 1f, 0.90f).apply {
                duration = 320L
                repeatMode = ValueAnimator.REVERSE
                repeatCount = ValueAnimator.INFINITE
            }
            captureWaitAnimator = AnimatorSet().apply {
                playTogether(alphaAnim, scaleXAnim, scaleYAnim)
                start()
            }
        }
    }

    private fun stopCaptureWaitAnimationImmediate() {
        try {
            captureWaitAnimator?.cancel()
        } catch (_: Exception) {}
        captureWaitAnimator = null
        captureWaitAnimatedView?.let { v ->
            v.alpha = 1f
            v.scaleX = 1f
            v.scaleY = 1f
        }
        captureWaitAnimatedView = null
        if (::floatingView.isInitialized) {
            listOf(R.id.btnCaptureGeneral, R.id.btnBuildStrategist).forEach { id ->
                floatingView.findViewById<View>(id)?.let { v ->
                    v.alpha = 1f
                    v.scaleX = 1f
                    v.scaleY = 1f
                }
            }
        }
    }

    private fun stopCaptureWaitAnimation() {
        Handler(Looper.getMainLooper()).post {
            stopCaptureWaitAnimationImmediate()
        }
    }

    private fun rebindVirtualDisplaySurface() {
        val vd = virtualDisplay ?: return
        val (w, h, density) = getRealDisplayDimensions()
        if (w <= 0 || h <= 0) return
        try {
            val newReader = ImageReader.newInstance(w, h, PixelFormat.RGBA_8888, 2)
            val oldReader = imageReader
            vd.resize(w, h, density)
            vd.surface = newReader.surface
            imageReader = newReader
            captureWidth = w
            captureHeight = h
            try {
                oldReader?.close()
            } catch (_: Exception) {}
        } catch (_: Exception) {}
    }

    private fun captureScreenAndSend(
        queryType: String,
        retryCount: Int = 0,
        panelCleared: Boolean = false,
        sessionSeq: Long = -1L,
        orientationResynced: Boolean = false
    ) {
        val activeSeq = if (sessionSeq == -1L) {
            val next = captureAttemptSeq.incrementAndGet()
            startCaptureWaitAnimation(queryType)
            next
        } else {
            if (sessionSeq != captureAttemptSeq.get()) return
            sessionSeq
        }

        try {
            stopAutoPickWatcher()
            // Solo vaciar el buffer y esperar 130ms si realmente había un panel o badges tapando el juego;
            // si la pantalla ya estaba limpia, conservamos el frame disponible para evitar "No image available" en el primer toque.
            if (!panelCleared) {
                val panelWasVisible = ::floatingView.isInitialized &&
                    floatingView.findViewById<FrameLayout>(R.id.messageContainer)?.visibility == View.VISIBLE
                val tiersWereVisible = tierGridOverlay?.isVisible() == true

                if (panelWasVisible) {
                    floatingView.findViewById<FrameLayout>(R.id.messageContainer)?.visibility = View.GONE
                }
                if (tiersWereVisible) {
                    tierGridOverlay?.clear()
                }
                if (panelWasVisible || tiersWereVisible) {
                    try {
                        imageReader?.acquireLatestImage()?.close()
                    } catch (_: Exception) {}
                    Handler(Looper.getMainLooper()).postDelayed(
                        { captureScreenAndSend(queryType, retryCount, panelCleared = true, sessionSeq = activeSeq, orientationResynced = orientationResynced) },
                        130
                    )
                    return
                }
            }

            // Si la pantalla rotó de vertical a horizontal (Wild Rift), sincronizar el VirtualDisplay
            // sin consumir reintentos y esperar ~180ms para que llegue el primer frame en horizontal.
            if (!orientationResynced && syncVirtualDisplayOrientationIfNeeded()) {
                Handler(Looper.getMainLooper()).postDelayed(
                    { captureScreenAndSend(queryType, 0, panelCleared = true, sessionSeq = activeSeq, orientationResynced = true) },
                    180
                )
                return
            }

            val image = imageReader?.acquireLatestImage()

            if (image == null) {
                // La animación de pulso en el botón fuerza a SurfaceFlinger a entregar un frame fresco automáticamente.
                if (retryCount < 16) {
                    if (retryCount == 8) {
                        rebindVirtualDisplaySurface()
                    }
                    if (::floatingView.isInitialized) {
                        floatingView.invalidate()
                    }
                    Handler(Looper.getMainLooper()).postDelayed(
                        { captureScreenAndSend(queryType, retryCount + 1, panelCleared = true, sessionSeq = activeSeq, orientationResynced = orientationResynced) },
                        180
                    )
                    return
                }
                stopCaptureWaitAnimation()
                notifyCaptureError("No se pudo capturar la pantalla. Toca de nuevo para reintentar.")
                return
            }

            stopCaptureWaitAnimation()

            if (queryType != "tier_list") {
                Handler(Looper.getMainLooper()).post {
                    refreshOverlayTexts()
                    adjustMessageContainerPosition()
                    floatingView.findViewById<FrameLayout>(R.id.messageContainer)?.visibility = View.VISIBLE
                    floatingView.findViewById<LinearLayout>(R.id.loadingLayout)?.visibility = View.VISIBLE
                    floatingView.findViewById<ScrollView>(R.id.resultScrollView)?.visibility = View.GONE
                    floatingView.findViewById<ScrollView>(R.id.visualContentScrollView)?.visibility = View.GONE
                }
            }

            val planes = image.planes
            if (planes.isEmpty()) {
                image.close()
                notifyCaptureError("Captured image has no planes.")
                return
            }

            val buffer = planes[0].buffer
            val pixelStride = planes[0].pixelStride
            val rowStride = planes[0].rowStride
            val imgWidth = image.width
            val imgHeight = image.height
            val rowPadding = rowStride - pixelStride * imgWidth

            val bitmap = Bitmap.createBitmap(
                imgWidth + rowPadding / pixelStride,
                imgHeight,
                Bitmap.Config.ARGB_8888
            )
            bitmap.copyPixelsFromBuffer(buffer)
            image.close()

            val rawCropped = Bitmap.createBitmap(bitmap, 0, 0, imgWidth, imgHeight)
            bitmap.recycle()
            val croppedBitmap = trimLetterboxBars(rawCropped).also {
                if (it !== rawCropped) rawCropped.recycle()
            }
            val effW = croppedBitmap.width
            val effH = croppedBitmap.height

            // Redimensionar a máx 1536×768 y JPEG 88%: máxima nitidez en las 5 fases del draft
            // manteniendo exactamente 2 tiles (516 tokens) en Gemini 2.5 Flash (~180 KB).
            val maxW = 1536f
            val maxH = 768f
            val finalBitmap = if (effW > maxW || effH > maxH) {
                val ratio = minOf(maxW / effW.toFloat(), maxH / effH.toFloat())
                val targetW = (effW * ratio).toInt().coerceAtLeast(1)
                val targetH = (effH * ratio).toInt().coerceAtLeast(1)
                Bitmap.createScaledBitmap(croppedBitmap, targetW, targetH, true).also {
                    if (it !== croppedBitmap) croppedBitmap.recycle()
                }
            } else {
                croppedBitmap
            }

            if (queryType == "tier_list") {
                // Botón 1 (Recomendación de qué pickear / badges S+..D): 100% local ($0 costo Cloud)
                runTierListOverlayFlow(finalBitmap)
                return
            }

            if (queryType == "build_strategist") {
                // Botón 2 (Runas, Objetos Core, Situacionales y Estrategia): 100% Visión y Motor Local ($0 costo Cloud)
                runBuildStrategistFlow(finalBitmap)
                return
            }

            val stream = ByteArrayOutputStream()
            finalBitmap.compress(Bitmap.CompressFormat.JPEG, 88, stream)
            val byteArray = stream.toByteArray()
            val base64Image = Base64.encodeToString(byteArray, Base64.NO_WRAP)

            if (getCurrentModelTier() == "local") {
                sendToBackend(base64Image, queryType, capturedBitmap = finalBitmap)
            } else {
                finalBitmap.recycle()
                sendToBackend(base64Image, queryType)
            }
        } catch (e: Exception) {
            if (retryCount < 5) {
                Handler(Looper.getMainLooper()).postDelayed(
                    { captureScreenAndSend(queryType, retryCount + 1, panelCleared = true, sessionSeq = activeSeq, orientationResynced = orientationResynced) },
                    300
                )
            } else {
                stopCaptureWaitAnimation()
                notifyCaptureError("Fallo al capturar: ${e.message}")
            }
        } catch (e: Error) {
            if (retryCount < 5) {
                Handler(Looper.getMainLooper()).postDelayed(
                    { captureScreenAndSend(queryType, retryCount + 1, panelCleared = true, sessionSeq = activeSeq, orientationResynced = orientationResynced) },
                    300
                )
            } else {
                stopCaptureWaitAnimation()
                notifyCaptureError("Error crítico: ${e.message}")
            }
        }
    }

    private fun sendResultToActivity(status: String, code: Int, message: String) {
        val intent = Intent("com.drafting.app.RESULT_ACTION")
        intent.setPackage(packageName)
        intent.putExtra("status", status)
        intent.putExtra("code", code)
        intent.putExtra("message", message)
        sendBroadcast(intent)
    }

    private fun extractChampionsFromRec(text: String) {
        val patternA = Regex("""(?:PLAN|PLANO)\s*A\s*:\s*([^•\n\r]+)""", RegexOption.IGNORE_CASE)
        patternA.find(text)?.groupValues?.getOrNull(1)?.trim()?.let { name ->
            if (name.isNotEmpty() && !seenChampionsInDraft.contains(name)) {
                seenChampionsInDraft.add(name)
            }
        }

        val simSectionIndex = text.indexOfAny(
            listOf("Recomendaciones similares:", "Recomendações semelhantes:", "Similar recommendations:", "Recommandations similaires:"),
            ignoreCase = true
        )
        val textToSearch = if (simSectionIndex != -1) text.substring(simSectionIndex) else text

        val patternSim = Regex("""•\s*([^:\n\r]+):""", RegexOption.IGNORE_CASE)
        patternSim.findAll(textToSearch).forEach { match ->
            val name = match.groupValues.getOrNull(1)?.trim() ?: ""
            if (name.isNotEmpty() && !seenChampionsInDraft.contains(name)) {
                val lower = name.lowercase()
                if (!lower.contains("hechizo") && !lower.contains("runa") && !lower.contains("plan") &&
                    !lower.contains("por qué") && !lower.contains("por que") &&
                    !lower.contains("spell") && !lower.contains("feitiço") && !lower.contains("sort") &&
                    !lower.contains("sinerg") && !lower.contains("build") && !lower.contains("combo") &&
                    !lower.contains("táctica") && !lower.contains("tactica") &&
                    !lower.contains("tactics") && !lower.contains("tática") && !lower.contains("tactique") &&
                    !lower.contains("objeto") && !lower.contains("objet") && !lower.contains("item") && !lower.contains("iten") &&
                    !lower.contains("estrategia") && !lower.contains("análisis") && !lower.contains("analisis")
                ) {
                    seenChampionsInDraft.add(name)
                }
            }
        }
    }

    private fun jsonArrayToList(arr: org.json.JSONArray?): List<String> {
        if (arr == null) return emptyList()
        val out = ArrayList<String>(arr.length())
        for (i in 0 until arr.length()) {
            val s = arr.optString(i, "").trim()
            if (s.isNotEmpty()) out.add(s)
        }
        return out
    }

    private class CloudVisionUnauthorizedException : Exception("401 Unauthorized")

    /**
     * Modo Híbrido Cloud Vision (Gemini 2.5 Flash, thinkingBudget=0):
     * Envía únicamente la captura 1536×768 a /api/v1/draft/extract-vision para obtener
     * la lista exacta de Aliados, Enemigos, Bans y Jugador Local (resaltado dorado),
     * devolviendo un LocalVisionResult compatible con todo el motor local de texto/matemáticas.
     */
    private fun fetchCloudDraftVision(
        base64Image: String,
        fallbackRole: String,
        rememberedRole: String?
    ): LocalDraftVisionEngine.LocalVisionResult? {
        val prefs = getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE)
        val base = (baseUrl?.trim()?.trimEnd('/')?.takeIf { it.isNotEmpty() }
            ?: prefs.getString("base_url", null)?.trim()?.trimEnd('/')?.takeIf { it.isNotEmpty() }
            ?: BuildConfig.BASE_URL.trimEnd('/'))
        if (base.isEmpty()) return null

        val currentToken = sessionToken?.takeIf { it.isNotEmpty() }
            ?: prefs.getString("session_token", null)?.takeIf { it.isNotEmpty() }

        val t0 = System.nanoTime()
        var conn: HttpURLConnection? = null
        return try {
            val url = URL("$base/api/v1/draft/extract-vision")
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val activeNet = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) cm?.activeNetwork else null
            val rawConn = if (activeNet != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                activeNet.openConnection(url)
            } else {
                url.openConnection()
            }
            conn = (rawConn as HttpURLConnection).apply {
                requestMethod = "POST"
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("Accept", "application/json")
                setRequestProperty("Connection", "close")
                if (!currentToken.isNullOrEmpty()) {
                    setRequestProperty("Authorization", "Bearer $currentToken")
                }
                connectTimeout = 10000
                readTimeout = 20000
                doOutput = true
                doInput = true
            }
            val reqPayload = JSONObject().apply {
                put("image_base64", base64Image)
                put("main_role", fallbackRole)
            }
            conn.outputStream.use { out ->
                OutputStreamWriter(out, Charsets.UTF_8).use { w ->
                    w.write(reqPayload.toString())
                    w.flush()
                }
            }
            val code = conn.responseCode
            if (code == 401) {
                throw CloudVisionUnauthorizedException()
            }
            if (code != HttpURLConnection.HTTP_OK) {
                val errBody = try {
                    conn.errorStream?.bufferedReader()?.use { it.readText() }?.trim() ?: ""
                } catch (_: Exception) {
                    ""
                }
                android.util.Log.w("CaptureService", "Cloud Vision HTTP $code: ${errBody.take(140)}")
                return null
            }

            val body = conn.inputStream.bufferedReader().use { it.readText() }
            val vJson = JSONObject(body)
            DraftMathEngine.ensureLoaded(applicationContext)

            fun normChamp(raw: String): String {
                val clean = raw.trim()
                if (clean.isEmpty()) return ""
                return DraftMathEngine.normalizeChamp(clean) ?: clean
            }

            fun normList(arr: org.json.JSONArray?): List<String> {
                return jsonArrayToList(arr).map { normChamp(it) }.filter { it.isNotEmpty() }.distinct()
            }

            val rawScreen = vJson.optString("screen_type", "").trim().lowercase()
            val screenType = when (rawScreen) {
                "pre_select" -> LocalDraftVisionEngine.DraftScreenType.PRE_SELECT
                "draft_picking" -> LocalDraftVisionEngine.DraftScreenType.DRAFT_PICKING
                "picked_in_draft" -> LocalDraftVisionEngine.DraftScreenType.PICKED_IN_DRAFT
                "preparation_phase" -> LocalDraftVisionEngine.DraftScreenType.PREPARATION_PHASE
                "loading_screen" -> LocalDraftVisionEngine.DraftScreenType.LOADING_SCREEN
                else -> LocalDraftVisionEngine.DraftScreenType.DRAFT_PICKING
            }

            val visionRoleRaw = vJson.optString("role", "").trim()
            val roleConfirmed = visionRoleRaw.isNotEmpty() && !visionRoleRaw.equals("Auto", ignoreCase = true)
            val resolvedRole = when {
                roleConfirmed -> DraftMathEngine.normalizeRole(visionRoleRaw)
                !rememberedRole.isNullOrBlank() && !rememberedRole.equals("Auto", ignoreCase = true) ->
                    DraftMathEngine.normalizeRole(rememberedRole)
                fallbackRole.isNotBlank() && !fallbackRole.equals("Auto", ignoreCase = true) ->
                    DraftMathEngine.normalizeRole(fallbackRole)
                else -> "Mid"
            }

            val mySlot = vJson.optInt("my_slot", 0)
            val myPick = normChamp(vJson.optString("my_pick", ""))
            val enemies = normList(vJson.optJSONArray("enemies"))
            val allies = normList(vJson.optJSONArray("allies"))
                .filter { it != myPick && it !in enemies }
            val bans = if (screenType == LocalDraftVisionEngine.DraftScreenType.PRE_SELECT ||
                screenType == LocalDraftVisionEngine.DraftScreenType.PREPARATION_PHASE ||
                screenType == LocalDraftVisionEngine.DraftScreenType.LOADING_SCREEN
            ) {
                emptyList()
            } else {
                normList(vJson.optJSONArray("bans"))
                    .filter { it != myPick && it !in allies && it !in enemies }
            }

            val enemyByRole = linkedMapOf<String, String>()
            val ebrObj = vJson.optJSONObject("enemy_by_role")
            if (ebrObj != null) {
                val keys = ebrObj.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    val v = normChamp(ebrObj.optString(k, ""))
                    if (v.isNotEmpty()) {
                        enemyByRole[DraftMathEngine.normalizeRole(k)] = v
                    }
                }
            }

            val draftPhase = vJson.optString("draft_phase", "").ifBlank {
                when {
                    myPick.isNotEmpty() || screenType == LocalDraftVisionEngine.DraftScreenType.PREPARATION_PHASE ||
                        screenType == LocalDraftVisionEngine.DraftScreenType.LOADING_SCREEN -> "full_locked"
                    enemies.isEmpty() -> "first_pick"
                    mySlot >= 5 || enemies.size >= 4 -> "last_pick"
                    else -> "mid_draft"
                }
            }
            val latencyMs = (System.nanoTime() - t0) / 1_000_000L
            val tokensUsed = vJson.optInt("tokens_used", 0)
            android.util.Log.i(
                "CaptureService",
                "Visión HÍBRIDA Cloud Gemini 2.5 Flash (${latencyMs}ms, tokens=$tokensUsed) | screen=$screenType | role=$resolvedRole | slot=$mySlot | myPick=$myPick | bans=$bans | allies=$allies | enemies=$enemies"
            )
            LocalDraftVisionEngine.LocalVisionResult(
                isConfident = screenType != LocalDraftVisionEngine.DraftScreenType.PRE_SELECT &&
                    (enemies.isNotEmpty() || bans.isNotEmpty() || myPick.isNotEmpty()),
                needsBanVision = false,
                role = resolvedRole,
                roleConfirmed = roleConfirmed,
                roleSource = "cloud_gemini_2_5_flash",
                mySlot = mySlot,
                draftPhase = draftPhase,
                myPick = myPick,
                allies = allies,
                enemies = enemies,
                bans = bans,
                latencyMs = latencyMs,
                screenType = screenType,
                enemyByRole = enemyByRole
            )
        } catch (u: CloudVisionUnauthorizedException) {
            throw u
        } catch (e: Exception) {
            android.util.Log.w("CaptureService", "Cloud Vision no disponible, usando respaldo local: ${e.message}")
            null
        } finally {
            try { conn?.disconnect() } catch (_: Exception) {}
        }
    }

    /**
     * Botón 1 (Primera imagen — recomendar qué pickear):
     * 100% Visión Local offline ($0 costo Cloud). Lee el contexto del draft + los campeones
     * visibles en la grilla 5x4 de Wild Rift y pinta los badges PNG (S+, S, A+, A, B, C, D).
     */
    /**
     * Reinicio automático inteligente de memoria entre partidas para evitar alucinaciones:
     * - Si pasaron > 12 minutos desde la última captura,
     * - Si aparece la pantalla PRE_SELECT de una partida nueva,
     * - Si en la nueva captura aparecen >= 3 campeones distintos a los de la partida previa.
     */
    private fun maybeResetMatchMemoryForNewVision(vision: LocalDraftVisionEngine.LocalVisionResult) {
        val now = System.currentTimeMillis()
        val prev = lastVisionResult
        val expired = lastCaptureTimestampMs > 0L && (now - lastCaptureTimestampMs) > matchMemoryTtlMs
        val isPreSelect = vision.screenType == LocalDraftVisionEngine.DraftScreenType.PRE_SELECT

        var changedChamps = 0
        if (prev != null) {
            val prevSet = HashSet<String>().apply {
                if (prev.myPick.isNotBlank()) add(prev.myPick.lowercase())
                prev.allies.forEach { add(it.lowercase()) }
                prev.enemies.forEach { add(it.lowercase()) }
            }
            if (prevSet.size >= 3) {
                val newSet = HashSet<String>().apply {
                    if (vision.myPick.isNotBlank()) add(vision.myPick.lowercase())
                    vision.allies.forEach { add(it.lowercase()) }
                    vision.enemies.forEach { add(it.lowercase()) }
                }
                for (c in newSet) {
                    if (!prevSet.contains(c)) changedChamps++
                }
            }
        }

        if (expired || isPreSelect || changedChamps >= 3) {
            lastVisionResult = null
            currentVisualLoadout = null
            lastBuildStateKey = null
            currentStrategyText = null
            lockedMatchRole = null
            hasCapturedInCurrentMatch = false
            seenChampionsInDraft.clear()
        }
        lastCaptureTimestampMs = now
    }

    private fun runTierListOverlayFlow(capturedBitmap: Bitmap) {
        val reqId = analysisRequestSeq.incrementAndGet()
        isAnalyzingDraft = true
        thread(name = "TierGridFlow") {
            try {
                // Voice Sync OCR solo se dispara bajo demanda desde el botón de voz (no en cada captura de draft).
                val vision = LocalDraftVisionEngine.extractFromBitmap(
                    context = applicationContext,
                    bitmap = capturedBitmap,
                    fallbackRole = mainRole,
                    rememberedRole = lockedMatchRole
                )
                maybeResetMatchMemoryForNewVision(vision)
                if (vision.roleConfirmed) {
                    lockedMatchRole = vision.role
                }

                // Pantalla 1 (Preselección): no hay contexto suficiente todavía
                if (vision.screenType == LocalDraftVisionEngine.DraftScreenType.PRE_SELECT) {
                    tierGridOverlay?.clear()
                    showToast("Aún no hay suficiente contexto de campeones enemigos o bloqueados.")
                    return@thread
                }

                lastVisionResult = vision
                hasCapturedInCurrentMatch = true

                val tierMap = DraftMathEngine.computeTierMap(
                    context = applicationContext,
                    role = vision.role,
                    bans = vision.bans,
                    allies = vision.allies,
                    enemies = vision.enemies,
                    otp = otpChampions,
                    draftPhase = vision.draftPhase,
                    mySlot = vision.mySlot,
                    lang = getCurrentLang()
                )

                val unavailable = HashSet<String>().apply {
                    addAll(vision.bans)
                    addAll(vision.allies)
                    addAll(vision.enemies)
                }

                // Asignar tier a cada campeón disponible visible en la grilla 5x4 de Wild Rift
                val placements = vision.gridChampions
                    .filter { it.name !in unavailable }
                    .map { box ->
                        val tier = tierMap[box.name] ?: "D"
                        TierGridOverlayController.BadgePlacement(
                            champion = box.name,
                            tier = tier,
                            normLabelCx = box.normLabelCx,
                            normLabelCy = box.normLabelCy
                        )
                    }

                if (reqId != analysisRequestSeq.get()) return@thread

                if (placements.isNotEmpty()) {
                    if (tierGridOverlay == null) {
                        tierGridOverlay = TierGridOverlayController(this@CaptureService, windowManager)
                    }
                    tierGridOverlay?.showBadges(placements)
                } else {
                    tierGridOverlay?.clear()
                    showToast("No se detectó la grilla de campeones en pantalla.")
                }
            } catch (e: Exception) {
                tierGridOverlay?.clear()
                showToast("Error marcando tiers: ${e.message}")
            } finally {
                try {
                    if (!capturedBitmap.isRecycled) capturedBitmap.recycle()
                } catch (_: Exception) {}
                isAnalyzingDraft = false
            }
        }
    }

    /**
     * Captura un frame limpio actual de MediaProjection sin ocultar overlays (para el vigilante silencioso).
     */
    private fun acquireCleanSnapshotBitmap(): Bitmap? {
        val image = try {
            imageReader?.acquireLatestImage()
        } catch (_: Exception) {
            null
        } ?: return null

        return try {
            val planes = image.planes
            if (planes.isEmpty()) {
                null
            } else {
                val buffer = planes[0].buffer
                val pixelStride = planes[0].pixelStride
                val rowStride = planes[0].rowStride
                val imgWidth = image.width
                val imgHeight = image.height
                val rowPadding = rowStride - pixelStride * imgWidth
                val rawBmp = Bitmap.createBitmap(
                    imgWidth + rowPadding / pixelStride,
                    imgHeight,
                    Bitmap.Config.ARGB_8888
                )
                rawBmp.copyPixelsFromBuffer(buffer)
                val cropped = Bitmap.createBitmap(rawBmp, 0, 0, imgWidth, imgHeight)
                rawBmp.recycle()
                trimLetterboxBars(cropped).also {
                    if (it !== cropped) cropped.recycle()
                }
            }
        } catch (_: Throwable) {
            null
        } finally {
            try {
                image.close()
            } catch (_: Exception) {}
        }
    }

    /**
     * Vigilante silencioso (Opción 2 — 100% local, $0 Cloud):
     * Mientras los badges S+..D están visibles en pantalla, revisa únicamente la franja del slot
     * dorado del usuario cada ~700 ms (máx. 24 s). Apenas detecta qué campeón tocó/seleccionó el
     * jugador en Wild Rift, oculta los badges y abre automáticamente la mini-ventana con:
     *   - Por qué es recomendado como Tier S+/S/A+...
     *   - Runas + Objetos Core + 4 Situacionales (calculado en local en < 15 ms).
     */
    private fun startAutoPickWatcher(
        baseVision: LocalDraftVisionEngine.LocalVisionResult,
        tierMap: Map<String, String>,
        unavailable: Set<String>,
        baseReqId: Long
    ) {
        val watchId = autoPickWatchSeq.incrementAndGet()
        isAutoPickWatching = true

        thread(name = "AutoPickWatcher", isDaemon = true) {
            try {
                // Esperar 850ms inicial para dar tiempo a que el usuario lea los badges y toque un campeón
                Thread.sleep(850L)

                val maxPolls = 34 // ~24 segundos máximo
                for (poll in 0 until maxPolls) {
                    if (watchId != autoPickWatchSeq.get() || baseReqId != analysisRequestSeq.get()) {
                        return@thread
                    }
                    if (isAnalyzingDraft) {
                        Thread.sleep(400L)
                        continue
                    }
                    if (tierGridOverlay?.isVisible() != true) {
                        return@thread
                    }

                    val snap = acquireCleanSnapshotBitmap()
                    if (snap != null) {
                        val detectedChamp = try {
                            LocalDraftVisionEngine.detectMySlotChampionFast(
                                context = applicationContext,
                                bitmap = snap,
                                knownSlot = baseVision.mySlot
                            )
                        } finally {
                            try {
                                if (!snap.isRecycled) snap.recycle()
                            } catch (_: Exception) {}
                        }

                        if (!detectedChamp.isNullOrBlank() && detectedChamp !in unavailable) {
                            if (watchId != autoPickWatchSeq.get() || baseReqId != analysisRequestSeq.get()) {
                                return@thread
                            }
                            isAutoPickWatching = false
                            tierGridOverlay?.clear()

                            val tier = tierMap[detectedChamp] ?: "A"
                            val updatedVision = baseVision.copy(
                                myPick = detectedChamp,
                                draftPhase = "full_locked"
                            )
                            lastVisionResult = updatedVision

                            val loadout = DraftMathEngine.buildVisualLoadout(
                                context = applicationContext,
                                myPick = detectedChamp,
                                role = updatedVision.role,
                                allies = updatedVision.allies,
                                enemies = updatedVision.enemies,
                                bans = updatedVision.bans,
                                enemyByRole = updatedVision.enemyByRole
                            )

                            val tierIntro = when (tier.uppercase()) {
                                "S+" -> "★ TIER S+ EN ESTA PARTIDA: Máxima sinergia y counter directo contra la composición rival."
                                "S" -> "★ TIER S EN ESTA PARTIDA: Pick muy sólido y favorable frente a los enemigos detectados."
                                "A+" -> "★ TIER A+ EN ESTA PARTIDA: Muy buena opción equilibrada para tu equipo."
                                "A" -> "★ TIER A EN ESTA PARTIDA: Pick viable y estable en este emparejamiento."
                                else -> "★ TIER $tier EN ESTA PARTIDA: Juega con cautela ante las amenazas rivales."
                            }
                            val combinedGuide = "$tierIntro\n\n${loadout.offlineGuide}"

                            currentVisualLoadout = loadout
                            currentStrategyText = combinedGuide
                            isStrategyLoading = false
                            lastRecommendationText = combinedGuide
                            lastVoiceScriptText = combinedGuide

                            android.util.Log.i(
                                "CaptureService",
                                "AutoPickWatcher detectó '$detectedChamp' (Tier $tier) en poll #$poll -> abriendo mini-build local ($0 Cloud)"
                            )
                            renderVisualBuildOnUI(baseReqId)
                            return@thread
                        }
                    }

                    Thread.sleep(700L)
                }
            } catch (_: InterruptedException) {
                // Cancelado limpiamente
            } catch (e: Exception) {
                android.util.Log.w("CaptureService", "AutoPickWatcher error: ${e.message}")
            } finally {
                if (watchId == autoPickWatchSeq.get()) {
                    isAutoPickWatching = false
                }
            }
        }
    }

    /**
     * Botón 2: Detecta tu campeón elegido + contexto mediante Visión Híbrida (Gemini 2.5 Flash)
     * en Pantalla 3 picks, Pantalla 4 Fase de Preparación o Pantalla 5 Pantalla de Carga,
     * muestra AL INSTANTE las imágenes de Runas + Objetos Core + 4 Situacionales en el panel
     * flotante y carga la Estrategia en texto en paralelo mientras armas tus runas.
     */
    private fun runBuildStrategistFlow(capturedBitmap: Bitmap) {
        val reqId = analysisRequestSeq.incrementAndGet()
        isAnalyzingDraft = true
        thread(name = "BuildStrategistFlow") {
            try {
                // 100% Visión Local ($0 costo Cloud, < 150 ms) con ML Kit OCR + reglas OTA del MCP
                val vision = LocalDraftVisionEngine.extractFromBitmap(
                    context = applicationContext,
                    bitmap = capturedBitmap,
                    fallbackRole = mainRole,
                    rememberedRole = lockedMatchRole
                )
                maybeResetMatchMemoryForNewVision(vision)
                if (vision.roleConfirmed) {
                    lockedMatchRole = vision.role
                }

                if (vision.screenType == LocalDraftVisionEngine.DraftScreenType.PRE_SELECT) {
                    showResultOnUI(
                        "Aún no hay suficiente contexto de campeones en pantalla.",
                        autoSpeak = false,
                        expectedReqId = reqId
                    )
                    return@thread
                }

                val prev = lastVisionResult
                val screenMode = when (vision.screenType) {
                    LocalDraftVisionEngine.DraftScreenType.PREPARATION_PHASE -> "prep_allies"
                    LocalDraftVisionEngine.DraftScreenType.LOADING_SCREEN -> "loading"
                    else -> "draft"
                }

                // En Fase de Preparación NO forzamos enemigos; nos centramos en los 5 aliados leídos en texto limpio.
                val mergedEnemies = when (screenMode) {
                    "prep_allies" -> emptyList()
                    else -> if (vision.enemies.isNotEmpty()) vision.enemies else (prev?.enemies ?: emptyList())
                }
                val mergedAllies = if (vision.allies.isNotEmpty()) vision.allies else (prev?.allies ?: emptyList())
                val mergedBans = if (vision.bans.isNotEmpty()) vision.bans else (prev?.bans ?: emptyList())
                val mergedRole = if (vision.roleConfirmed) vision.role else (prev?.role ?: vision.role)
                val mergedVision = vision.copy(
                    role = mergedRole,
                    allies = mergedAllies,
                    enemies = mergedEnemies,
                    bans = mergedBans
                )
                lastVisionResult = mergedVision
                hasCapturedInCurrentMatch = true

                // Honestidad: si no pudimos identificar qué campeón eligió el jugador, no inventamos uno.
                val resolvedPick = mergedVision.myPick.ifBlank {
                    prev?.myPick?.takeIf { it.isNotBlank() } ?: ""
                }
                if (resolvedPick.isBlank()) {
                    showResultOnUI(
                        "No he podido identificar con seguridad qué campeón estás usando en esta pantalla. Vuelve a intentar cuando tu campeón aparezca visible.",
                        autoSpeak = false,
                        expectedReqId = reqId
                    )
                    return@thread
                }

                // Caché anti-duplicados por firma de estado: si la captura no cambió, devolver en 0 ms
                val stateKey = "$screenMode|$resolvedPick|$mergedRole|${mergedAllies.sorted()}|${mergedEnemies.sorted()}"
                if (stateKey == lastBuildStateKey && currentVisualLoadout != null) {
                    isStrategyLoading = false
                    renderVisualBuildOnUI(reqId)
                    return@thread
                }

                val loadout = DraftMathEngine.buildVisualLoadout(
                    context = applicationContext,
                    myPick = resolvedPick,
                    role = mergedRole,
                    allies = mergedAllies,
                    enemies = mergedEnemies,
                    bans = mergedBans,
                    enemyByRole = mergedVision.enemyByRole,
                    screenMode = screenMode,
                    unidentifiedNotes = vision.unidentifiedNotes
                )

                lastBuildStateKey = stateKey
                currentVisualLoadout = loadout
                currentStrategyText = loadout.offlineGuide
                isStrategyLoading = false
                lastRecommendationText = loadout.offlineGuide
                lastVoiceScriptText = loadout.offlineGuide

                // Renderizado 100% instantáneo y local ($0 costo Cloud)
                renderVisualBuildOnUI(reqId)
            } catch (e: Exception) {
                showResultOnUI("Error generando build y estrategia: ${e.message}", autoSpeak = false, expectedReqId = reqId)
            } finally {
                try {
                    if (!capturedBitmap.isRecycled) capturedBitmap.recycle()
                } catch (_: Exception) {}
                isAnalyzingDraft = false
            }
        }
    }

    private fun fetchStrategyGuideAsync(
        loadout: DraftMathEngine.VisualLoadoutResult,
        expectedReqId: Long
    ) {
        // Opción A (100% Local, $0): usar directamente la guía táctica offline generada en el dispositivo.
        currentStrategyText = loadout.offlineGuide
        lastRecommendationText = loadout.offlineGuide
        isStrategyLoading = false
        renderVisualBuildOnUI(expectedReqId)
    }

    private fun renderVisualBuildOnUI(expectedReqId: Long) {
        val loadout = currentVisualLoadout ?: return
        Handler(Looper.getMainLooper()).post {
            if (expectedReqId != analysisRequestSeq.get()) return@post
            if (!::floatingView.isInitialized) return@post
            updateTtsButtonState(false)
            adjustMessageContainerPosition()

            floatingView.findViewById<TextView>(R.id.messageTitle)?.text =
                "${loadout.myPick.uppercase()} • ${loadout.role.uppercase()}"
            floatingView.findViewById<FrameLayout>(R.id.messageContainer)?.visibility = View.VISIBLE
            floatingView.findViewById<LinearLayout>(R.id.loadingLayout)?.visibility = View.GONE
            floatingView.findViewById<ScrollView>(R.id.resultScrollView)?.visibility = View.GONE
            floatingView.findViewById<ImageButton>(R.id.btnTtsPlayPause)?.visibility = View.VISIBLE

            val visualScroll = floatingView.findViewById<ScrollView>(R.id.visualContentScrollView)
            val visualContainer = floatingView.findViewById<LinearLayout>(R.id.visualContentContainer)
            if (visualScroll != null && visualContainer != null) {
                visualScroll.visibility = View.VISIBLE
                DraftBuildVisualRenderer.render(
                    context = this@CaptureService,
                    container = visualContainer,
                    loadout = loadout,
                    strategyText = currentStrategyText,
                    isStrategyLoading = isStrategyLoading
                )
            }
        }
    }

    /**
     * Flujo Local-First (100% En Dispositivo, $0):
     * 1. Ejecuta LocalDraftVisionEngine directamente sobre el Bitmap capturado (OCR + matching local).
     * 2. Entrega la lista de Aliados, Enemigos, Bans y Rol a LocalLlmEngine / DraftMathEngine en el celular.
     * 3. Solo si no hay Bitmap disponible (error interno raro), recurre a Cloud Vision como respaldo.
     */
    private fun sendLocalHybridFlow(
        base64Image: String,
        excludeChampions: String = "",
        capturedBitmap: Bitmap? = null
    ) {
        val reqId = analysisRequestSeq.incrementAndGet()
        isAnalyzingDraft = true
        thread {
            try {
                val currentLang = getCurrentLang()
                val excl = excludeChampions.split(",").map { it.trim() }.filter { it.isNotEmpty() }

                // Paso 1: Visión 100% Local en el dispositivo ($0 costo de API)
                val localVision = if (capturedBitmap != null && !capturedBitmap.isRecycled) {
                    LocalDraftVisionEngine.extractFromBitmap(
                        context = applicationContext,
                        bitmap = capturedBitmap,
                        fallbackRole = mainRole,
                        rememberedRole = lockedMatchRole
                    )
                } else {
                    null
                }

                // Paso 2: Respaldo Cloud únicamente si no se pudo obtener visión local
                val vision = localVision ?: try {
                    fetchCloudDraftVision(base64Image, mainRole, lockedMatchRole)
                } catch (_: CloudVisionUnauthorizedException) {
                    showResultOnUI(overlayTr("err_401"), autoSpeak = false, expectedReqId = reqId)
                    sendResultToActivity("error", 401, overlayTr("err_401"))
                    return@thread
                }

                if (vision == null) {
                    showResultOnUI("Error visión: no se pudo analizar la captura.", autoSpeak = false, expectedReqId = reqId)
                    return@thread
                }

                if (vision.roleConfirmed) {
                    lockedMatchRole = vision.role
                }
                if (vision.screenType == LocalDraftVisionEngine.DraftScreenType.PRE_SELECT) {
                    showResultOnUI(
                        "Aún no hay suficiente contexto de campeones enemigos o bloqueados.",
                        autoSpeak = false,
                        expectedReqId = reqId
                    )
                    return@thread
                }

                lastVisionResult = vision

                val localRes = LocalLlmEngine.analyzeDraftLocal(
                    context = applicationContext,
                    role = vision.role,
                    bans = vision.bans,
                    allies = vision.allies,
                    enemies = vision.enemies,
                    otp = otpChampions,
                    myPick = vision.myPick,
                    draftPhase = vision.draftPhase,
                    mySlot = vision.mySlot,
                    exclude = excl,
                    lang = currentLang,
                    onCompactDisplayReady = { compact ->
                        if (reqId == analysisRequestSeq.get()) {
                            updateStreamingResultOnUI(compact)
                        }
                    }
                )
                if (reqId != analysisRequestSeq.get()) return@thread
                android.util.Log.i(
                    "CaptureService",
                    "HÍBRIDO (vision=${vision.roleSource} ${vision.latencyMs}ms, llm=${localRes.latencyMs.toInt()}ms, mode=${localRes.engineMode}, slot=${vision.mySlot})"
                )
                lastVoiceScriptText = localRes.voiceScript
                lastWaveNetAudioBase64 = null
                lastDraftContext = localRes.draftContext
                extractChampionsFromRec(localRes.compactDisplayText)
                hasCapturedInCurrentMatch = true
                showResultOnUI(localRes.compactDisplayText, autoSpeak = true, expectedReqId = reqId)
            } catch (e: Exception) {
                showResultOnUI("Error modo híbrido: ${e.message ?: e.javaClass.simpleName}", autoSpeak = false, expectedReqId = reqId)
            } finally {
                try {
                    if (capturedBitmap != null && !capturedBitmap.isRecycled) {
                        capturedBitmap.recycle()
                    }
                } catch (_: Exception) {}
                if (reqId == analysisRequestSeq.get()) {
                    isAnalyzingDraft = false
                }
            }
        }
    }

    private fun runLocalOfflineReconsult(draftContext: String, excludeChampions: String) {
        val reqId = analysisRequestSeq.incrementAndGet()
        isAnalyzingDraft = true
        thread {
            try {
                val ctxJson = JSONObject(draftContext)
                val role = ctxJson.optString("role", "Mid")
                val draftPhase = ctxJson.optString("draft_phase", "")
                val mySlot = ctxJson.optInt("my_slot", 0)
                val myPick = ctxJson.optString("my_pick", "")
                val bans = jsonArrayToList(ctxJson.optJSONArray("bans"))
                val allies = jsonArrayToList(ctxJson.optJSONArray("allies"))
                val enemies = jsonArrayToList(ctxJson.optJSONArray("enemies"))
                val excl = excludeChampions.split(",").map { it.trim() }.filter { it.isNotEmpty() }

                val localRes = LocalLlmEngine.analyzeDraftLocal(
                    context = applicationContext,
                    role = role,
                    bans = bans,
                    allies = allies,
                    enemies = enemies,
                    otp = otpChampions,
                    myPick = myPick,
                    draftPhase = draftPhase,
                    mySlot = mySlot,
                    exclude = excl,
                    lang = getCurrentLang(),
                    onCompactDisplayReady = { compact ->
                        if (reqId == analysisRequestSeq.get()) {
                            updateStreamingResultOnUI(compact)
                        }
                    }
                )
                if (reqId != analysisRequestSeq.get()) return@thread
                lastVoiceScriptText = localRes.voiceScript
                lastWaveNetAudioBase64 = null
                lastDraftContext = localRes.draftContext
                extractChampionsFromRec(localRes.compactDisplayText)
                hasCapturedInCurrentMatch = true
                showResultOnUI(localRes.compactDisplayText, autoSpeak = true, expectedReqId = reqId)
            } catch (e: Exception) {
                showResultOnUI("Error reconsulta local: ${e.message}", autoSpeak = false, expectedReqId = reqId)
            } finally {
                if (reqId == analysisRequestSeq.get()) {
                    isAnalyzingDraft = false
                }
            }
        }
    }

    private fun sendToBackend(
        base64Image: String,
        queryType: String,
        excludeChampions: String = "",
        capturedBitmap: Bitmap? = null
    ) {
        lastCapturedBase64 = base64Image
        showToast(overlayTr("analyzing_toast"))
        if (getCurrentModelTier() == "local") {
            sendLocalHybridFlow(base64Image, excludeChampions, capturedBitmap)
            return
        }
        val payload = JSONObject().apply {
            put("image_base64", base64Image)
            put("main_role", "Auto")
            put("secondary_role", "Auto")
            put("autofill_role", "Auto")
            put("query_type", queryType)
            put("otp_champions", otpChampions)
            put("game_mode", gameMode)
            put("model_tier", getCurrentModelTier())
            put("language", getCurrentLang())
            if (excludeChampions.isNotBlank()) {
                put("exclude_champions", excludeChampions)
            }
            if (!activeCreatorId.isNullOrEmpty()) {
                put("active_creator_id", activeCreatorId)
            }
        }
        postJsonToEndpoint("/api/v1/draft/analyze", payload, isInitialOrReconsult = true)
    }

    private fun sendReconsultToBackend(draftContext: String, excludeChampions: String) {
        showToast(overlayTr("reconsulting"))
        if (getCurrentModelTier() == "local") {
            runLocalOfflineReconsult(draftContext, excludeChampions)
            return
        }
        val payload = JSONObject().apply {
            put("draft_context", draftContext)
            put("otp_champions", otpChampions)
            put("game_mode", gameMode)
            put("model_tier", getCurrentModelTier())
            put("language", getCurrentLang())
            if (excludeChampions.isNotBlank()) {
                put("exclude_champions", excludeChampions)
            }
        }
        postJsonToEndpoint("/api/v1/draft/reconsult", payload, isInitialOrReconsult = true)
    }

    private fun sendChatToBackend(message: String, draftContext: String) {
        val payload = JSONObject().apply {
            put("message", message)
            put("draft_context", draftContext)
            put("otp_champions", otpChampions)
            put("game_mode", gameMode)
            put("model_tier", getCurrentModelTier())
            put("language", getCurrentLang())
        }
        postJsonToEndpoint("/api/v1/draft/chat", payload, isInitialOrReconsult = false)
    }

    private fun postJsonToEndpoint(endpointPath: String, jsonParam: JSONObject, isInitialOrReconsult: Boolean) {
        thread {
            val prefs = getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE)
            val currentLang = getCurrentLang()
            val base = (baseUrl?.trim()?.trimEnd('/')?.takeIf { it.isNotEmpty() }
                ?: prefs.getString("base_url", null)?.trim()?.trimEnd('/')?.takeIf { it.isNotEmpty() }
                ?: BuildConfig.BASE_URL.trimEnd('/'))
            if (base.isEmpty()) {
                showResultOnUI("Error: BASE_URL not configured.", autoSpeak = false)
                sendResultToActivity("error", 500, "BASE_URL is not configured")
                return@thread
            }

            val currentToken = sessionToken?.takeIf { it.isNotEmpty() }
                ?: prefs.getString("session_token", null)?.takeIf { it.isNotEmpty() }

            val maxAttempts = 3
            var lastException: Exception? = null

            for (attempt in 1..maxAttempts) {
                var conn: HttpURLConnection? = null
                try {
                    val url = URL("$base$endpointPath")
                    val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                    val activeNet = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) cm?.activeNetwork else null
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && activeNet != null) {
                        try {
                            cm?.bindProcessToNetwork(activeNet)
                        } catch (_: Exception) {}
                    }
                    val rawConn = if (activeNet != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        activeNet.openConnection(url)
                    } else {
                        url.openConnection()
                    }
                    conn = (rawConn as HttpURLConnection).apply {
                        requestMethod = "POST"
                        setRequestProperty("Content-Type", "application/json")
                        setRequestProperty("Accept", "application/json")
                        setRequestProperty("Accept-Language", currentLang)
                        setRequestProperty("Connection", "close")
                        if (!currentToken.isNullOrEmpty()) {
                            setRequestProperty("Authorization", "Bearer $currentToken")
                        }
                        connectTimeout = 15000
                        readTimeout = 40000
                        doOutput = true
                        doInput = true
                    }

                    conn.outputStream.use { out ->
                        OutputStreamWriter(out, Charsets.UTF_8).use { writer ->
                            writer.write(jsonParam.toString())
                            writer.flush()
                        }
                    }

                    val responseCode = conn.responseCode
                    if (responseCode == HttpURLConnection.HTTP_OK) {
                        val response = conn.inputStream.bufferedReader().use { it.readText() }
                        val jsonResponse = JSONObject(response)
                        val rec = jsonResponse.optString("recommendation", "")
                        val voiceScript = jsonResponse.optString("voice_script", "")
                        val audioBase64 = jsonResponse.optString("audio_base64", "")
                        val returnedCtx = jsonResponse.optString("draft_context", "")
                        val blockedByGuard = jsonResponse.optBoolean("blocked_by_guard", false)

                        lastVoiceScriptText = voiceScript.takeIf { it.isNotBlank() }
                        lastWaveNetAudioBase64 = audioBase64.takeIf { it.isNotBlank() }

                        if (returnedCtx.isNotBlank()) {
                            lastDraftContext = returnedCtx
                        }
                        if (isInitialOrReconsult) {
                            extractChampionsFromRec(rec)
                            hasCapturedInCurrentMatch = true
                        }
                        showResultOnUI(rec, autoSpeak = true)
                        if (!blockedByGuard) {
                            sendResultToActivity("success", 200, rec)
                        }
                        return@thread
                    } else if (responseCode == 429) {
                        showResultOnUI(overlayTr("err_429"), autoSpeak = false)
                        sendResultToActivity("error", 429, overlayTr("err_429"))
                        return@thread
                    } else if (responseCode == 401) {
                        showResultOnUI(overlayTr("err_401"), autoSpeak = false)
                        sendResultToActivity("error", 401, overlayTr("err_401"))
                        return@thread
                    } else if (responseCode == 402) {
                        showResultOnUI(overlayTr("err_402"), autoSpeak = false)
                        sendResultToActivity("error", 402, overlayTr("err_402"))
                        return@thread
                    } else {
                        val errorResponse = try {
                            conn.errorStream?.bufferedReader()?.use { it.readText() } ?: ""
                        } catch (_: Exception) { "" }

                        val displayMsg = if (errorResponse.isNotEmpty()) "Error: $errorResponse" else "Error: $responseCode"
                        showResultOnUI(displayMsg, autoSpeak = false)
                        sendResultToActivity("error", responseCode, displayMsg)
                        return@thread
                    }
                } catch (e: Exception) {
                    lastException = e
                    conn?.disconnect()
                    if (attempt < maxAttempts) {
                        try {
                            Thread.sleep(800)
                        } catch (_: InterruptedException) {}
                    }
                } finally {
                    conn?.disconnect()
                }
            }

            lastException?.let { e ->
                e.printStackTrace()
                val friendlyMsg = when (e) {
                    is java.net.UnknownHostException -> overlayTr("err_net")
                    is java.net.SocketTimeoutException -> overlayTr("err_timeout")
                    else -> "Error: " + (e.message ?: e.javaClass.simpleName)
                }
                showResultOnUI(friendlyMsg, autoSpeak = false)
                sendResultToActivity("error", 500, friendlyMsg)
            }
        }
    }

    /**
     * Puntos 1.2 y 1.5:
     * - Al recibir respuesta de captura, el botón principal de Captura es reemplazado por el botón de Reconsultar.
     * - El botón de Voz aparece y reproduce el audio automáticamente una vez que aparece la respuesta.
     */
    private fun updateStreamingResultOnUI(text: String) {
        Handler(Looper.getMainLooper()).post {
            if (!::floatingView.isInitialized) return@post
            val cleanText = text.replace("**", "").replace("###", "").replace("##", "").trim()
            if (cleanText.isEmpty()) return@post
            lastRecommendationText = cleanText
            floatingView.findViewById<FrameLayout>(R.id.messageContainer)?.visibility = View.VISIBLE
            floatingView.findViewById<LinearLayout>(R.id.loadingLayout)?.visibility = View.GONE
            floatingView.findViewById<ScrollView>(R.id.visualContentScrollView)?.visibility = View.GONE
            floatingView.findViewById<ScrollView>(R.id.resultScrollView)?.visibility = View.VISIBLE
            floatingView.findViewById<TextView>(R.id.resultTextView)?.text = cleanText
        }
    }

    private fun showResultOnUI(text: String, autoSpeak: Boolean = true, expectedReqId: Long? = null) {
        Handler(Looper.getMainLooper()).post {
            if (expectedReqId != null && expectedReqId != analysisRequestSeq.get()) return@post
            if (!::floatingView.isInitialized) return@post
            val cleanText = text.replace("**", "").replace("###", "").replace("##", "").trim()
            lastRecommendationText = cleanText
            updateTtsButtonState(false)
            refreshOverlayTexts()
            adjustMessageContainerPosition()

            if (hasCapturedInCurrentMatch) {
                // En modo Local permitimos seguir tomando nuevas capturas conforme avanza el draft (First Pick -> Full Locked)
                val keepCaptureVisible = getCurrentModelTier() == "local"
                floatingView.findViewById<ImageButton>(R.id.btnCaptureGeneral)?.visibility =
                    if (keepCaptureVisible) View.VISIBLE else View.GONE
                floatingView.findViewById<ImageButton>(R.id.btnRefreshDraft)?.visibility = View.VISIBLE
                floatingView.findViewById<ImageButton>(R.id.btnTtsPlayPause)?.visibility = View.VISIBLE
            }

            floatingView.findViewById<FrameLayout>(R.id.messageContainer)?.visibility = View.VISIBLE
            floatingView.findViewById<LinearLayout>(R.id.loadingLayout)?.visibility = View.GONE
            floatingView.findViewById<ScrollView>(R.id.visualContentScrollView)?.visibility = View.GONE
            floatingView.findViewById<ScrollView>(R.id.resultScrollView)?.visibility = View.VISIBLE
            floatingView.findViewById<TextView>(R.id.resultTextView)?.text = cleanText

            if (autoSpeak && cleanText.isNotEmpty()) {
                playTts()
            }
        }
    }

    private fun adjustMessageContainerPosition() {
        if (!::floatingView.isInitialized) return
        val expandedContainer = floatingView.findViewById<LinearLayout>(R.id.expandedContainer) ?: return
        val messageContainer = floatingView.findViewById<FrameLayout>(R.id.messageContainer) ?: return
        val voiceCardContainer = floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer)
        val controlsContainer = floatingView.findViewById<LinearLayout>(R.id.controlsContainer) ?: return
        val metrics = resources.displayMetrics
        val screenWidth = metrics.widthPixels

        val params = floatingView.layoutParams as? WindowManager.LayoutParams ?: return
        val marginPx = (10 * metrics.density).toInt()

        expandedContainer.removeAllViews()
        if (params.x < screenWidth / 2) {
            expandedContainer.addView(controlsContainer)
            if (voiceCardContainer != null) {
                expandedContainer.addView(voiceCardContainer)
                (voiceCardContainer.layoutParams as? LinearLayout.LayoutParams)?.let { lp ->
                    lp.marginStart = marginPx
                    lp.marginEnd = 0
                    voiceCardContainer.layoutParams = lp
                }
            }
            expandedContainer.addView(messageContainer)
            val layoutParams = messageContainer.layoutParams as LinearLayout.LayoutParams
            layoutParams.marginStart = marginPx
            layoutParams.marginEnd = 0
            messageContainer.layoutParams = layoutParams
        } else {
            expandedContainer.addView(messageContainer)
            if (voiceCardContainer != null) {
                expandedContainer.addView(voiceCardContainer)
                (voiceCardContainer.layoutParams as? LinearLayout.LayoutParams)?.let { lp ->
                    lp.marginStart = 0
                    lp.marginEnd = marginPx
                    voiceCardContainer.layoutParams = lp
                }
            }
            expandedContainer.addView(controlsContainer)
            val layoutParams = messageContainer.layoutParams as LinearLayout.LayoutParams
            layoutParams.marginStart = 0
            layoutParams.marginEnd = marginPx
            messageContainer.layoutParams = layoutParams
        }
    }

    private fun notifyCaptureError(message: String) {
        showToast(message)
        sendResultToActivity("error", 500, message)
        showResultOnUI(message, autoSpeak = false)
    }

    private fun showToast(msg: String) {
        Handler(Looper.getMainLooper()).post {
            Toast.makeText(this, msg, Toast.LENGTH_SHORT).show()
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Drafting Asistente y Burbuja",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "Control rápido para volver a mostrar los botones flotantes o apagar Drafting"
                setSound(null, null)
                enableVibration(false)
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
        }
    }

    private fun updateForegroundNotification() {
        try {
            createNotificationChannel()
            val notification = buildNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val fgsType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
                    VoiceCallManager.hasMicrophonePermission(applicationContext)
                ) {
                    android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION or
                        android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                } else {
                    android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
                }
                try {
                    startForeground(NOTIFICATION_ID, notification, fgsType)
                } catch (_: Exception) {
                    val nm = getSystemService(NotificationManager::class.java)
                    nm?.notify(NOTIFICATION_ID, notification)
                }
            } else {
                val nm = getSystemService(NotificationManager::class.java)
                nm?.notify(NOTIFICATION_ID, notification)
            }
        } catch (_: Exception) {}
    }

    /**
     * Tarjeta de notificación estilo Shazam / WhatsApp:
     * - Si hay una llamada de voz activa: muestra cronómetro, quién habla, botón Mostrar, Silenciar/Activar Mic y Colgar.
     * - Si está en reposo (o los botones se arrastraron a la X): mantiene el sistema vivo sin estorbar en pantalla
     *   y permite restaurar los botones con 1 toque desde la barra de notificaciones.
     */
    private fun buildNotification(): Notification {
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }

        val showBubbleIntent = Intent(this, CaptureService::class.java).apply {
            action = ACTION_SHOW_BUBBLE
        }
        val showBubblePending = PendingIntent.getService(this, 301, showBubbleIntent, pendingFlags)

        val stopServiceIntent = Intent(this, CaptureService::class.java).apply {
            action = ACTION_STOP_SERVICE
        }
        val stopServicePending = PendingIntent.getService(this, 302, stopServiceIntent, pendingFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        builder
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)

        if (VoiceCallManager.isConnected) {
            val toggleMuteIntent = Intent(this, CaptureService::class.java).apply {
                action = ACTION_TOGGLE_MUTE
            }
            val toggleMutePending = PendingIntent.getService(this, 303, toggleMuteIntent, pendingFlags)

            val hangupIntent = Intent(this, CaptureService::class.java).apply {
                action = ACTION_HANGUP_VOICE
            }
            val hangupPending = PendingIntent.getService(this, 304, hangupIntent, pendingFlags)

            val speaker = VoiceCallManager.currentSpeakerName
            val title = if (speaker.isNotBlank()) {
                "🎙️ Hablando: $speaker"
            } else {
                "🎙️ Llamada de Voz Activa • Drafting"
            }
            val micStatus = if (VoiceCallManager.isMuted) "Micrófono silenciado" else "Micrófono activo"
            val text = "$micStatus • Toca para mostrar los botones"
            val muteBtnLabel = if (VoiceCallManager.isMuted) "Activar Mic" else "Silenciar"

            @Suppress("DEPRECATION")
            builder
                .setContentTitle(title)
                .setContentText(text)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setOngoing(true)
                .setCategory(Notification.CATEGORY_CALL)
                .setContentIntent(showBubblePending)
                .addAction(android.R.drawable.ic_menu_view, "Mostrar", showBubblePending)
                .addAction(android.R.drawable.ic_btn_speak_now, muteBtnLabel, toggleMutePending)
                .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Colgar", hangupPending)

            if (VoiceCallManager.connectedSinceMs > 0L) {
                builder.setWhen(VoiceCallManager.connectedSinceMs)
                builder.setUsesChronometer(true)
            }
            return builder.build()
        }

        val buttonsHidden = ::floatingView.isInitialized && floatingView.visibility != View.VISIBLE
        val idleText = if (buttonsHidden) {
            "Botones ocultos • Toca aquí para volver a mostrarlos en pantalla"
        } else {
            overlayTr("notif_text")
        }

        @Suppress("DEPRECATION")
        return builder
            .setContentTitle(overlayTr("notif_title"))
            .setContentText(idleText)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .setContentIntent(showBubblePending)
            .addAction(android.R.drawable.ic_menu_view, overlayTr("notif_show_bubble"), showBubblePending)
            .addAction(android.R.drawable.ic_lock_power_off, overlayTr("notif_power_off"), stopServicePending)
            .build()
    }

    // -------------------------------------------------------------
    // GESTIÓN DE NARRADOR TÁCTICO POR VOZ (TTS DEL TELÉFONO)
    // -------------------------------------------------------------
    private fun initTts() {
        if (tts != null) return
        try {
            tts = TextToSpeech(applicationContext) { status ->
                if (status == TextToSpeech.SUCCESS) {
                    isTtsInitialized = true
                    applyTtsLanguage()
                    tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                        override fun onStart(utteranceId: String?) {
                            Handler(Looper.getMainLooper()).post {
                                isTtsSpeaking = true
                                updateTtsButtonState(true)
                            }
                        }

                        override fun onDone(utteranceId: String?) {
                            Handler(Looper.getMainLooper()).post {
                                isTtsSpeaking = false
                                updateTtsButtonState(false)
                                abandonTtsAudioFocus()
                            }
                        }

                        @Deprecated("Deprecated in Java")
                        override fun onError(utteranceId: String?) {
                            Handler(Looper.getMainLooper()).post {
                                isTtsSpeaking = false
                                updateTtsButtonState(false)
                                abandonTtsAudioFocus()
                            }
                        }
                    })
                    // Solo reproducir si había una reproducción explícitamente pendiente al esperar initTts()
                    if (pendingTtsAfterInit && !lastRecommendationText.isNullOrBlank() && hasCapturedInCurrentMatch) {
                        pendingTtsAfterInit = false
                        Handler(Looper.getMainLooper()).post {
                            playTts()
                        }
                    }
                }
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    private fun requestTtsAudioFocus() {
        try {
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
            @Suppress("DEPRECATION")
            audioManager.requestAudioFocus(
                null,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
            )
        } catch (_: Exception) {}
    }

    private fun abandonTtsAudioFocus() {
        try {
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
            @Suppress("DEPRECATION")
            audioManager.abandonAudioFocus(null)
        } catch (_: Exception) {}
    }

    private fun applyTtsLanguage() {
        if (!isTtsInitialized || tts == null) return
        val locale = when (getCurrentLang()) {
            "pt" -> Locale("pt", "BR")
            "en" -> Locale.US
            "fr" -> Locale.FRANCE
            else -> Locale("es", "ES")
        }
        try {
            tts?.language = locale
            tts?.setSpeechRate(ttsSpeechRate)
            tts?.setPitch(1.0f)
        } catch (_: Exception) {}
    }

    private fun cleanTextForSpeech(fullText: String): String {
        if (fullText.isBlank()) return ""
        var clean = fullText.replace("*", "")
        clean = clean.replace(Regex("""(?m)^#+\s*"""), "")
        clean = clean.replace(Regex("""(?m)^\s*[•\-\+]\s*"""), "")
        clean = clean.replace(":", ". ")
        clean = clean.replace(Regex("""\n+"""), ". ")
        clean = clean.replace(Regex("""\s+"""), " ").trim()
        return clean
    }

    private fun toggleTts() {
        if (isTtsSpeaking) {
            stopTts()
        } else {
            playTts()
        }
    }

    private fun stopTts() {
        pendingTtsAfterInit = false
        try {
            tts?.stop()
        } catch (_: Exception) {}
        try {
            LocalVoiceEngine.stop()
        } catch (_: Exception) {}
        try {
            waveNetPlayer?.stop()
            waveNetPlayer?.release()
        } catch (_: Exception) {}
        waveNetPlayer = null
        isTtsSpeaking = false
        abandonTtsAudioFocus()
        updateTtsButtonState(false)
    }

    private fun playWaveNetAudio(base64Mp3: String): Boolean {
        return try {
            stopTts()
            val audioBytes = Base64.decode(base64Mp3, Base64.DEFAULT)
            val tempFile = File(cacheDir, "aureon_wavenet.mp3")
            FileOutputStream(tempFile).use { it.write(audioBytes) }

            val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            @Suppress("DEPRECATION")
            audioManager?.requestAudioFocus(
                null,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
            )

            val player = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                setDataSource(tempFile.absolutePath)
                setOnCompletionListener { mp ->
                    isTtsSpeaking = false
                    updateTtsButtonState(false)
                    try {
                        mp.release()
                    } catch (_: Exception) {}
                    if (waveNetPlayer === mp) {
                        waveNetPlayer = null
                    }
                    @Suppress("DEPRECATION")
                    audioManager?.abandonAudioFocus(null)
                }
                setOnErrorListener { mp, _, _ ->
                    isTtsSpeaking = false
                    updateTtsButtonState(false)
                    try {
                        mp.release()
                    } catch (_: Exception) {}
                    if (waveNetPlayer === mp) {
                        waveNetPlayer = null
                    }
                    true
                }
                prepare()
                start()
            }
            waveNetPlayer = player
            isTtsSpeaking = true
            updateTtsButtonState(true)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun playTts() {
        // Si Aureon 1.0 devolvió audio en la nube WaveNet, reproducirlo con MediaPlayer
        val waveNetB64 = lastWaveNetAudioBase64
        if (!waveNetB64.isNullOrBlank()) {
            if (playWaveNetAudio(waveNetB64)) {
                return
            }
        }

        val text = lastVoiceScriptText?.takeIf { it.isNotBlank() } ?: lastRecommendationText
        if (text.isNullOrBlank()) return

        val speechText = cleanTextForSpeech(text)
        if (speechText.isBlank()) return

        // Prioridad 2: Voz neuronal humana 100% local (Piper/VITS vía Sherpa-ONNX si está instalada)
        if (LocalVoiceEngine.isReady(applicationContext)) {
            requestTtsAudioFocus()
            val started = LocalVoiceEngine.speak(
                context = applicationContext,
                text = speechText,
                onStart = {
                    isTtsSpeaking = true
                    updateTtsButtonState(true)
                },
                onComplete = {
                    isTtsSpeaking = false
                    abandonTtsAudioFocus()
                    updateTtsButtonState(false)
                }
            )
            if (started) return
            abandonTtsAudioFocus()
        }

        if (!isTtsInitialized || tts == null) {
            pendingTtsAfterInit = true
            initTts()
            return
        }

        applyTtsLanguage()
        requestTtsAudioFocus()

        val params = android.os.Bundle()
        params.putString(TextToSpeech.Engine.KEY_PARAM_UTTERANCE_ID, "drafting_callout")

        val maxChunk = 3500
        if (speechText.length <= maxChunk) {
            val res = tts?.speak(speechText, TextToSpeech.QUEUE_FLUSH, params, "drafting_callout")
            if (res == TextToSpeech.SUCCESS) {
                isTtsSpeaking = true
                updateTtsButtonState(true)
            }
        } else {
            val sentences = speechText.split(". ")
            var first = true
            for (sentence in sentences) {
                val chunk = sentence.trim()
                if (chunk.isEmpty()) continue
                val mode = if (first) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD
                tts?.speak("$chunk.", mode, params, "drafting_callout")
                first = false
            }
            isTtsSpeaking = true
            updateTtsButtonState(true)
        }
    }

    private fun updateTtsButtonState(speaking: Boolean) {
        Handler(Looper.getMainLooper()).post {
            if (!::floatingView.isInitialized) return@post
            val btnBig = floatingView.findViewById<ImageButton>(R.id.btnTtsPlayPause)
            val btnHeader = floatingView.findViewById<ImageButton>(R.id.btnHeaderTts)

            if (speaking) {
                btnBig?.setImageResource(R.drawable.ic_tts_pause)
                btnBig?.setBackgroundResource(R.drawable.bg_hextech_tts_active)
                btnBig?.setColorFilter(Color.parseColor("#10B981"))

                btnHeader?.setImageResource(R.drawable.ic_tts_pause)
                btnHeader?.setColorFilter(Color.parseColor("#10B981"))
            } else {
                btnBig?.setImageResource(R.drawable.ic_tts_play)
                btnBig?.setBackgroundResource(R.drawable.bg_hextech_tts)
                btnBig?.setColorFilter(Color.parseColor("#00E5FF"))

                btnHeader?.setImageResource(R.drawable.ic_tts_play)
                btnHeader?.setColorFilter(Color.parseColor("#00E5FF"))
            }
        }
    }

    private fun captureScreenForVoiceCall(retryCount: Int) {
        val currentBase = baseUrl
        val currentTok = sessionToken
        if (currentBase.isNullOrBlank() || currentTok.isNullOrBlank()) {
            showVoiceStatusCard(
                badgeText = "SESIÓN REQUERIDA",
                titleText = "Inicia sesión primero",
                subtitleText = "Abre Drafting e inicia sesión para activar el chat de voz.",
                accentHex = "#F59E0B"
            )
            return
        }
        if (retryCount == 0) {
            showVoiceStatusCard(
                badgeText = "VOZ • GEMINI 2.5 FLASH",
                titleText = "Escaneando Draft...",
                subtitleText = "Recortando columna 1:1 y leyendo nombres exactos...",
                accentHex = "#38BDF8"
            )
        }
        try {
            if (syncVirtualDisplayOrientationIfNeeded() && retryCount < 3) {
                Handler(Looper.getMainLooper()).postDelayed({ captureScreenForVoiceCall(retryCount + 1) }, 220)
                return
            }
            val image = imageReader?.acquireLatestImage()
            if (image == null) {
                if (retryCount < 10) {
                    if (retryCount == 5) {
                        rebindVirtualDisplaySurface()
                    }
                    if (::floatingView.isInitialized) {
                        floatingView.invalidate()
                    }
                    Handler(Looper.getMainLooper()).postDelayed({ captureScreenForVoiceCall(retryCount + 1) }, 200)
                } else {
                    showVoiceStatusCard(
                        badgeText = "CAPTURA NO DISPONIBLE",
                        titleText = "No se pudo capturar pantalla",
                        subtitleText = "Reactiva la burbuja desde Drafting para renovar el permiso de captura.",
                        accentHex = "#EF4444"
                    )
                }
                return
            }
            val planes = image.planes
            if (planes.isEmpty()) {
                image.close()
                return
            }
            val buffer = planes[0].buffer
            val pixelStride = planes[0].pixelStride
            val rowStride = planes[0].rowStride
            val imgWidth = image.width
            val imgHeight = image.height
            val rowPadding = rowStride - pixelStride * imgWidth
            val bitmap = Bitmap.createBitmap(imgWidth + rowPadding / pixelStride, imgHeight, Bitmap.Config.ARGB_8888)
            bitmap.copyPixelsFromBuffer(buffer)
            image.close()

            val rawCropped = Bitmap.createBitmap(bitmap, 0, 0, imgWidth, imgHeight)
            bitmap.recycle()
            val cropped = trimLetterboxBars(rawCropped).also { if (it !== rawCropped) rawCropped.recycle() }

            triggerVoiceDraftSyncInBackground(cropped, fromCallButton = true)
            cropped.recycle()
        } catch (e: Throwable) {
            showVoiceStatusCard(
                badgeText = "ERROR DE CAPTURA",
                titleText = "Error escaneando draft",
                subtitleText = e.message ?: "Intenta nuevamente sobre la pantalla de selección.",
                accentHex = "#EF4444"
            )
        }
    }

    private fun triggerVoiceDraftSyncInBackground(sourceBitmap: Bitmap, fromCallButton: Boolean = false) {
        val currentBase = baseUrl ?: return
        val currentTok = sessionToken ?: return
        if (currentBase.isBlank() || currentTok.isBlank()) return
        if (VoiceCallManager.isConnected) return

        // Copia segura para no competir con el recycle() del bitmap principal del draft
        val safeCopy = try {
            sourceBitmap.copy(Bitmap.Config.ARGB_8888, false)
        } catch (_: Throwable) {
            null
        } ?: return

        thread(name = "DraftVoiceCropSync") {
            var cropBitmap: Bitmap? = null
            try {
                cropBitmap = VoiceDraftCropSync.cropAlliedRosterRegion(safeCopy)
                if (cropBitmap == null) {
                    if (fromCallButton) {
                        Handler(Looper.getMainLooper()).post {
                            showVoiceStatusCard(
                                badgeText = "RECORTE INVÁLIDO",
                                titleText = "No se pudo recortar el draft",
                                subtitleText = "Asegúrate de estar en horizontal sobre la pantalla de Draft de Wild Rift.",
                                accentHex = "#F59E0B"
                            )
                        }
                    }
                    return@thread
                }

                VoiceDraftCropSync.syncDraftCropAsync(
                    baseUrl = currentBase,
                    sessionToken = currentTok,
                    cropBitmap = cropBitmap
                ) { res ->
                    try {
                        if (cropBitmap != null && !cropBitmap.isRecycled) cropBitmap.recycle()
                    } catch (_: Throwable) {}
                    if (!res.ok) {
                        if (fromCallButton) {
                            Handler(Looper.getMainLooper()).post {
                                showVoiceStatusCard(
                                    badgeText = "ERROR DE SINCRONIZACIÓN",
                                    titleText = "No se pudo sincronizar",
                                    subtitleText = (res.error ?: "Error conectando con el servidor de voz").take(140),
                                    accentHex = "#EF4444"
                                )
                            }
                        }
                        return@syncDraftCropAsync
                    }
                    if (res.synced) {
                        // Coincidencia >= 90% confirmada: mostrar tarjetas individuales a la derecha al 100% con (Rechazar) (Conectar)
                        Handler(Looper.getMainLooper()).post {
                            floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer)?.visibility = View.GONE
                            for (peer in res.peers) {
                                voiceCardsOverlay?.showVerified100(res.roomId, peer)
                            }
                            if (res.peers.isEmpty()) {
                                showVoiceStatusCard(
                                    badgeText = "SALA SINCRONIZADA",
                                    titleText = "Esperando aliados",
                                    subtitleText = "Tu partida coincidió (≥80%). En cuanto un aliado capture, aparecerá su tarjeta.",
                                    accentHex = "#10B981"
                                )
                            }
                        }
                    } else if (res.waiting) {
                        VoiceCallManager.stagePendingRoom(
                            roomId = res.roomId,
                            livekitUrl = res.livekitUrl,
                            livekitToken = res.livekitToken,
                            baseUrl = currentBase,
                            sessionToken = currentTok
                        )
                        if (fromCallButton || res.matchedCount > 0) {
                            Handler(Looper.getMainLooper()).post {
                                // Mostrar tarjetas al 50% de opacidad (sin botones) de los aliados encontrados en BD
                                if (res.peers.isNotEmpty()) {
                                    floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer)?.visibility = View.GONE
                                    for (peer in res.peers) {
                                        voiceCardsOverlay?.showPreview50(res.roomId, peer)
                                    }
                                } else {
                                    val namesLine = if (res.detectedPlayers.isNotEmpty()) {
                                        "Leídos: ${res.detectedPlayers.joinToString(", ")}"
                                    } else {
                                        "Draft registrado en servidor."
                                    }
                                    showVoiceStatusCard(
                                        badgeText = "EN ESPERA • MATCH ≥80%",
                                        titleText = "Draft guardado",
                                        subtitleText = "Esperando captura de tus aliados...\n$namesLine",
                                        accentHex = "#10B981"
                                    )
                                }
                            }
                        }
                    }
                }
            } catch (e: Throwable) {
                try {
                    if (cropBitmap != null && !cropBitmap.isRecycled) cropBitmap.recycle()
                } catch (_: Throwable) {}
                if (fromCallButton) {
                    Handler(Looper.getMainLooper()).post {
                        showVoiceStatusCard(
                            badgeText = "ERROR INTERNO",
                            titleText = "Fallo al procesar captura",
                            subtitleText = (e.message ?: "Error inesperado").take(140),
                            accentHex = "#EF4444"
                        )
                    }
                }
            } finally {
                try {
                    if (!safeCopy.isRecycled) safeCopy.recycle()
                } catch (_: Throwable) {}
            }
        }
    }

    private fun showVoiceStatusCard(
        badgeText: String,
        titleText: String,
        subtitleText: String,
        accentHex: String
    ) {
        if (!::floatingView.isInitialized) return
        floatingView.visibility = View.VISIBLE
        floatingView.findViewById<ImageButton>(R.id.btnCollapsedBubble)?.visibility = View.GONE
        floatingView.findViewById<LinearLayout>(R.id.expandedContainer)?.visibility = View.VISIBLE

        val card = floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer) ?: return
        val dot = floatingView.findViewById<View>(R.id.voiceCardColorDot)
        val badge = floatingView.findViewById<TextView>(R.id.voiceCardBadge)
        val title = floatingView.findViewById<TextView>(R.id.voiceCardTitle)
        val subtitle = floatingView.findViewById<TextView>(R.id.voiceCardSubtitle)
        val peersContainer = floatingView.findViewById<LinearLayout>(R.id.voicePeersListContainer)
        val decisionRow = floatingView.findViewById<LinearLayout>(R.id.voiceDecisionRow)
        val activeRow = floatingView.findViewById<LinearLayout>(R.id.voiceActiveControlsRow)
        val btnReject = floatingView.findViewById<Button>(R.id.btnVoiceReject)
        val btnAccept = floatingView.findViewById<Button>(R.id.btnVoiceAccept)

        val color = Color.parseColor(accentHex)
        dot?.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(color)
        }
        badge?.text = badgeText
        badge?.setTextColor(color)
        title?.text = titleText
        subtitle?.text = subtitleText
        peersContainer?.removeAllViews()

        btnReject?.text = "Cerrar"
        btnAccept?.visibility = View.GONE
        decisionRow?.visibility = View.VISIBLE
        activeRow?.visibility = View.GONE
        card.visibility = View.VISIBLE
    }

    private fun colorHexForVoiceCard(colorCode: String): Pair<String, String> = when (colorCode.lowercase()) {
        "green" -> "#10B981" to "VERDE"
        "yellow" -> "#FACC15" to "AMARILLO"
        "orange" -> "#F97316" to "NARANJA"
        "red" -> "#EF4444" to "ROJO"
        else -> "#38BDF8" to "AZUL"
    }

    private fun promoteForegroundForVoiceCall() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
            VoiceCallManager.hasMicrophonePermission(applicationContext)
        ) {
            try {
                startForeground(
                    NOTIFICATION_ID,
                    buildNotification(),
                    android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION or
                        android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                )
            } catch (_: Throwable) {}
        }
    }

    private fun loadChampionIconBitmap(championName: String): Bitmap? {
        if (championName.isBlank()) return null
        val slug = championName.lowercase(Locale.ROOT)
            .replace("'", "")
            .replace(".", "")
            .replace(" ", "")
            .replace("-", "")
        if (slug.isBlank()) return null
        return try {
            assets.open("flutter_assets/assets/champions/$slug.webp").use { stream ->
                BitmapFactory.decodeStream(stream)
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun renderVoicePeersList(inActiveCall: Boolean) {
        if (!::floatingView.isInitialized) return
        val container = floatingView.findViewById<LinearLayout>(R.id.voicePeersListContainer) ?: return
        container.removeAllViews()

        for (peer in syncedVoicePeers.take(4)) {
            val (hex, _) = colorHexForVoiceCard(peer.cardColor)
            val peerColor = Color.parseColor(hex)

            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(8, 6, 8, 6)
                background = GradientDrawable().apply {
                    cornerRadius = 14f
                    setColor(Color.parseColor("#141C2B"))
                    setStroke(2, peerColor)
                }
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply { bottomMargin = 6 }
            }

            // Ícono circular del campeón (o círculo neutro si aún no ha elegido campeón)
            val iconBmp = loadChampionIconBitmap(peer.champion)
            val avatarSize = TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_DIP, 32f, resources.displayMetrics
            ).toInt()
            if (iconBmp != null) {
                val img = ImageView(this).apply {
                    layoutParams = LinearLayout.LayoutParams(avatarSize, avatarSize)
                    scaleType = ImageView.ScaleType.CENTER_CROP
                    setImageBitmap(iconBmp)
                    clipToOutline = true
                    background = GradientDrawable().apply {
                        shape = GradientDrawable.OVAL
                        setStroke(2, peerColor)
                    }
                }
                row.addView(img)
            } else {
                val placeholder = TextView(this).apply {
                    layoutParams = LinearLayout.LayoutParams(avatarSize, avatarSize)
                    gravity = Gravity.CENTER
                    text = peer.nickname.take(1).uppercase(Locale.ROOT)
                    setTextColor(Color.WHITE)
                    textSize = 12f
                    background = GradientDrawable().apply {
                        shape = GradientDrawable.OVAL
                        setColor(Color.parseColor("#1E293B"))
                        setStroke(2, peerColor)
                    }
                }
                row.addView(placeholder)
            }

            val infoCol = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                    marginStart = 8
                    marginEnd = 4
                }
            }
            val nameTv = TextView(this).apply {
                text = peer.nickname
                setTextColor(Color.WHITE)
                textSize = 12f
                maxLines = 1
            }
            val champLabel = peer.champion.ifBlank { "Sin campeón" }
            val roleLabel = if (peer.role.isNotBlank()) " • ${peer.role}" else ""
            val subTv = TextView(this).apply {
                text = "${peer.voicePoints} pts • $champLabel$roleLabel"
                setTextColor(peerColor)
                textSize = 10f
                maxLines = 1
            }
            infoCol.addView(nameTv)
            infoCol.addView(subTv)
            row.addView(infoCol)

            // Botón individual para rechazar (antes de llamada) o desconectar a este usuario (en llamada)
            val actionBtn = TextView(this).apply {
                text = "✕"
                setTextColor(Color.parseColor("#FCA5A5"))
                textSize = 12f
                gravity = Gravity.CENTER
                setPadding(14, 6, 14, 6)
                background = GradientDrawable().apply {
                    cornerRadius = 12f
                    setColor(Color.parseColor("#3F1D24"))
                }
                setOnClickListener {
                    if (inActiveCall && peer.userId.isNotBlank()) {
                        VoiceCallManager.disconnectPeerLocally(peer.userId)
                        Toast.makeText(
                            applicationContext,
                            "Desconectaste a ${peer.nickname} de tu llamada",
                            Toast.LENGTH_SHORT
                        ).show()
                    } else if (!inActiveCall && peer.userId.isNotBlank()) {
                        // Decisión manual del usuario antes de conectar: no escuchar a este jugador al entrar a la sala
                        VoiceCallManager.markPeerRejectedLocally(peer.userId)
                        Toast.makeText(
                            applicationContext,
                            "Rechazaste a ${peer.nickname} (no lo escucharás al conectar)",
                            Toast.LENGTH_SHORT
                        ).show()
                    }
                    syncedVoicePeers.removeAll { it.userId == peer.userId && it.nickname == peer.nickname }
                    if (syncedVoicePeers.isEmpty() && !inActiveCall) {
                        floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer)?.visibility = View.GONE
                    } else {
                        renderVoicePeersList(inActiveCall)
                    }
                }
            }
            row.addView(actionBtn)
            container.addView(row)
        }
    }

    private fun showVoiceConfirmationCard(
        peer: VoiceDraftCropSync.VoicePeerInfo?,
        syncResponse: VoiceDraftCropSync.DraftSyncResponse?,
        pendingRoomId: String
    ) {
        if (!::floatingView.isInitialized) return
        if (syncResponse != null) {
            VoiceCallManager.clearRejectedPeers()
            pendingVoiceCardSync = syncResponse
            syncedVoicePeers.clear()
            syncedVoicePeers.addAll(syncResponse.peers)
        } else if (peer != null) {
            if (syncedVoicePeers.none { it.userId == peer.userId && it.nickname == peer.nickname }) {
                syncedVoicePeers.add(peer)
            }
        }
        val leadPeer = peer ?: syncedVoicePeers.firstOrNull()
        pendingVoiceCardPeer = leadPeer

        floatingView.visibility = View.VISIBLE
        floatingView.findViewById<ImageButton>(R.id.btnCollapsedBubble)?.visibility = View.GONE
        floatingView.findViewById<LinearLayout>(R.id.expandedContainer)?.visibility = View.VISIBLE

        val card = floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer) ?: return
        val dot = floatingView.findViewById<View>(R.id.voiceCardColorDot)
        val badge = floatingView.findViewById<TextView>(R.id.voiceCardBadge)
        val title = floatingView.findViewById<TextView>(R.id.voiceCardTitle)
        val subtitle = floatingView.findViewById<TextView>(R.id.voiceCardSubtitle)
        val decisionRow = floatingView.findViewById<LinearLayout>(R.id.voiceDecisionRow)
        val activeRow = floatingView.findViewById<LinearLayout>(R.id.voiceActiveControlsRow)

        val (hex, label) = colorHexForVoiceCard(leadPeer?.cardColor ?: "blue")
        val parsedColor = Color.parseColor(hex)
        val dotDrawable = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(parsedColor)
        }
        dot?.background = dotDrawable
        badge?.text = "$label • ${leadPeer?.voicePoints ?: 80}/100 pts"
        badge?.setTextColor(parsedColor)

        val count = syncedVoicePeers.size
        title?.text = if (count > 1) {
            "$count aliados en tu Draft"
        } else {
            leadPeer?.nickname ?: "Aliado sincronizado"
        }
        subtitle?.text = "Misma partida confirmada (≥80%) • Elige si conectarte"

        renderVoicePeersList(inActiveCall = false)
        floatingView.findViewById<Button>(R.id.btnVoiceReject)?.text = "Rechazar"
        floatingView.findViewById<Button>(R.id.btnVoiceAccept)?.visibility = View.VISIBLE
        decisionRow?.visibility = View.VISIBLE
        activeRow?.visibility = View.GONE
        card.visibility = View.VISIBLE
    }

    private fun showActiveVoiceCallCard() {
        if (!::floatingView.isInitialized) return
        val card = floatingView.findViewById<LinearLayout>(R.id.voiceCardContainer) ?: return
        val title = floatingView.findViewById<TextView>(R.id.voiceCardTitle)
        val subtitle = floatingView.findViewById<TextView>(R.id.voiceCardSubtitle)
        val decisionRow = floatingView.findViewById<LinearLayout>(R.id.voiceDecisionRow)
        val activeRow = floatingView.findViewById<LinearLayout>(R.id.voiceActiveControlsRow)
        val btnMute = floatingView.findViewById<Button>(R.id.btnVoiceMute)

        title?.text = "Llamada de Voz Activa"
        val speaker = VoiceCallManager.currentSpeakerName
        subtitle?.text = if (speaker.isNotBlank()) "Hablando: $speaker" else "Toca ✕ para desconectar a un jugador o arrastra a X"
        btnMute?.text = if (VoiceCallManager.isMuted) "Activar Mic" else "Silenciar"
        renderVoicePeersList(inActiveCall = true)
        decisionRow?.visibility = View.GONE
        activeRow?.visibility = View.VISIBLE
        card.visibility = View.VISIBLE
    }

    private fun acceptPendingVoiceCall() {
        val currentBase = baseUrl ?: ""
        val currentTok = sessionToken ?: ""
        if (!VoiceCallManager.hasMicrophonePermission(applicationContext)) {
            showVoiceStatusCard(
                badgeText = "PERMISO DE MICRÓFONO",
                titleText = "Activa el micrófono",
                subtitleText = "Abre Chat de Voz en Drafting y acepta el permiso de micrófono para conectarte.",
                accentHex = "#F59E0B"
            )
            return
        }

        // Promocionar ForegroundService con MICROPHONE en Android 14+ antes de abrir LiveKit
        promoteForegroundForVoiceCall()

        val sync = pendingVoiceCardSync
        if (sync != null && sync.livekitConfigured && sync.livekitToken.isNotBlank()) {
            showVoiceStatusCard(
                badgeText = "CONECTANDO AUDIO",
                titleText = "Entrando a la llamada...",
                subtitleText = "Conectando con LiveKit SFU...",
                accentHex = "#10B981"
            )
            VoiceCallManager.connect(
                context = applicationContext,
                livekitUrl = sync.livekitUrl,
                livekitToken = sync.livekitToken,
                roomId = sync.roomId,
                baseUrl = currentBase,
                sessionToken = currentTok
            ) { ok, msg ->
                Handler(Looper.getMainLooper()).post {
                    if (ok) {
                        showActiveVoiceCallCard()
                    } else {
                        showVoiceStatusCard(
                            badgeText = "ERROR DE VOZ",
                            titleText = "No se pudo conectar",
                            subtitleText = msg.take(140),
                            accentHex = "#EF4444"
                        )
                    }
                }
            }
        } else if (VoiceCallManager.pendingRoomId.isNotBlank()) {
            showVoiceStatusCard(
                badgeText = "CONECTANDO AUDIO",
                titleText = "Entrando a la llamada...",
                subtitleText = "Conectando con LiveKit SFU...",
                accentHex = "#10B981"
            )
            VoiceCallManager.connectPendingIfMatches(applicationContext, VoiceCallManager.pendingRoomId) { ok, msg ->
                Handler(Looper.getMainLooper()).post {
                    if (ok) {
                        showActiveVoiceCallCard()
                    } else {
                        showVoiceStatusCard(
                            badgeText = "ERROR DE VOZ",
                            titleText = "No se pudo conectar",
                            subtitleText = msg.take(140),
                            accentHex = "#EF4444"
                        )
                    }
                }
            }
        } else {
            showVoiceStatusCard(
                badgeText = "LIVEKIT PENDIENTE",
                titleText = "Audio no disponible",
                subtitleText = "No se recibió token de LiveKit del servidor.",
                accentHex = "#F59E0B"
            )
        }
    }

    private fun submitVoicePairDecision(roomId: String, peer: VoiceDraftCropSync.VoicePeerInfo, action: String) {
        val currentBase = baseUrl ?: ""
        val currentTok = sessionToken ?: ""
        if (action == "reject") {
            VoiceCallManager.markPeerRejectedLocally(peer.userId)
        }
        VoiceDraftCropSync.submitPairDecisionAsync(
            baseUrl = currentBase,
            sessionToken = currentTok,
            roomId = roomId,
            targetUserId = peer.userId,
            action = action
        ) { res ->
            Handler(Looper.getMainLooper()).post {
                if (!res.ok) {
                    showVoiceStatusCard(
                        badgeText = "ERROR DE CONEXIÓN",
                        titleText = "No se pudo confirmar",
                        subtitleText = (res.error ?: "Error enviando decisión").take(140),
                        accentHex = "#EF4444"
                    )
                    return@post
                }
                if (res.rejected) {
                    VoiceCallManager.markPeerRejectedLocally(peer.userId)
                    voiceCardsOverlay?.removeCard(peer.userId)
                } else if (res.mutualAccepted) {
                    handleMutualPairConnected(
                        roomId = res.roomId,
                        peerUserId = peer.userId,
                        lkUrl = res.livekitUrl,
                        lkToken = res.livekitToken,
                        lkConfigured = res.livekitConfigured
                    )
                } else {
                    voiceCardsOverlay?.markWaitingForPeer(peer.userId)
                }
            }
        }
    }

    private fun handleMutualPairConnected(
        roomId: String,
        peerUserId: String,
        lkUrl: String,
        lkToken: String,
        lkConfigured: Boolean
    ) {
        VoiceCallManager.allowPeerAudio(peerUserId)
        voiceCardsOverlay?.markConnected(peerUserId)

        if (VoiceCallManager.isConnected && VoiceCallManager.activeRoomId == roomId) {
            return
        }
        if (!VoiceCallManager.hasMicrophonePermission(applicationContext)) {
            showVoiceStatusCard(
                badgeText = "PERMISO DE MICRÓFONO",
                titleText = "Activa el micrófono",
                subtitleText = "Abre Chat de Voz en Drafting y acepta el permiso de micrófono para hablar.",
                accentHex = "#F59E0B"
            )
            return
        }
        if (!lkConfigured || lkUrl.isBlank() || lkToken.isBlank()) {
            showVoiceStatusCard(
                badgeText = "LIVEKIT PENDIENTE",
                titleText = "Audio no disponible",
                subtitleText = "Falta configuración de LiveKit en el servidor.",
                accentHex = "#F59E0B"
            )
            return
        }

        promoteForegroundForVoiceCall()
        VoiceCallManager.connect(
            context = applicationContext,
            livekitUrl = lkUrl,
            livekitToken = lkToken,
            roomId = roomId,
            baseUrl = baseUrl ?: "",
            sessionToken = sessionToken ?: "",
            requireMutualAllow = true,
            initialAllowedPeerId = peerUserId
        ) { ok, msg ->
            Handler(Looper.getMainLooper()).post {
                if (!ok) {
                    showVoiceStatusCard(
                        badgeText = "ERROR DE VOZ",
                        titleText = "No se pudo abrir audio",
                        subtitleText = msg.take(140),
                        accentHex = "#EF4444"
                    )
                }
            }
        }
    }

    private fun updateVoiceOverlayButtons(connected: Boolean) {
        if (!::floatingView.isInitialized) return
        val btnVoice = floatingView.findViewById<ImageButton>(R.id.btnVoiceCall)
        btnVoice?.setColorFilter(Color.parseColor(if (connected) "#22C55E" else "#10B981"))
    }

    private fun showSpeakerCornerBadge(speakerName: String) {
        if (!::windowManager.isInitialized) return
        if (speakerCornerBadge == null) {
            val tv = TextView(this).apply {
                setTextColor(Color.WHITE)
                textSize = 11f
                setPadding(22, 10, 22, 10)
                background = GradientDrawable().apply {
                    cornerRadius = 24f
                    setColor(Color.parseColor("#CC090D16"))
                    setStroke(2, Color.parseColor("#10B981"))
                }
                setOnClickListener {
                    // Tocar el badge en esquina trae de vuelta las tarjetas / controles de llamada
                    hideSpeakerCornerBadge()
                    floatingView.visibility = View.VISIBLE
                    if (voiceCardsOverlay?.hasConnectedCards() == true) {
                        voiceCardsOverlay?.setVisible(true)
                    } else {
                        showActiveVoiceCallCard()
                    }
                }
            }
            val layoutFlag = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            } else {
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE
            }
            val lp = WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                layoutFlag,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
                PixelFormat.TRANSLUCENT
            ).apply {
                gravity = Gravity.TOP or Gravity.START
                x = 18
                y = 26
            }
            try {
                windowManager.addView(tv, lp)
                speakerCornerBadge = tv
            } catch (_: Throwable) {}
        }
        updateSpeakerCornerBadge(speakerName)
    }

    private fun updateSpeakerCornerBadge(speakerName: String) {
        val badge = speakerCornerBadge ?: return
        badge.text = if (speakerName.isNotBlank()) "🎙️ $speakerName" else "🎙️ En llamada"
    }

    private fun hideSpeakerCornerBadge() {
        val badge = speakerCornerBadge ?: return
        speakerCornerBadge = null
        try {
            windowManager.removeView(badge)
        } catch (_: Throwable) {}
    }

    override fun onDestroy() {
        super.onDestroy()
        stopAutoPickWatcher()
        VoiceSignalClient.onDraftPingReceived = null
        VoiceSignalClient.onPeerSyncedForCard = null
        VoiceSignalClient.onPairConnected = null
        VoiceSignalClient.onPairRejected = null
        VoiceSignalClient.onPairWaiting = null
        VoiceSignalClient.onParticipantLeft = null
        VoiceCallManager.onActiveSpeakerChanged = null
        VoiceCallManager.onCallStateChanged = null
        VoiceCallManager.onMuteChanged = null
        voiceCardsOverlay?.clearAll()
        voiceCardsOverlay = null
        hideSpeakerCornerBadge()
        VoiceSignalClient.disconnect()
        VoiceCallManager.disconnect(reason = "service_stopped")
        captureAttemptSeq.incrementAndGet()
        stopCaptureWaitAnimationImmediate()
        tierGridOverlay?.destroy()
        tierGridOverlay = null
        LocalLlmEngine.releaseModel()
        LocalBanVisionEngine.release()
        LocalVoiceEngine.release()
        stopTts()
        try {
            tts?.shutdown()
        } catch (_: Exception) {}
        tts = null
        try {
            getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE)
                .unregisterOnSharedPreferenceChangeListener(prefsListener)
        } catch (_: Exception) {}
        if (dismissOverlayView != null) {
            try {
                windowManager.removeView(dismissOverlayView)
            } catch (_: Exception) {}
            dismissOverlayView = null
        }
        if (::floatingView.isInitialized) {
            try {
                windowManager.removeView(floatingView)
            } catch (_: Exception) {}
        }
        virtualDisplay?.release()
        imageReader?.close()
        mediaProjection?.stop()

        sendResultToActivity("stopped", 999, "Service stopped")
    }
}
