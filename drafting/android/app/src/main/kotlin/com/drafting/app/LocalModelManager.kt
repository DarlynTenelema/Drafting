package com.drafting.app

import android.content.Context
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import kotlin.concurrent.thread

/**
 * Gestor de descarga On-Demand de Modelos Especialistas por Idioma (GGUF Q4_0).
 *
 * Arquitectura MoE por Idioma:
 *  - Cada idioma (`es`, `en`, `pt`, `fr`) tiene su propio modelo 0.5B Q4_0 (~335 MB)
 *    dedicado 100% a ese idioma (0% mezcla de idiomas, < 2 s en Helio G99).
 *  - El usuario solo descarga el modelo de su idioma activo. Al cambiar de idioma y
 *    descargar el nuevo, se elimina automáticamente el .gguf anterior para ahorrar espacio.
 */
object LocalModelManager {

    data class LanguageModelSpec(
        val lang: String,
        val filename: String,
        val displayName: String,
        val url: String,
        val sha256: String,
        val ready: Boolean
    )

    private const val HF_BASE_V3 = "https://huggingface.co/DarlynTenelema/model_draft_V3/resolve/main"
    private const val HF_BASE_V4 = "https://huggingface.co/DarlynTenelema/model_draft_V4/resolve/main"

    /**
     * Catálogo de especialistas por idioma.
     * - ES y EN ya operan en V4 (Agnóstico al Parche, `DarlynTenelema/model_draft_V4`).
     * - PT y FR permanecen seguros en V3 hasta entrenar sus variantes V4.
     */
    private val modelCatalog: Map<String, LanguageModelSpec> = mapOf(
        "es" to LanguageModelSpec(
            lang = "es",
            filename = "drafting_wr_local_v4_es_q4_0.gguf",
            displayName = "Drafting Local V4 ES (Q4_0)",
            url = "$HF_BASE_V4/drafting_wr_local_v4_es_q4_0.gguf",
            sha256 = "169289acbe0446c4482126bca3aa2f909368ceb252969678ff8ede573837b3fe",
            ready = true
        ),
        "en" to LanguageModelSpec(
            lang = "en",
            filename = "drafting_wr_local_v4_en_q4_0.gguf",
            displayName = "Drafting Local V4 EN (Q4_0)",
            url = "$HF_BASE_V4/drafting_wr_local_v4_en_q4_0.gguf",
            sha256 = "fef643e1ecc0db772ffca83ea612064f03513902264532b04752653d37b3fe39",
            ready = true
        ),
        "pt" to LanguageModelSpec(
            lang = "pt",
            filename = "drafting_wr_local_v3_pt_q4_0.gguf",
            displayName = "Drafting Local v3 PT (Q4_0)",
            url = "$HF_BASE_V3/drafting_wr_local_v3_pt_q4_0.gguf",
            sha256 = "bd93981d31c56ef386cfbd46d44a8d6b2d90e957fba82c1c075c66ccc5a9bddd",
            ready = true
        ),
        "fr" to LanguageModelSpec(
            lang = "fr",
            filename = "drafting_wr_local_v3_fr_q4_0.gguf",
            displayName = "Drafting Local v3 FR (Q4_0)",
            url = "$HF_BASE_V3/drafting_wr_local_v3_fr_q4_0.gguf",
            sha256 = "7b8eda5f7af80b9efb75711e5ea05f8b51baa68ce357c32d412a86d414b5140a",
            ready = true
        )
    )

    @Volatile
    var isDownloading: Boolean = false
        private set

