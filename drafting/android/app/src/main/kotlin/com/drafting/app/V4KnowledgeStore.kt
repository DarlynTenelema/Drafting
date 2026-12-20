package com.drafting.app

import android.content.Context
import android.util.Log
import org.json.JSONObject
import java.io.File
import java.util.concurrent.ConcurrentHashMap

/**
 * Almacén compartido en disco para el árbol de conocimiento V4 (`filesDir/v4_knowledge/`).
 *
 * Flutter (`V4KnowledgeSyncService`) descarga aquí únicamente los archivos cuyo `sha256`
 * cambió en `manifest.json` (JSONs por ramas, embeddings ONNX e íconos nuevos), evitando
 * saturar `SharedPreferences` y permitiendo lectura instantánea 100% offline desde Kotlin.
 */
object V4KnowledgeStore {

    private const val TAG = "V4KnowledgeStore"
    private const val DIR_NAME = "v4_knowledge"
    private const val MANIFEST_FILE = "manifest.json"

    private val jsonCache = ConcurrentHashMap<String, JSONObject>()

    @Volatile
    private var cachedManifest: JSONObject? = null

    fun getRootDir(context: Context): File {
        val dir = File(context.applicationContext.filesDir, DIR_NAME)
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    fun getFile(context: Context, relPath: String): File {
        val clean = relPath.trimStart('/').replace('\\', '/')
        return File(getRootDir(context), clean)
    }

    fun hasFile(context: Context, relPath: String): Boolean {
        val f = getFile(context, relPath)
        return f.exists() && f.isFile && f.length() > 0L
    }

    fun readText(context: Context, relPath: String): String? {
        val clean = relPath.trimStart('/').replace('\\', '/')
        val f = getFile(context, clean)
        if (f.exists() && f.isFile && f.length() > 0L) {
            try {
                return f.readText(Charsets.UTF_8)
            } catch (e: Exception) {
                Log.w(TAG, "Error leyendo OTA $clean: ${e.message}")
            }
        }
        // Fallback 100% offline al seed empaquetado en `assets/v4/`
        return try {
            context.applicationContext.assets.open("v4/$clean").bufferedReader(Charsets.UTF_8).use { it.readText() }
        } catch (_: Exception) {
            null
        }
    }

    fun readJson(context: Context, relPath: String): JSONObject? {
        jsonCache[relPath]?.let { return it }
        val text = readText(context, relPath) ?: return null
        return try {
            val obj = JSONObject(text)
            jsonCache[relPath] = obj
            obj
        } catch (e: Exception) {
            Log.w(TAG, "JSON inválido en $relPath: ${e.message}")
            null
        }
    }

    fun getManifest(context: Context): JSONObject? {
        cachedManifest?.let { return it }
        val obj = readJson(context, MANIFEST_FILE) ?: return null
        cachedManifest = obj
        return obj
    }

    fun getPatchVersion(context: Context): String {
        return getManifest(context)?.optString("patch", "")?.trim().orEmpty()
    }

    /**
     * Devuelve el archivo de embeddings neuronales OTA (`vision/wr_champ_embeddings.bin`) si existe y es válido.
     */
    fun getVisionEmbeddingsFile(context: Context): File? {
        val f = getFile(context, "vision/wr_champ_embeddings.bin")
        return if (f.exists() && f.isFile && f.length() > 1024L) f else null
    }

    /**
     * Busca un ícono pre-descargado en disco por el sincronizador V4 (`icons/{category}/{slug}.*`).
     */
    fun findIconFile(context: Context, category: String, slug: String): File? {
        if (slug.isBlank()) return null
        val iconsDir = File(getRootDir(context), "icons/$category")
        if (!iconsDir.exists()) return null
        for (ext in listOf("webp", "png", "jpg")) {
            val candidate = File(iconsDir, "$slug.$ext")
            if (candidate.exists() && candidate.length() > 16L) {
                return candidate
            }
        }
        return null
    }

    fun invalidate() {
        jsonCache.clear()
        cachedManifest = null
    }
}
