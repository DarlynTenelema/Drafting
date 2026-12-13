package com.drafting.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.util.LruCache
import android.util.TypedValue
import android.view.Gravity
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import org.json.JSONObject
import java.text.Normalizer

/**
 * Renderizador visual simple (sin pestañas ni pantallas nuevas) dentro de `messageContainer`:
 *  - Arriba (inmediato): íconos de Runas + Objetos Core + 4 Situacionales por amenaza enemiga.
 *  - Abajo (en paralelo): texto de Estrategia (dónde brilla, a quién atacar/ayudar, early y late).
 */
object DraftBuildVisualRenderer {

    private val bitmapCache = LruCache<String, Bitmap>(120)
    private var manifestLoaded = false
    private val itemAssets = HashMap<String, String>()
    private val runeAssets = HashMap<String, String>()

    private fun dp(context: Context, value: Int): Int {
        return TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            context.resources.displayMetrics
        ).toInt()
    }

    private fun normalizeKey(raw: String): String {
        val nfkd = Normalizer.normalize(raw.lowercase().trim(), Normalizer.Form.NFD)
        return nfkd.replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")
            .replace(Regex("[^a-z0-9 ]+"), " ")
            .replace(Regex("\\s+"), " ")
            .trim()
    }

    private fun champSlug(name: String): String {
        val nfkd = Normalizer.normalize(name.lowercase().trim(), Normalizer.Form.NFD)
        return nfkd.replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")
            .replace(Regex("[^a-z0-9]+"), "")
    }

    private fun ensureManifest(context: Context) {
        if (manifestLoaded) return
        try {
            val text = context.assets.open("icons/icon_manifest.json").bufferedReader().use { it.readText() }
            val obj = JSONObject(text)
            obj.optJSONObject("items")?.let { itemsObj ->
                val keys = itemsObj.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    itemAssets[k] = itemsObj.optString(k)
                }
            }
            obj.optJSONObject("runes")?.let { runesObj ->
                val keys = runesObj.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    runeAssets[k] = runesObj.optString(k)
                }
            }
            manifestLoaded = true
        } catch (_: Exception) {
            manifestLoaded = true
        }
    }

    private fun loadAssetBitmap(context: Context, assetPath: String): Bitmap? {
        if (assetPath.isBlank()) return null
        bitmapCache.get(assetPath)?.let { if (!it.isRecycled) return it }
        return try {
            context.assets.open(assetPath).use { stream ->
                val bmp = BitmapFactory.decodeStream(stream)
                if (bmp != null) bitmapCache.put(assetPath, bmp)
                bmp
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun findAsset(map: Map<String, String>, rawName: String): String? {
        val key = normalizeKey(rawName)
        map[key]?.let { return it }
        for ((k, path) in map) {
            if (k.length >= 5 && (key.contains(k) || k.contains(key))) return path
        }
        return null
    }

    private fun loadItemBitmap(context: Context, name: String): Bitmap? {
        ensureManifest(context)
        return findAsset(itemAssets, name)?.let { loadAssetBitmap(context, it) }
    }

    private fun loadRuneBitmap(context: Context, name: String): Bitmap? {
        ensureManifest(context)
        return findAsset(runeAssets, name)?.let { loadAssetBitmap(context, it) }
    }

    private fun loadChampBitmap(context: Context, name: String): Bitmap? {
        return loadAssetBitmap(context, "flutter_assets/assets/champions/${champSlug(name)}.webp")
    }

    private fun roundedBg(context: Context, fillHex: String, strokeHex: String, radiusDp: Int): GradientDrawable {
        return GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(context, radiusDp).toFloat()
            setColor(Color.parseColor(fillHex))
            setStroke(dp(context, 1), Color.parseColor(strokeHex))
        }
    }

    fun render(
        context: Context,
        container: LinearLayout,
        loadout: DraftMathEngine.VisualLoadoutResult,
        strategyText: String?,
        isStrategyLoading: Boolean
    ) {
        container.removeAllViews()

        // 1. RUNAS (5 íconos circulares)
        addHeader(context, container, "RUNAS • ${loadout.myPick.uppercase()}", "#C89B3C")
        addIconRow(context, container, loadout.runes, isRune = true)

        // 2. OBJETOS CORE (5 cuadritos)
        addHeader(context, container, "OBJETOS CORE", "#00E5FF")
        addIconRow(context, container, loadout.coreItems, isRune = false)

        // 3. SITUACIONALES (4 casos según qué rival se fedee)
        if (loadout.situationalCases.isNotEmpty()) {
            addHeader(context, container, "SITUACIONALES (SI SE FEDEA)", "#FF6E41")
            for (sc in loadout.situationalCases) {
                val row = LinearLayout(context).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    layoutParams = LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT,
                        LinearLayout.LayoutParams.WRAP_CONTENT
                    ).apply { bottomMargin = dp(context, 5) }
                    setPadding(dp(context, 6), dp(context, 5), dp(context, 6), dp(context, 5))
                    background = roundedBg(context, "#141B27", "#334155", 6)
                }

                // Foto del enemigo amenaza
                row.addView(ImageView(context).apply {
                    layoutParams = LinearLayout.LayoutParams(dp(context, 32), dp(context, 32)).apply {
                        marginEnd = dp(context, 6)
                    }
                    scaleType = ImageView.ScaleType.CENTER_CROP
                    background = roundedBg(context, "#2A161A", "#EF4444", 5)
                    setPadding(dp(context, 1), dp(context, 1), dp(context, 1), dp(context, 1))
                    loadChampBitmap(context, sc.threatChamp)?.let { setImageBitmap(it) }
                })

                // Nombre del rival + rol
                row.addView(TextView(context).apply {
                    text = sc.threatLabel
                    setTextColor(Color.parseColor("#FCA5A5"))
                    textSize = 10.5f
                    setTypeface(null, Typeface.BOLD)
                    maxLines = 1
                    ellipsize = TextUtils.TruncateAt.END
                    layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
                })

                // 2 cuadritos de objetos counter
                val sz = dp(context, 34)
                for (itName in sc.items.take(2)) {
                    row.addView(ImageView(context).apply {
                        layoutParams = LinearLayout.LayoutParams(sz, sz).apply { marginStart = dp(context, 5) }
                        scaleType = ImageView.ScaleType.CENTER_CROP
                        background = roundedBg(context, "#1B2434", "#C89B3C", 5)
                        setPadding(dp(context, 1), dp(context, 1), dp(context, 1), dp(context, 1))
                        contentDescription = itName
                        loadItemBitmap(context, itName)?.let { setImageBitmap(it) }
                    })
                }
                container.addView(row)
            }
        }

        // 4. ESTRATEGIA (se carga en paralelo mientras armas tus runas)
        addHeader(context, container, "ESTRATEGIA DE PARTIDA", "#38BDF8")
        if (isStrategyLoading && strategyText.isNullOrBlank()) {
            val loadingRow = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(context, 8), dp(context, 8), dp(context, 8), dp(context, 8))
                background = roundedBg(context, "#111824", "#2D3748", 6)
            }
            loadingRow.addView(ProgressBar(context).apply {
                layoutParams = LinearLayout.LayoutParams(dp(context, 20), dp(context, 20)).apply {
                    marginEnd = dp(context, 8)
                }
            })
            loadingRow.addView(TextView(context).apply {
                text = "Pensando estrategia para ${loadout.myPick}..."
                setTextColor(Color.parseColor("#CBD5E1"))
                textSize = 11f
            })
            container.addView(loadingRow)
        } else {
            container.addView(TextView(context).apply {
                text = strategyText?.takeIf { it.isNotBlank() } ?: loadout.offlineGuide
                setTextColor(Color.WHITE)
                textSize = 11.5f
                setLineSpacing(dp(context, 2).toFloat(), 1.0f)
                setPadding(dp(context, 8), dp(context, 8), dp(context, 8), dp(context, 8))
                background = roundedBg(context, "#111824", "#2D3748", 6)
            })
        }
    }

    private fun addHeader(context: Context, container: LinearLayout, textStr: String, colorHex: String) {
        container.addView(TextView(context).apply {
            text = textStr
            setTextColor(Color.parseColor(colorHex))
            textSize = 10f
            setTypeface(null, Typeface.BOLD)
            setPadding(0, dp(context, 6), 0, dp(context, 4))
        })
    }

    private fun addIconRow(context: Context, container: LinearLayout, names: List<String>, isRune: Boolean) {
        val row = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { bottomMargin = dp(context, 4) }
        }
        val sz = dp(context, 46)
        for (name in names) {
            val col = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER_HORIZONTAL
                layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                    marginEnd = dp(context, 3)
                }
            }
            col.addView(ImageView(context).apply {
                layoutParams = LinearLayout.LayoutParams(sz, sz)
                scaleType = ImageView.ScaleType.CENTER_CROP
                background = roundedBg(
                    context,
                    "#1B2434",
                    if (isRune) "#C89B3C" else "#38BDF8",
                    if (isRune) 23 else 6
                )
                setPadding(dp(context, 2), dp(context, 2), dp(context, 2), dp(context, 2))
                contentDescription = name
                val bmp = if (isRune) loadRuneBitmap(context, name) else loadItemBitmap(context, name)
                if (bmp != null) setImageBitmap(bmp)
            })
            row.addView(col)
        }
        container.addView(row)
    }
}
