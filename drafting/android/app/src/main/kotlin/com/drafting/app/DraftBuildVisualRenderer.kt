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
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.text.Normalizer
import kotlin.concurrent.thread

/**
 * Renderizador visual simple (sin pestañas ni pantallas nuevas) dentro de `messageContainer`:
 *  - Arriba (inmediato): íconos de Runas + Objetos Core + 4 Situacionales por amenaza enemiga.
 *  - Abajo (en paralelo): texto de Estrategia (dónde brilla, a quién atacar/ayudar, early y late).
 */
object DraftBuildVisualRenderer {

    private val bitmapCache = LruCache<String, Bitmap>(120)
    private var manifestLoaded = false
    private var loadedOtaManifestRaw = ""
    private val itemAssets = HashMap<String, String>()
    private val runeAssets = HashMap<String, String>()
    private val otaItemUrls = HashMap<String, String>()
    private val otaRuneUrls = HashMap<String, String>()
    private val otaChampUrls = HashMap<String, String>()
    private val pendingOtaDownloads = HashSet<String>()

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
        if (!manifestLoaded) {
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
            } catch (_: Exception) {
            }
            manifestLoaded = true
        }

        // Sincronizar íconos nuevos publicados vía OTA por el MCP (descargados por Flutter)
        try {
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val otaRaw = prefs.getString("flutter.wr_icon_manifest_ota_json", "")?.trim().orEmpty()
            if (otaRaw.isNotEmpty() && otaRaw != loadedOtaManifestRaw) {
                val obj = JSONObject(otaRaw)
                otaItemUrls.clear()
                otaRuneUrls.clear()
                otaChampUrls.clear()
                obj.optJSONObject("items")?.let { o ->
                    for (k in o.keys()) otaItemUrls[normalizeKey(k)] = o.optString(k)
                }
                obj.optJSONObject("runes")?.let { o ->
                    for (k in o.keys()) otaRuneUrls[normalizeKey(k)] = o.optString(k)
                }
                obj.optJSONObject("champions")?.let { o ->
                    for (k in o.keys()) otaChampUrls[normalizeKey(k)] = o.optString(k)
                }
                loadedOtaManifestRaw = otaRaw
            }
        } catch (_: Exception) {
        }
    }

    private fun loadOtaCachedBitmap(context: Context, relPath: String): Bitmap? {
        if (relPath.isBlank()) return null
        val cacheKey = "ota:$relPath"
        bitmapCache.get(cacheKey)?.let { if (!it.isRecycled) return it }
        val safeName = relPath.replace(Regex("[^a-zA-Z0-9._-]"), "_")
        val dir = File(context.filesDir, "wr_ota_icons")
        val file = File(dir, safeName)
        if (file.exists() && file.length() > 16) {
            return try {
                val bmp = BitmapFactory.decodeFile(file.absolutePath)
                if (bmp != null) bitmapCache.put(cacheKey, bmp)
                bmp
            } catch (_: Exception) {
                null
            }
        }
        // Prefetch asíncrono en segundo plano para próximas capturas
        synchronized(pendingOtaDownloads) {
            if (pendingOtaDownloads.contains(relPath)) return null
            pendingOtaDownloads.add(relPath)
        }
        val baseUrl = context.getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE)
            .getString("base_url", null)?.trim()?.trimEnd('/')
            ?.takeIf { it.isNotEmpty() } ?: BuildConfig.BASE_URL.trimEnd('/')
        if (baseUrl.isNotEmpty()) {
            thread(name = "OtaIconPrefetch") {
                var conn: HttpURLConnection? = null
                try {
                    val fullUrl = if (relPath.startsWith("http")) relPath else "$baseUrl$relPath"
                    conn = (URL(fullUrl).openConnection() as HttpURLConnection).apply {
                        connectTimeout = 5000
                        readTimeout = 8000
                    }
                    if (conn.responseCode in 200..299) {
                        val bytes = conn.inputStream.use { it.readBytes() }
                        if (bytes.size > 16) {
                            dir.mkdirs()
                            file.writeBytes(bytes)
                        }
                    }
                } catch (_: Exception) {
                } finally {
                    try { conn?.disconnect() } catch (_: Exception) {}
                    synchronized(pendingOtaDownloads) { pendingOtaDownloads.remove(relPath) }
                }
            }
        }
        return null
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

    private val itemAliases = mapOf(
        "botas blindadas" to "grebas de metal",
        "cota de espinas" to "malla de espinas",
        "placa del hombre muerto" to "coraza del muerto",
        "corazon helado" to "corazon de hielo",
        "recordatorio mortal" to "recordatorio letal",
        "tridente oceanico" to "tridente de oceanida",
        "velo de la banshee" to "velo del hada de la muerte",
        "rostro espiritual" to "rookern kaenico",
        "creador de grietas" to "creagrietas",
        "fuerza de la trinidad" to "fuerza de trinidad",
        "ultimo suspiro" to "ultimas palabras"
    )

    private fun findAsset(map: Map<String, String>, rawName: String): String? {
        val rawKey = normalizeKey(rawName)
        val key = itemAliases[rawKey] ?: rawKey
        map[key]?.let { return it }
        for ((k, path) in map) {
            if (k.length >= 5 && (key.contains(k) || k.contains(key))) return path
        }
        return null
    }

    fun invalidateOtaCache() {
        bitmapCache.evictAll()
        loadedOtaManifestRaw = ""
    }

    private fun loadV4DiskIcon(context: Context, category: String, slug: String): Bitmap? {
        val file = V4KnowledgeStore.findIconFile(context, category, slug) ?: return null
        val cacheKey = "v4:$category:$slug"
        bitmapCache.get(cacheKey)?.let { if (!it.isRecycled) return it }
        return try {
            val bmp = BitmapFactory.decodeFile(file.absolutePath)
            if (bmp != null) bitmapCache.put(cacheKey, bmp)
            bmp
        } catch (_: Exception) {
            null
        }
    }

    private fun loadItemBitmap(context: Context, name: String): Bitmap? {
        ensureManifest(context)
        loadV4DiskIcon(context, "items", normalizeKey(name).replace(" ", "_"))?.let { return it }
        findAsset(itemAssets, name)?.let { loadAssetBitmap(context, it)?.let { bmp -> return bmp } }
        return findAsset(otaItemUrls, name)?.let { loadOtaCachedBitmap(context, it) }
    }

    private fun loadRuneBitmap(context: Context, name: String): Bitmap? {
        ensureManifest(context)
        loadV4DiskIcon(context, "runes", normalizeKey(name).replace(" ", "_"))?.let { return it }
        findAsset(runeAssets, name)?.let { loadAssetBitmap(context, it)?.let { bmp -> return bmp } }
        return findAsset(otaRuneUrls, name)?.let { loadOtaCachedBitmap(context, it) }
    }

    private fun loadChampBitmap(context: Context, name: String): Bitmap? {
        ensureManifest(context)
        loadV4DiskIcon(context, "champions", champSlug(name))?.let { return it }
        loadAssetBitmap(context, "flutter_assets/assets/champions/${champSlug(name)}.webp")?.let { return it }
        return findAsset(otaChampUrls, name)?.let { loadOtaCachedBitmap(context, it) }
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

        // Aviso honesto si algún slot no se pudo identificar con certeza (cero invención)
        if (loadout.unidentifiedNotes.isNotEmpty()) {
            container.addView(TextView(context).apply {
                text = "⚠️ " + loadout.unidentifiedNotes.joinToString(" • ")
                setTextColor(Color.parseColor("#FDE68A"))
                textSize = 10.5f
                setPadding(dp(context, 8), dp(context, 6), dp(context, 8), dp(context, 6))
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply { bottomMargin = dp(context, 6) }
                background = roundedBg(context, "#29200E", "#F59E0B", 6)
            })
        }

        // 1. RUNAS (se muestran en Pantallas 2 y 3; se ocultan en Pantalla de Carga porque ya no se pueden cambiar)
        if (loadout.showRunes && loadout.runes.isNotEmpty()) {
            addHeader(context, container, "RUNAS • ${loadout.myPick.uppercase()}", "#C89B3C")
            addIconRow(context, container, loadout.runes, isRune = true)
        } else if (!loadout.showRunes) {
            addHeader(context, container, "PANTALLA DE CARGA • SOLO OBJETOS (RUNAS FIJADAS)", "#94A3B8")
        }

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

                // 2 cuadritos de objetos counter (con respaldo de texto si un ícono OTA aún no descargó)
                val sz = dp(context, 34)
                for (itName in sc.items.take(2)) {
                    val bmp = loadItemBitmap(context, itName)
                    if (bmp != null) {
                        row.addView(ImageView(context).apply {
                            layoutParams = LinearLayout.LayoutParams(sz, sz).apply { marginStart = dp(context, 5) }
                            scaleType = ImageView.ScaleType.CENTER_CROP
                            background = roundedBg(context, "#1B2434", "#C89B3C", 5)
                            setPadding(dp(context, 1), dp(context, 1), dp(context, 1), dp(context, 1))
                            contentDescription = itName
                            setImageBitmap(bmp)
                        })
                    } else {
                        row.addView(TextView(context).apply {
                            layoutParams = LinearLayout.LayoutParams(sz, sz).apply { marginStart = dp(context, 5) }
                            gravity = Gravity.CENTER
                            text = itName.split(" ").take(2).joinToString("\n").take(10)
                            setTextColor(Color.parseColor("#E2E8F0"))
                            textSize = 7f
                            maxLines = 2
                            background = roundedBg(context, "#1B2434", "#C89B3C", 5)
                            setPadding(dp(context, 2), dp(context, 2), dp(context, 2), dp(context, 2))
                        })
                    }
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
