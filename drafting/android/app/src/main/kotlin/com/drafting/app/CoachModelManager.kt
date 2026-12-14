package com.drafting.app

import android.content.Context
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.Locale
import kotlin.concurrent.thread

/**
 * Gestor de Descarga On-Demand por Idioma Especialista exclusivo de Aureon Coach.
 *
 * Totalmente separado de LocalModelManager (Draft V3):
 *  - Vive en `filesDir/local_ai_coach/` (jamás toca los archivos del Draft).
 *  - Cada idioma (`es`, `en`, `pt`, `fr`) tiene su propio especialista dedicado en Q4_0
 *    (más rápido en ARM Helio G99 y sin errores por mezcla de idiomas).
 *  - Al descargar un nuevo idioma, elimina automáticamente el `.gguf` anterior del Coach
 *    para no duplicar espacio en el celular.
 */
object CoachModelManager {

    data class CoachLanguageSpec(
        val lang: String,
        val filename: String,
        val displayName: String,
        val url: String,
        val sha256: String,
        val ready: Boolean
    )

    private const val HF_BASE = "https://huggingface.co/DarlynTenelema/model_draft_V3/resolve/main"

    /**
     * Catálogo de especialistas de Aureon por idioma (mismo sistema que Index / LocalModelManager).
     * - Prioridad V3: Español (`es`) primero, luego Inglés (`en`).
     * - Cuando entrenes y subas `wr_coach_local_v3_es_q4_0.gguf` y `wr_coach_local_v3_en_q4_0.gguf`
     *   a Hugging Face, actualiza su `filename`, `url`, `sha256` y `ready = true`.
     */
    private val modelCatalog: Map<String, CoachLanguageSpec> = mapOf(
        "es" to CoachLanguageSpec(
            lang = "es",
            filename = "wr_coach_local_v3_es_q4_0.gguf",
            displayName = "Aureon Coach ES (V3)",
            url = "$HF_BASE/wr_coach_local_v3_es_q4_0.gguf",
            sha256 = "6b629bf053876d13610a0aa6e63ceb61ea7fb3740cc50e177122f5352c909339",
            ready = true
        ),
        "en" to CoachLanguageSpec(
            lang = "en",
            filename = "wr_coach_local_v3_en_q4_0.gguf",
            displayName = "Aureon Coach EN (V3)",
            url = "$HF_BASE/wr_coach_local_v3_en_q4_0.gguf",
            sha256 = "b2a94b5b6744f1e6e7846733b6c72da68667ba5452e937a915441ed1e4c046e6",
            ready = true
        ),
        "pt" to CoachLanguageSpec(
            lang = "pt",
            filename = "wr_coach_local_v3_pt_q4_0.gguf",
            displayName = "Aureon Coach PT (V3 Q4_0)",
            url = "$HF_BASE/wr_coach_local_v3_pt_q4_0.gguf",
            sha256 = "",
            ready = false
        ),
        "fr" to CoachLanguageSpec(
            lang = "fr",
            filename = "wr_coach_local_v3_fr_q4_0.gguf",
            displayName = "Aureon Coach FR (V3 Q4_0)",
            url = "$HF_BASE/wr_coach_local_v3_fr_q4_0.gguf",
            sha256 = "",
            ready = false
        )
    )

    @Volatile
    var isDownloading: Boolean = false
        private set

