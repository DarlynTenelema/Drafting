package com.drafting.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.PixelFormat
import android.graphics.RectF
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.DisplayMetrics
import android.view.Gravity
import android.view.View
import android.view.WindowManager

/**
 * Capa transparente click-through (FLAG_NOT_TOUCHABLE) que pinta los badges PNG de Tier
 * (S+, S, A+, A, B, C, D) directamente en la esquina superior derecha de cada campeón
 * disponible en la grilla central 5x4 de Wild Rift.
 *
 * No bloquea ningún toque sobre el juego y se oculta al instante al elegir campeón o pulsar Botón 2.
 */
class TierGridOverlayController(
    private val context: Context,
    private val windowManager: WindowManager
) {
    data class BadgePlacement(
        val champion: String,
        val tier: String,
        val normLabelCx: Float,
        val normLabelCy: Float
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val tierBitmaps = HashMap<String, Bitmap>()
    private var overlayView: TierOverlayCanvasView? = null
    private var attached = false
    private val autoHideRunnable = Runnable { clear() }

    fun isVisible(): Boolean = attached

    private fun getTierBitmap(tier: String): Bitmap? {
        val key = tier.uppercase()
        tierBitmaps[key]?.let { if (!it.isRecycled) return it }
        val file = when (key) {
            "S+" -> "tier_s_plus.png"
            "S" -> "tier_s.png"
            "A+" -> "tier_a_plus.png"
            "A" -> "tier_a.png"
            "B" -> "tier_b.png"
            "C" -> "tier_c.png"
            else -> "tier_d.png"
        }
        return try {
            context.assets.open("icons/tiers/$file").use { stream ->
                val bmp = BitmapFactory.decodeStream(stream)
                if (bmp != null) tierBitmaps[key] = bmp
                bmp
            }
        } catch (_: Exception) {
            null
        }
    }

    fun showBadges(placements: List<BadgePlacement>, autoHideDelayMs: Long = 5000L) {
        mainHandler.post {
            mainHandler.removeCallbacks(autoHideRunnable)
            if (placements.isEmpty()) {
                clear()
                return@post
            }
            if (overlayView == null) {
                overlayView = TierOverlayCanvasView(context)
            }
            overlayView?.updatePlacements(placements)
            if (!attached) {
                val typeFlag = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
                } else {
                    @Suppress("DEPRECATION")
                    WindowManager.LayoutParams.TYPE_PHONE
                }
                val dm = DisplayMetrics()
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay.getRealMetrics(dm)

                val params = WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT,
                    WindowManager.LayoutParams.MATCH_PARENT,
                    typeFlag,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                        WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                        WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                        WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                    PixelFormat.TRANSLUCENT
                ).apply {
                    gravity = Gravity.TOP or Gravity.START
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        layoutInDisplayCutoutMode =
                            WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
                    }
                }
                try {
                    windowManager.addView(overlayView, params)
                    attached = true
                } catch (_: Exception) {
                    attached = false
                }
            } else {
                overlayView?.invalidate()
            }
            if (attached && autoHideDelayMs > 0L) {
                mainHandler.postDelayed(autoHideRunnable, autoHideDelayMs)
            }
        }
    }

    fun clear() {
        mainHandler.post {
            mainHandler.removeCallbacks(autoHideRunnable)
            if (attached && overlayView != null) {
                try {
                    windowManager.removeView(overlayView)
                } catch (_: Exception) {}
                attached = false
            }
        }
    }

    fun destroy() {
        clear()
        tierBitmaps.values.forEach { bmp ->
            try {
                if (!bmp.isRecycled) bmp.recycle()
            } catch (_: Exception) {}
        }
        tierBitmaps.clear()
        overlayView = null
    }

    private inner class TierOverlayCanvasView(ctx: Context) : View(ctx) {
        private var items: List<BadgePlacement> = emptyList()
        private val dstRect = RectF()

        fun updatePlacements(newItems: List<BadgePlacement>) {
            items = newItems
            invalidate()
        }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            if (items.isEmpty() || width <= 0 || height <= 0) return

            val w = width.toFloat()
            val h = height.toFloat()
            // Tamaño compacto del badge proporcional a la altura de pantalla (~4.6% de h)
            val badgeSize = (h * 0.046f).coerceIn(26f, 64f)
            val half = badgeSize / 2f

            for (item in items) {
                val bmp = getTierBitmap(item.tier) ?: continue
                if (bmp.isRecycled) continue

                // El nombre del campeón está justo debajo del cuadrado del retrato en Wild Rift:
                // La esquina superior derecha del retrato queda a +2.3% en X y -10.8% en Y desde el texto.
                val bx = (item.normLabelCx * w) + (w * 0.023f)
                val by = (item.normLabelCy * h) - (h * 0.108f)

                dstRect.set(bx - half, by - half, bx + half, by + half)
                canvas.drawBitmap(bmp, null, dstRect, null)
            }
        }
    }
}
