package com.drafting.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.net.HttpURLConnection
import java.net.URL
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import kotlin.concurrent.thread

/**
 * Overlay independiente a la derecha de la pantalla para las tarjetas individuales de jugadores
 * (separado de los botones flotantes de la izquierda para que moverlos jamás desacomode las tarjetas).
 *
 * Estados de cada tarjeta:
 *  - PREVIEW_50:   Opacidad 50%, SIN botones (cuando el jugador A capturó y esperamos la captura de B; expira a los 90s).
 *  - VERIFIED_100: Opacidad 100%, CON botones (Rechazar) (Conectar) tras confirmar coincidencia >= 90%.
 *  - WAITING_PEER: Opacidad 100%, este usuario ya pulsó Conectar y espera a que el otro también pulse Conectar.
 *  - CONNECTED:    Opacidad 100%, ambos pulsaron Conectar -> audio mutuo activo con control individual ✕.
 */
class VoiceCardsOverlayController(
    private val context: Context,
    private val windowManager: WindowManager,
    private val onAcceptClicked: (roomId: String, peer: VoiceDraftCropSync.VoicePeerInfo) -> Unit,
    private val onRejectClicked: (roomId: String, peer: VoiceDraftCropSync.VoicePeerInfo) -> Unit,
    private val onDisconnectPeerClicked: (roomId: String, peer: VoiceDraftCropSync.VoicePeerInfo) -> Unit,
    private val onToggleMuteClicked: () -> Boolean,
    private val onHideCardsClicked: () -> Unit,
    private val onHangupAllClicked: () -> Unit
) {

    enum class CardStage {
        PREVIEW_50,
        VERIFIED_100,
        WAITING_PEER,
        CONNECTED
    }

    data class CardEntry(
        val roomId: String,
        val peer: VoiceDraftCropSync.VoicePeerInfo,
        var stage: CardStage,
        var peerWantsToConnect: Boolean = false,
        var expiresAtMs: Long = 0L
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val cards = LinkedHashMap<String, CardEntry>() // key = peer.userId (fallback nickname)
    private var rootOverlay: LinearLayout? = null
    private var controlsBar: LinearLayout? = null
    private var cardsListContainer: LinearLayout? = null
    private var isAttached = false

    companion object {
        private const val PREVIEW_TTL_MS = 90_000L
        private val avatarCache = ConcurrentHashMap<String, Bitmap>()
    }

    private fun dp(v: Int): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), context.resources.displayMetrics
    ).toInt()

    private fun keyFor(peer: VoiceDraftCropSync.VoicePeerInfo): String =
        peer.userId.ifBlank { peer.nickname }

    private fun colorForConduct(code: String): Pair<Int, String> = when (code.lowercase(Locale.ROOT)) {
        "green" -> Color.parseColor("#10B981") to "Verde"
        "yellow" -> Color.parseColor("#FACC15") to "Amarillo"
        "orange" -> Color.parseColor("#F97316") to "Naranja"
        "red" -> Color.parseColor("#EF4444") to "Rojo"
        else -> Color.parseColor("#38BDF8") to "Azul"
    }

    fun showPreview50(roomId: String, host: VoiceDraftCropSync.VoicePeerInfo) {
        mainHandler.post {
            val k = keyFor(host)
            val existing = cards[k]
            // No degradar una tarjeta que ya fue verificada al 100% o conectada
            if (existing != null && existing.stage != CardStage.PREVIEW_50) return@post

            cards[k] = CardEntry(
                roomId = roomId,
                peer = host,
                stage = CardStage.PREVIEW_50,
                expiresAtMs = System.currentTimeMillis() + PREVIEW_TTL_MS
            )
            schedulePreviewExpiry(k, PREVIEW_TTL_MS)
            render()
        }
    }

    fun showVerified100(roomId: String, peer: VoiceDraftCropSync.VoicePeerInfo) {
        mainHandler.post {
            val k = keyFor(peer)
            val existing = cards[k]
            val nextStage = if (existing?.stage == CardStage.CONNECTED || existing?.stage == CardStage.WAITING_PEER) {
                existing.stage
            } else {
                CardStage.VERIFIED_100
            }
            cards[k] = CardEntry(
                roomId = roomId,
                peer = peer,
                stage = nextStage,
                peerWantsToConnect = existing?.peerWantsToConnect ?: false,
                expiresAtMs = 0L
            )
            render()
        }
    }

    fun markWaitingForPeer(peerUserId: String) {
        mainHandler.post {
            val entry = cards[peerUserId] ?: return@post
            if (entry.stage != CardStage.CONNECTED) {
                entry.stage = CardStage.WAITING_PEER
                render()
            }
        }
    }

    fun markPeerWantsToConnect(peerUserId: String) {
        mainHandler.post {
            val entry = cards[peerUserId] ?: return@post
            entry.peerWantsToConnect = true
            render()
        }
    }

    fun markConnected(peerUserId: String) {
        mainHandler.post {
            val entry = cards[peerUserId] ?: return@post
            entry.stage = CardStage.CONNECTED
            render()
        }
    }

    fun removeCard(peerUserId: String) {
        mainHandler.post {
            if (cards.remove(peerUserId) != null) {
                render()
            }
        }
    }

    fun clearAll() {
        mainHandler.post {
            cards.clear()
            detachIfAttached()
        }
    }

    fun setVisible(visible: Boolean) {
        mainHandler.post {
            if (!visible) {
                rootOverlay?.visibility = View.GONE
            } else if (cards.isNotEmpty()) {
                ensureAttached()
                rootOverlay?.visibility = View.VISIBLE
            }
        }
    }

    fun hasConnectedCards(): Boolean = cards.values.any { it.stage == CardStage.CONNECTED }

    fun hasAnyCards(): Boolean = cards.isNotEmpty()

    fun isVisible(): Boolean = isAttached && rootOverlay?.visibility == View.VISIBLE

    private fun schedulePreviewExpiry(key: String, delayMs: Long) {
        mainHandler.postDelayed({
            val entry = cards[key] ?: return@postDelayed
            if (entry.stage == CardStage.PREVIEW_50 && System.currentTimeMillis() >= entry.expiresAtMs - 500L) {
                cards.remove(key)
                render()
            }
        }, delayMs)
    }

    private fun ensureAttached() {
        if (isAttached && rootOverlay != null) return

        val root = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.END
        }

        // Barra compacta superior (solo visible cuando hay al menos 1 llamada conectada)
        val bar = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(8), dp(5), dp(8), dp(5))
            background = GradientDrawable().apply {
                cornerRadius = dp(12).toFloat()
                setColor(Color.parseColor("#E60B1220"))
                setStroke(dp(1), Color.parseColor("#10B981"))
            }
            visibility = View.GONE
            layoutParams = LinearLayout.LayoutParams(dp(224), LinearLayout.LayoutParams.WRAP_CONTENT).apply {
                bottomMargin = dp(6)
            }
        }
        root.addView(bar)

        val maxScrollHeight = (context.resources.displayMetrics.heightPixels * 0.72f).toInt().coerceAtLeast(dp(180))
        val scroll = ScrollView(context).apply {
            isVerticalScrollBarEnabled = false
            layoutParams = LinearLayout.LayoutParams(
                dp(224),
                LinearLayout.LayoutParams.WRAP_CONTENT
            )
        }
        val list = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            )
        }
        scroll.addView(list)
        // Limitar altura máxima para no tapar controles de Wild Rift en horizontal
        root.addView(scroll, LinearLayout.LayoutParams(dp(224), LinearLayout.LayoutParams.WRAP_CONTENT).apply {
            height = LinearLayout.LayoutParams.WRAP_CONTENT
        })
        scroll.addOnLayoutChangeListener { v, _, top, _, bottom, _, _, _, _ ->
            if (bottom - top > maxScrollHeight) {
                val lp = v.layoutParams
                if (lp.height != maxScrollHeight) {
                    lp.height = maxScrollHeight
                    v.layoutParams = lp
                }
            }
        }

        val layoutFlag = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }

        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            layoutFlag,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            x = dp(12)
            y = dp(18)
        }

        try {
            windowManager.addView(root, params)
            rootOverlay = root
            controlsBar = bar
            cardsListContainer = list
            isAttached = true
        } catch (_: Throwable) {}
    }

    private fun detachIfAttached() {
        val view = rootOverlay ?: return
        rootOverlay = null
        controlsBar = null
        cardsListContainer = null
        isAttached = false
        try {
            windowManager.removeView(view)
        } catch (_: Throwable) {}
    }

    private fun render() {
        if (cards.isEmpty()) {
            detachIfAttached()
            return
        }
        ensureAttached()
        val container = cardsListContainer ?: return
        val bar = controlsBar
        container.removeAllViews()

        val anyConnected = hasConnectedCards()
        if (bar != null) {
            if (anyConnected) {
                renderControlsBar(bar)
                bar.visibility = View.VISIBLE
            } else {
                bar.visibility = View.GONE
            }
        }

        for (entry in cards.values) {
            container.addView(buildCardView(entry))
        }
        rootOverlay?.visibility = View.VISIBLE
    }

    private fun renderControlsBar(bar: LinearLayout) {
        bar.removeAllViews()

        fun miniBtn(label: String, bgHex: String, textHex: String, onClick: () -> Unit): TextView {
            return TextView(context).apply {
                text = label
                setTextColor(Color.parseColor(textHex))
                textSize = 10.5f
                setTypeface(null, Typeface.BOLD)
                gravity = Gravity.CENTER
                setPadding(dp(8), dp(5), dp(8), dp(5))
                background = GradientDrawable().apply {
                    cornerRadius = dp(8).toFloat()
                    setColor(Color.parseColor(bgHex))
                }
                layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                    marginEnd = dp(4)
                }
                setOnClickListener { onClick() }
            }
        }

        val muteLabel = if (VoiceCallManager.isMuted) "Mic Off" else "Silenciar"
        bar.addView(miniBtn(muteLabel, "#1E293B", "#F8FAFC") {
            onToggleMuteClicked()
            render()
        })
        bar.addView(miniBtn("Ocultar", "#1E293B", "#FACC15") {
            setVisible(false)
            onHideCardsClicked()
        })
        bar.addView(miniBtn("Colgar", "#7F1D1D", "#FECACA") {
            onHangupAllClicked()
        }.apply {
            (layoutParams as LinearLayout.LayoutParams).marginEnd = 0
        })
    }

    private fun buildCardView(entry: CardEntry): View {
        val (accentColor, colorLabel) = colorForConduct(entry.peer.cardColor)
        val isPreview = entry.stage == CardStage.PREVIEW_50

        val card = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(10), dp(8), dp(10), dp(8))
            alpha = if (isPreview) 0.50f else 1.0f
            background = GradientDrawable().apply {
                cornerRadius = dp(14).toFloat()
                setColor(Color.parseColor("#E60F172A"))
                setStroke(dp(2), accentColor)
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { bottomMargin = dp(8) }
        }

        // Fila superior: [Avatar circular de cuenta] {Nickname} + estado
        val topRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }

        val avatarSize = dp(34)
        val avatarView = buildAccountAvatarView(entry.peer, avatarSize, accentColor)
        topRow.addView(avatarView)

        val textCol = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginStart = dp(8)
            }
        }
        val nameTv = TextView(context).apply {
            text = entry.peer.nickname
            setTextColor(Color.WHITE)
            textSize = 13f
            setTypeface(null, Typeface.BOLD)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        val statusText = when (entry.stage) {
            CardStage.PREVIEW_50 -> "$colorLabel (${entry.peer.voicePoints}) • Captura para confirmar"
            CardStage.VERIFIED_100 -> if (entry.peerWantsToConnect) {
                "$colorLabel (${entry.peer.voicePoints}) • ¡Quiere conectar!"
            } else {
                "$colorLabel (${entry.peer.voicePoints}) • Misma partida"
            }
            CardStage.WAITING_PEER -> "Esperando que ${entry.peer.nickname} acepte..."
            CardStage.CONNECTED -> "🎙️ Conectado • $colorLabel"
        }
        val subTv = TextView(context).apply {
            text = statusText
            setTextColor(accentColor)
            textSize = 10f
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        textCol.addView(nameTv)
        textCol.addView(subTv)
        topRow.addView(textCol)

        // En estado CONNECTED o PREVIEW_50 permitir descartar/desconectar con un toque en ✕
        if (entry.stage == CardStage.CONNECTED || entry.stage == CardStage.PREVIEW_50) {
            val closeBtn = TextView(context).apply {
                text = "✕"
                setTextColor(Color.parseColor("#FCA5A5"))
                textSize = 11f
                gravity = Gravity.CENTER
                setPadding(dp(7), dp(3), dp(7), dp(3))
                background = GradientDrawable().apply {
                    cornerRadius = dp(8).toFloat()
                    setColor(Color.parseColor("#3F1D24"))
                }
                setOnClickListener {
                    if (entry.stage == CardStage.CONNECTED) {
                        onDisconnectPeerClicked(entry.roomId, entry.peer)
                    }
                    removeCard(keyFor(entry.peer))
                }
            }
            topRow.addView(closeBtn)
        }

        card.addView(topRow)

        // Botones (Rechazar) (Conectar) SOLO cuando la tarjeta está verificada al 100% o esperando
        if (entry.stage == CardStage.VERIFIED_100 || entry.stage == CardStage.WAITING_PEER) {
            val btnRow = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply { topMargin = dp(8) }
            }

            val btnReject = Button(context).apply {
                text = "Rechazar"
                isAllCaps = false
                setTextColor(Color.parseColor("#F8FAFC"))
                textSize = 11f
                setPadding(0, 0, 0, 0)
                background = GradientDrawable().apply {
                    cornerRadius = dp(8).toFloat()
                    setColor(Color.parseColor("#334155"))
                }
                layoutParams = LinearLayout.LayoutParams(0, dp(30), 1f).apply {
                    marginEnd = dp(6)
                }
                setOnClickListener {
                    onRejectClicked(entry.roomId, entry.peer)
                    removeCard(keyFor(entry.peer))
                }
            }

            val isWaiting = entry.stage == CardStage.WAITING_PEER
            val btnAccept = Button(context).apply {
                text = if (isWaiting) "Esperando..." else "Conectar"
                isAllCaps = false
                isEnabled = !isWaiting
                setTextColor(if (isWaiting) Color.parseColor("#94A3B8") else Color.parseColor("#04120B"))
                setTypeface(null, Typeface.BOLD)
                textSize = 11f
                setPadding(0, 0, 0, 0)
                background = GradientDrawable().apply {
                    cornerRadius = dp(8).toFloat()
                    setColor(Color.parseColor(if (isWaiting) "#1E293B" else "#10B981"))
                }
                layoutParams = LinearLayout.LayoutParams(0, dp(30), 1.15f)
                setOnClickListener {
                    markWaitingForPeer(keyFor(entry.peer))
                    onAcceptClicked(entry.roomId, entry.peer)
                }
            }

            btnRow.addView(btnReject)
            btnRow.addView(btnAccept)
            card.addView(btnRow)
        }

        return card
    }

    private fun buildAccountAvatarView(
        peer: VoiceDraftCropSync.VoicePeerInfo,
        sizePx: Int,
        borderColor: Int
    ): View {
        val url = peer.profilePic.trim()
        val cached = if (url.startsWith("http")) avatarCache[url] else null
        if (cached != null && !cached.isRecycled) {
            return ImageView(context).apply {
                layoutParams = LinearLayout.LayoutParams(sizePx, sizePx)
                scaleType = ImageView.ScaleType.CENTER_CROP
                setImageBitmap(cached)
                clipToOutline = true
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setStroke(dp(2), borderColor)
                }
            }
        }

        if (url.startsWith("http")) {
            loadAvatarAsync(url)
        }

        return TextView(context).apply {
            layoutParams = LinearLayout.LayoutParams(sizePx, sizePx)
            gravity = Gravity.CENTER
            text = peer.nickname.take(1).uppercase(Locale.ROOT).ifEmpty { "?" }
            setTextColor(Color.WHITE)
            setTypeface(null, Typeface.BOLD)
            textSize = 13f
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#1E293B"))
                setStroke(dp(2), borderColor)
            }
        }
    }

    private fun loadAvatarAsync(urlStr: String) {
        if (avatarCache.containsKey(urlStr)) return
        thread(name = "VoiceAvatarFetch") {
            var conn: HttpURLConnection? = null
            try {
                conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 5_000
                    readTimeout = 5_000
                    instanceFollowRedirects = true
                }
                if (conn.responseCode in 200..299) {
                    val bmp = conn.inputStream.use { BitmapFactory.decodeStream(it) }
                    if (bmp != null) {
                        avatarCache[urlStr] = bmp
                        mainHandler.post { render() }
                    }
                }
            } catch (_: Throwable) {
            } finally {
                conn?.disconnect()
            }
        }
    }
}