    /**
     * Detecta el idioma óptimo para el usuario igual que Index (`LocalModelManager`):
     * 1) Preferencia explícita en `drafting_prefs["language"]`
     * 2) Si aún no está definida, detecta automáticamente el idioma del dispositivo (`Locale.getDefault()`).
     * 3) Fallback seguro a `"es"` (o `"en"` si está listo y coincide).
     */
    fun getActiveLanguage(context: Context): String {
        val saved = try {
            context.getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE)
                .getString("language", null)
        } catch (_: Exception) {
            null
        }
        val raw = if (!saved.isNullOrBlank()) saved else Locale.getDefault().language
        val code = (raw ?: "es").lowercase().take(2)
        return if (code in modelCatalog) code else "es"
    }

    fun getActiveSpec(context: Context, explicitLang: String? = null): CoachLanguageSpec {
        val code = (explicitLang?.lowercase()?.take(2) ?: getActiveLanguage(context))
        val spec = modelCatalog[code]
        return if (spec != null && spec.ready) spec else modelCatalog.getValue("es")
    }

    fun getModelDir(context: Context): File {
        val dir = File(context.filesDir, "local_ai_coach")
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    fun getModelFile(context: Context, explicitLang: String? = null): File {
        val spec = getActiveSpec(context, explicitLang)
        return File(getModelDir(context), spec.filename)
    }

    fun isModelDownloaded(context: Context, explicitLang: String? = null): Boolean {
        val f = getModelFile(context, explicitLang)
        return f.exists() && f.length() > 50L * 1024L * 1024L
    }

    fun getStatus(context: Context): Map<String, Any> {
        val spec = getActiveSpec(context)
        val f = File(getModelDir(context), spec.filename)
        val downloaded = f.exists() && f.length() > 50L * 1024L * 1024L
        val sizeMb = if (downloaded) f.length() / (1024.0 * 1024.0) else 0.0
        return mapOf(
            "isDownloaded" to downloaded,
            "isDownloading" to isDownloading,
            "sizeMb" to Math.round(sizeMb * 10.0) / 10.0,
            "modelName" to spec.displayName,
            "modelLang" to spec.lang,
            "modelPath" to if (downloaded) f.absolutePath else "",
            "defaultUrl" to spec.url
        )
    }

    fun deleteModel(context: Context): Boolean {
        CoachLlmEngine.releaseModel()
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
            onComplete(false, "Ya hay una descarga de Aureon en curso.")
            return
        }
        val spec = getActiveSpec(context, explicitLang)
        val urlStr = (customUrl?.takeIf { it.isNotBlank() } ?: spec.url).trim()
        val shaExpected = (expectedSha256?.takeIf { it.isNotBlank() } ?: spec.sha256)
            .trim()
            .lowercase()

        isDownloading = true
        thread(name = "CoachModelDownload") {
            val dir = getModelDir(context)
            val tmpFile = File(dir, "${spec.filename}.part")
            val finalFile = File(dir, spec.filename)
            var conn: HttpURLConnection? = null
            try {
                if (tmpFile.exists()) tmpFile.delete()
                conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 20_000
                    readTimeout = 45_000
                    instanceFollowRedirects = true
                    setRequestProperty("User-Agent", "DraftingAureon/2.0")
                }
                val code = conn.responseCode
                if (code !in 200..299) {
                    throw IllegalStateException("HTTP $code al descargar ${spec.displayName}.")
                }

                val totalBytes = conn.contentLengthLong
                val digest = MessageDigest.getInstance("SHA-256")
                var downloaded = 0L
                var lastPct = -1

                conn.inputStream.use { input ->
                    FileOutputStream(tmpFile).use { output ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            val read = input.read(buffer)
                            if (read <= 0) break
                            output.write(buffer, 0, read)
                            digest.update(buffer, 0, read)
                            downloaded += read
                            if (totalBytes > 0) {
                                val pct = ((downloaded * 100L) / totalBytes).toInt().coerceIn(0, 100)
                                if (pct != lastPct) {
                                    lastPct = pct
                                    onProgress(pct)
                                }
                            }
                        }
                        output.flush()
                    }
                }

                if (downloaded < 50L * 1024L * 1024L) {
                    tmpFile.delete()
                    throw IllegalStateException("Archivo descargado demasiado pequeño.")
                }

                if (shaExpected.isNotEmpty()) {
                    val actualSha = digest.digest().joinToString("") { "%02x".format(it) }
                    if (actualSha != shaExpected) {
                        tmpFile.delete()
                        throw IllegalStateException("SHA-256 no coincide. Archivo corrupto.")
                    }
                }

                // Limpiar otros idiomas previos del Coach para ahorrar espacio
                CoachLlmEngine.releaseModel()
                dir.listFiles()?.forEach { old ->
                    if (old.isFile && old.name.endsWith(".gguf") && old.name != spec.filename) {
                        old.delete()
                    }
                }

                if (finalFile.exists()) finalFile.delete()
                if (!tmpFile.renameTo(finalFile)) {
                    throw IllegalStateException("No se pudo guardar el archivo final de Aureon.")
                }

                onProgress(100)
                onComplete(true, "${spec.displayName} descargado y verificado.")
            } catch (e: Throwable) {
                try {
                    tmpFile.delete()
                } catch (_: Exception) {}
                onComplete(false, e.message ?: "Error descargando Aureon.")
            } finally {
                try {
                    conn?.disconnect()
                } catch (_: Exception) {}
                isDownloading = false
            }
        }
    }
}