    fun getActiveLanguage(context: Context): String {
        val raw = try {
            context.getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE)
                .getString("language", "es")
        } catch (_: Exception) {
            "es"
        }
        val code = (raw ?: "es").lowercase().take(2)
        return if (code in modelCatalog) code else "es"
    }

    fun getActiveSpec(context: Context, explicitLang: String? = null): LanguageModelSpec {
        val code = (explicitLang?.lowercase()?.take(2) ?: getActiveLanguage(context))
        val spec = modelCatalog[code]
        return if (spec != null && spec.ready) spec else modelCatalog.getValue("es")
    }

    fun getModelDir(context: Context): File {
        val dir = File(context.filesDir, "local_ai")
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    fun getModelFile(context: Context, explicitLang: String? = null): File {
        val spec = getActiveSpec(context, explicitLang)
        return File(getModelDir(context), spec.filename)
    }

    fun isModelDownloaded(context: Context, explicitLang: String? = null): Boolean {
        val f = getModelFile(context, explicitLang)
        return f.exists() && f.length() > 10 * 1024 * 1024L
    }

    fun getStatus(context: Context): Map<String, Any> {
        val spec = getActiveSpec(context)
        val f = File(getModelDir(context), spec.filename)
        val downloaded = f.exists() && f.length() > 10 * 1024 * 1024L
        val sizeMb = if (downloaded) f.length() / (1024.0 * 1024.0) else 0.0
        return mapOf(
            "isDownloaded" to downloaded,
            "isDownloading" to isDownloading,
            "sizeMb" to Math.round(sizeMb * 10.0) / 10.0,
            "modelName" to spec.displayName,
            "modelLang" to spec.lang,
            "modelPath" to if (downloaded) f.absolutePath else ""
        )
    }

    fun deleteModel(context: Context): Boolean {
        LocalLlmEngine.releaseModel()
        val dir = getModelDir(context)
        var ok = true
        dir.listFiles()?.forEach { f ->
            if (f.isFile && (f.name.endsWith(".gguf") || f.name.endsWith(".part"))) {
                if (!f.delete()) ok = false
            }
        }
        return ok
    }

    fun downloadModelAsync(
        context: Context,
        customUrl: String? = null,
        expectedSha256: String? = null,
        explicitLang: String? = null,
        onProgress: (Int) -> Unit,
        onComplete: (Boolean, String) -> Unit
    ) {
        if (isDownloading) {
            onComplete(false, "Ya hay una descarga en curso.")
            return
        }
        val spec = getActiveSpec(context, explicitLang)
        val urlStr = (customUrl?.takeIf { it.isNotBlank() } ?: spec.url).trim()
        if (urlStr.isEmpty()) {
            onComplete(false, "URL del modelo GGUF aún no configurada.")
            return
        }
        val shaTarget = (expectedSha256?.takeIf { it.isNotBlank() } ?: spec.sha256).trim().lowercase()

        isDownloading = true
        thread(name = "LocalModelDownloader") {
            var conn: HttpURLConnection? = null
            val partFile = File(getModelDir(context), "${spec.filename}.part")
            val finalFile = File(getModelDir(context), spec.filename)
            try {
                var currentUrl = urlStr
                var hops = 0
                while (true) {
                    conn = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                        requestMethod = "GET"
                        connectTimeout = 20_000
                        readTimeout = 60_000
                        instanceFollowRedirects = false
                        setRequestProperty("User-Agent", "DraftingAndroid/1.0")
                    }
                    val code = conn.responseCode
                    if (code in listOf(301, 302, 303, 307, 308)) {
                        val location = conn.getHeaderField("Location")
                            ?: throw IllegalStateException("Redirección sin Location (HTTP $code)")
                        conn.disconnect()
                        currentUrl = URL(URL(currentUrl), location).toString()
                        hops++
                        if (hops > 6) throw IllegalStateException("Demasiadas redirecciones al descargar modelo")
                        continue
                    }
                    if (code !in 200..299) {
                        throw IllegalStateException("HTTP $code al descargar modelo")
                    }
                    break
                }
                val activeConn = conn
                val totalBytes = activeConn.contentLengthLong
                val digest = MessageDigest.getInstance("SHA-256")
                var downloadedBytes = 0L
                var lastPct = -1

                activeConn.inputStream.use { input ->
                    FileOutputStream(partFile).use { out ->
                        val buf = ByteArray(64 * 1024)
                        while (true) {
                            val read = input.read(buf)
                            if (read <= 0) break
                            out.write(buf, 0, read)
                            digest.update(buf, 0, read)
                            downloadedBytes += read
                            if (totalBytes > 0) {
                                val pct = ((downloadedBytes * 100L) / totalBytes).toInt().coerceIn(0, 100)
                                if (pct != lastPct) {
                                    lastPct = pct
                                    onProgress(pct)
                                }
                            }
                        }
                    }
                }

                if (shaTarget.isNotEmpty()) {
                    val actualSha = digest.digest().joinToString("") { "%02x".format(it) }
                    if (actualSha != shaTarget) {
                        partFile.delete()
                        throw SecurityException("Verificación SHA-256 fallida")
                    }
                }

                LocalLlmEngine.releaseModel()
                if (finalFile.exists()) finalFile.delete()
                if (!partFile.renameTo(finalFile)) {
                    throw IllegalStateException("No se pudo guardar el archivo del modelo")
                }
                // Limpiar versiones u otros idiomas .gguf anteriores para no ocupar espacio extra
                getModelDir(context).listFiles()?.forEach { old ->
                    if (old.isFile && old.name.endsWith(".gguf") && old.name != spec.filename) {
                        old.delete()
                    }
                }
                onProgress(100)
                onComplete(true, finalFile.absolutePath)
            } catch (e: Exception) {
                partFile.delete()
                onComplete(false, e.message ?: "Error descargando modelo local")
            } finally {
                conn?.disconnect()
                isDownloading = false
            }
        }
    }
}
