package com.drafting.app

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.DataInputStream
import java.nio.FloatBuffer
import kotlin.math.exp
import kotlin.math.sqrt

/**
 * Capa D (V4 — Embeddings Neuronales OTA + Fallback Clasificador ONNX).
 *
 * Arquitectura actualizable sin re-compilar el APK:
 *  - Modo Primario (Embeddings OTA):
 *      * Encoder fijo `assets/mnv3s_feat_fp16.onnx` (MobileNetV3-Small, entrada [1, 3, 224, 224] -> [1, 1024]).
 *      * Tabla de prototipos Int8 cargada desde `V4KnowledgeStore` (`filesDir/v4_knowledge/vision/wr_champ_embeddings.bin`)
 *        con respaldo automático en `assets/wr_champ_embeddings.bin`.
 *      * Al salir un campeón nuevo (ej. Aphelios, Sejuani, Rek'Sai), basta actualizar el `.bin` por OTA
 *        en `website/data/v4/vision/wr_champ_embeddings.bin` para reconocerlo en bans y hovers sin tocar el APK.
 *      * Filtro rápido `isEmptySlot()` omite slots vacíos antes de ejecutar ONNX para ahorrar CPU.
 *  - Modo Fallback Seguro:
 *      * Si falta el encoder de embeddings o el `.bin`, usa automáticamente `assets/wr_champ_classifier.onnx`.
 */
object LocalBanVisionEngine {

    private const val TAG = "LocalBanVision"

    // Modo Primario: Embeddings OTA
    private const val EMBED_MODEL_ASSET = "mnv3s_feat_fp16.onnx"
    private const val EMBED_BIN_ASSET = "wr_champ_embeddings.bin"
    private const val EMBED_IMG_SIZE = 224

    // Modo Fallback: Clasificador cerrado V3
    private const val CLASSIFIER_MODEL_ASSET = "wr_champ_classifier.onnx"
    private const val CLASSIFIER_LABELS_ASSET = "wr_vision_labels.json"
    private const val CLASSIFIER_IMG_SIZE = 96
    private const val EMPTY_LABEL = "EMPTY"

    private const val MIN_PROB_BAN = 0.55f
    private const val MIN_PROB_PICK = 0.55f

    private val MEAN = floatArrayOf(0.485f, 0.456f, 0.406f)
    private val STD = floatArrayOf(0.229f, 0.224f, 0.225f)

    // Coordenadas relativas por defecto (sobrescribibles desde el header del .bin OTA)
    @Volatile private var leftBanCx = floatArrayOf(0.070f, 0.104f, 0.140f, 0.175f, 0.210f)
    @Volatile private var rightBanCx = floatArrayOf(0.788f, 0.823f, 0.858f, 0.893f, 0.928f)
    @Volatile private var banCy = 0.052f
    @Volatile private var banRH = 0.032f

    @Volatile private var leftPickCx = 0.114f
    @Volatile private var rightPickCx = 0.916f
    @Volatile private var pickCy = floatArrayOf(0.188f, 0.326f, 0.464f, 0.602f, 0.740f)
    @Volatile private var pickRH = 0.052f

    @Volatile private var minCosineBan = 0.56f
    @Volatile private var minMarginBan = 0.035f
    @Volatile private var minCosinePick = 0.58f
    @Volatile private var minMarginPick = 0.040f

    data class NeuralDraftScan(
        val bans: List<String> = emptyList(),
        val topLeft: List<String> = emptyList(),
        val topRight: List<String> = emptyList(),
        val leftPicks: Map<Int, String> = emptyMap(),
        val rightPicks: Map<Int, String> = emptyMap(),
        val latencyMs: Long = 0L
    )

    private enum class EngineMode { NONE, EMBEDDINGS_OTA, CLASSIFIER_FALLBACK }

    @Volatile private var mode: EngineMode = EngineMode.NONE
    @Volatile private var loadedEmbeddingsStamp: Long = -1L

    private var ortEnv: OrtEnvironment? = null
    private var ortSession: OrtSession? = null
    private var inputName: String = "image"

    // Estado del modo Embeddings OTA
    private var protoNames: List<String> = emptyList()
    private var protoDim: Int = 0
    private var protoVectors: FloatArray = FloatArray(0) // [count * dim] L2-normalizados

    // Estado del modo Clasificador Fallback
    private var classifierLabels: List<String> = emptyList()

    @Synchronized
    fun ensureLoaded(context: Context) {
        if (mode == EngineMode.EMBEDDINGS_OTA && ortSession != null && protoNames.isNotEmpty()) {
            reloadEmbeddingsIfUpdated(context)
            return
        }
        if (mode == EngineMode.CLASSIFIER_FALLBACK && ortSession != null && classifierLabels.isNotEmpty()) {
            return
        }

        // 1. Intentar modo primario: Embeddings OTA (mnv3s_feat_fp16.onnx + wr_champ_embeddings.bin)
        if (tryLoadEmbeddingsMode(context)) {
            return
        }

        // 2. Respaldo seguro: Clasificador cerrado V3
        tryLoadClassifierFallback(context)
    }

    /**
     * Recarga únicamente la tabla binaria de embeddings si el sincronizador OTA V4 descargó
     * una versión más reciente en `filesDir/v4_knowledge/vision/wr_champ_embeddings.bin`.
     */
    @Synchronized
    fun reloadEmbeddingsIfUpdated(context: Context) {
        val otaFile = V4KnowledgeStore.getVisionEmbeddingsFile(context) ?: return
        val stamp = otaFile.lastModified() * 31L + otaFile.length()
        if (stamp == loadedEmbeddingsStamp && protoNames.isNotEmpty()) return
        try {
            val bytes = otaFile.readBytes()
            if (parseEmbeddingsBin(bytes)) {
                loadedEmbeddingsStamp = stamp
                Log.i(TAG, "Embeddings OTA recargados (${protoNames.size} prototipos, ${bytes.size / 1024} KB)")
            }
        } catch (e: Throwable) {
            Log.w(TAG, "No se pudo recargar embeddings OTA: ${e.message}")
        }
    }

    private fun tryLoadEmbeddingsMode(context: Context): Boolean {
        return try {
            val otaFile = V4KnowledgeStore.getVisionEmbeddingsFile(context)
            val binBytes = if (otaFile != null) {
                loadedEmbeddingsStamp = otaFile.lastModified() * 31L + otaFile.length()
                otaFile.readBytes()
            } else {
                loadedEmbeddingsStamp = 0L
                context.assets.open(EMBED_BIN_ASSET).use { it.readBytes() }
            }
            if (!parseEmbeddingsBin(binBytes)) return false

            val modelBytes = context.assets.open(EMBED_MODEL_ASSET).use { it.readBytes() }
            val env = OrtEnvironment.getEnvironment()
            val opts = OrtSession.SessionOptions().apply {
                setIntraOpNumThreads(2)
                setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            }
            val session = env.createSession(modelBytes, opts)

            ortEnv = env
            ortSession = session
            inputName = session.inputNames.firstOrNull() ?: "image"
            mode = EngineMode.EMBEDDINGS_OTA
            Log.i(
                TAG,
                "WR-Vision Embeddings OTA cargado (${protoNames.size} prototipos, dim=$protoDim, source=${if (otaFile != null) "OTA" else "assets"})"
            )
            true
        } catch (e: Throwable) {
            Log.w(TAG, "Modo Embeddings OTA no disponible (${e.message}), usando fallback clasificador.")
            false
        }
    }

    private fun parseEmbeddingsBin(bytes: ByteArray): Boolean {
        if (bytes.size < 16) return false
        val dis = DataInputStream(ByteArrayInputStream(bytes))
        val headerLen = dis.readInt()
        if (headerLen <= 0 || headerLen > bytes.size - 4) return false

        val headerBytes = ByteArray(headerLen)
        dis.readFully(headerBytes)
        val header = JSONObject(String(headerBytes, Charsets.UTF_8))

        val dim = header.optInt("dim", 1024)
        val namesArr = header.optJSONArray("names") ?: return false
        val count = namesArr.length()
        if (count <= 0 || dim <= 0) return false

        val matrixBytesLen = count * dim
        if (4 + headerLen + matrixBytesLen > bytes.size) return false

        val namesList = ArrayList<String>(count)
        for (i in 0 until count) {
            namesList.add(namesArr.getString(i))
        }

        val rawMatrix = ByteArray(matrixBytesLen)
        dis.readFully(rawMatrix)

        // Pre-normalizar cada prototipo Int8 a Float L2-unitario para producto punto ultra-rápido
        val normalized = FloatArray(matrixBytesLen)
        for (row in 0 until count) {
            val base = row * dim
            var sumSq = 0.0
            for (d in 0 until dim) {
                val v = rawMatrix[base + d].toFloat()
                sumSq += (v * v).toDouble()
            }
            val invNorm = if (sumSq > 1e-12) (1.0 / sqrt(sumSq)).toFloat() else 0f
            for (d in 0 until dim) {
                normalized[base + d] = rawMatrix[base + d].toFloat() * invNorm
            }
        }

        // Actualizar umbrales y coordenadas desde el header OTA si existen
        minCosineBan = header.optDouble("min_cosine_ban", minCosineBan.toDouble()).toFloat()
        minMarginBan = header.optDouble("min_margin_ban", minMarginBan.toDouble()).toFloat()
        minCosinePick = header.optDouble("min_cosine_pick", minCosinePick.toDouble()).toFloat()
        minMarginPick = header.optDouble("min_margin_pick", minMarginPick.toDouble()).toFloat()
        header.optJSONArray("left_ban_cx")?.toFloatArray(5)?.let { leftBanCx = it }
        header.optJSONArray("right_ban_cx")?.toFloatArray(5)?.let { rightBanCx = it }
        header.optJSONArray("pick_cy")?.toFloatArray(5)?.let { pickCy = it }
        banCy = header.optDouble("ban_cy", banCy.toDouble()).toFloat()
        banRH = header.optDouble("ban_r_h", banRH.toDouble()).toFloat()
        leftPickCx = header.optDouble("left_pick_cx", leftPickCx.toDouble()).toFloat()
        rightPickCx = header.optDouble("right_pick_cx", rightPickCx.toDouble()).toFloat()
        pickRH = header.optDouble("pick_r_h", pickRH.toDouble()).toFloat()

        protoNames = namesList
        protoDim = dim
        protoVectors = normalized
        return true
    }

    private fun JSONArray.toFloatArray(expected: Int): FloatArray? {
        if (length() != expected) return null
        return FloatArray(expected) { optDouble(it).toFloat() }
    }

    private fun tryLoadClassifierFallback(context: Context) {
        try {
            val labelsText = context.assets.open(CLASSIFIER_LABELS_ASSET).bufferedReader(Charsets.UTF_8).use { it.readText() }
            val arr = JSONArray(labelsText)
            val parsedLabels = ArrayList<String>(arr.length())
            for (i in 0 until arr.length()) {
                parsedLabels.add(arr.getString(i))
            }

            val modelBytes = context.assets.open(CLASSIFIER_MODEL_ASSET).use { it.readBytes() }
            val env = OrtEnvironment.getEnvironment()
            val opts = OrtSession.SessionOptions().apply {
                setIntraOpNumThreads(2)
                setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            }
            val session = env.createSession(modelBytes, opts)

            ortEnv = env
            ortSession = session
            inputName = session.inputNames.firstOrNull() ?: "images"
            classifierLabels = parsedLabels
            mode = EngineMode.CLASSIFIER_FALLBACK
            Log.i(TAG, "WR-VisionNet Clasificador Fallback cargado (${classifierLabels.size} clases)")
        } catch (e: Throwable) {
            Log.e(TAG, "Error cargando WR-VisionNet Fallback: ${e.message}")
            mode = EngineMode.NONE
        }
    }

    @Synchronized
    fun release() {
        try {
            ortSession?.close()
        } catch (_: Exception) {}
        ortSession = null
        mode = EngineMode.NONE
    }

    /**
     * Detecta slots vacíos (ban tachado o silueta gris sin campeón) por baja saturación y varianza.
     */
    private fun isEmptySlot(crop: Bitmap): Boolean {
        val tiny = Bitmap.createScaledBitmap(crop, 16, 16, false)
        return try {
            val pixels = IntArray(256)
            tiny.getPixels(pixels, 0, 16, 0, 0, 16, 16)
            var sumSat = 0.0
            var sumLum = 0.0
            var sumLumSq = 0.0
            for (c in pixels) {
                val r = Color.red(c)
                val g = Color.green(c)
                val b = Color.blue(c)
                val mx = maxOf(r, maxOf(g, b))
                val mn = minOf(r, minOf(g, b))
                sumSat += (mx - mn).toDouble()
                val lum = 0.299 * r + 0.587 * g + 0.114 * b
                sumLum += lum
                sumLumSq += lum * lum
            }
            val meanSat = sumSat / 256.0
            val meanLum = sumLum / 256.0
            val stdLum = sqrt((sumLumSq / 256.0 - meanLum * meanLum).coerceAtLeast(0.0))
            meanSat < 15.0 && stdLum < 28.0
        } finally {
            if (tiny !== crop && !tiny.isRecycled) tiny.recycle()
        }
    }

    private fun cropSquare(bitmap: Bitmap, cx: Int, cy: Int, r: Int, innerMargin: Float): Bitmap {
        val x0 = (cx - r).coerceIn(0, bitmap.width - 2)
        val y0 = (cy - r).coerceIn(0, bitmap.height - 2)
        val x1 = (cx + r).coerceIn(x0 + 1, bitmap.width)
        val y1 = (cy + r).coerceIn(y0 + 1, bitmap.height)
        val cw = (x1 - x0).coerceAtLeast(1)
        val ch = (y1 - y0).coerceAtLeast(1)
        val mx = (cw * innerMargin).toInt()
        val my = (ch * innerMargin).toInt()
        val ix0 = (x0 + mx).coerceIn(x0, x1 - 1)
        val iy0 = (y0 + my).coerceIn(y0, y1 - 1)
        val icw = (cw - mx * 2).coerceAtLeast(1).coerceAtMost(bitmap.width - ix0)
        val ich = (ch - my * 2).coerceAtLeast(1).coerceAtMost(bitmap.height - iy0)
        return Bitmap.createBitmap(bitmap, ix0, iy0, icw, ich)
    }

    private fun fillNchw(crop: Bitmap, imgSize: Int, dst: FloatArray, batchOffset: Int) {
        val scaled = Bitmap.createScaledBitmap(crop, imgSize, imgSize, true)
        try {
            val area = imgSize * imgSize
            val pixels = IntArray(area)
            scaled.getPixels(pixels, 0, imgSize, 0, 0, imgSize, imgSize)
            val baseR = batchOffset
            val baseG = batchOffset + area
            val baseB = batchOffset + area * 2
            for (i in 0 until area) {
                val c = pixels[i]
                dst[baseR + i] = ((Color.red(c) / 255f) - MEAN[0]) / STD[0]
                dst[baseG + i] = ((Color.green(c) / 255f) - MEAN[1]) / STD[1]
                dst[baseB + i] = ((Color.blue(c) / 255f) - MEAN[2]) / STD[2]
            }
        } finally {
            if (scaled !== crop && !scaled.isRecycled) scaled.recycle()
        }
    }

    private fun matchEmbedding(vec: FloatArray, minCosine: Float, minMargin: Float): Pair<String, Float>? {
        val dim = protoDim
        val count = protoNames.size
        if (dim <= 0 || count <= 0 || vec.size < dim) return null

        // L2-normalizar query
        var sumSq = 0.0
        for (d in 0 until dim) sumSq += (vec[d] * vec[d]).toDouble()
        val invNorm = if (sumSq > 1e-12) (1.0 / sqrt(sumSq)).toFloat() else return null
        val q = FloatArray(dim) { vec[it] * invNorm }

        // Mejor coseno por campeón (agrupando multi-prototipos del mismo campeón)
        val bestByChamp = HashMap<String, Float>(count / 2)
        val matrix = protoVectors
        for (row in 0 until count) {
            val base = row * dim
            var dot = 0f
            for (d in 0 until dim) {
                dot += q[d] * matrix[base + d]
            }
            val cname = protoNames[row]
            val prev = bestByChamp[cname]
            if (prev == null || dot > prev) {
                bestByChamp[cname] = dot
            }
        }

        var bestName: String? = null
        var best1 = -2f
        var best2 = -2f
        for ((name, score) in bestByChamp) {
            if (score > best1) {
                best2 = best1
                best1 = score
                bestName = name
            } else if (score > best2) {
                best2 = score
            }
        }

        val winner = bestName ?: return null
        val margin = best1 - best2
        return if (best1 >= minCosine && margin >= minMargin) winner to best1 else null
    }

    private fun scanWithEmbeddingsOta(bitmap: Bitmap): NeuralDraftScan {
        val env = ortEnv ?: return NeuralDraftScan()
        val session = ortSession ?: return NeuralDraftScan()
        val w = bitmap.width
        val h = bitmap.height
        val t0 = System.nanoTime()

        val bans = LinkedHashSet<String>()
        val topLeft = LinkedHashSet<String>()
        val topRight = LinkedHashSet<String>()
        val leftPicks = LinkedHashMap<Int, String>()
        val rightPicks = LinkedHashMap<Int, String>()
        val debugInfo = ArrayList<String>(20)

        val buf = FloatArray(3 * EMBED_IMG_SIZE * EMBED_IMG_SIZE)
        val shape = longArrayOf(1L, 3L, EMBED_IMG_SIZE.toLong(), EMBED_IMG_SIZE.toLong())

        fun evalSlot(cx: Int, cy: Int, r: Int, isBan: Boolean): Pair<String, Float>? {
            val crop = cropSquare(bitmap, cx, cy, r, innerMargin = if (isBan) 0.12f else 0.10f)
            try {
                if (isEmptySlot(crop)) return null
                fillNchw(crop, EMBED_IMG_SIZE, buf, 0)
            } finally {
                if (!crop.isRecycled) crop.recycle()
            }
            var tensor: OnnxTensor? = null
            var result: OrtSession.Result? = null
            return try {
                tensor = OnnxTensor.createTensor(env, FloatBuffer.wrap(buf), shape)
                result = session.run(mapOf(inputName to tensor))
                @Suppress("UNCHECKED_CAST")
                val out = result[0].value as Array<FloatArray>
                val minCos = if (isBan) minCosineBan else minCosinePick
                val minMrg = if (isBan) minMarginBan else minMarginPick
                matchEmbedding(out[0], minCos, minMrg)
            } finally {
                try { result?.close() } catch (_: Exception) {}
                try { tensor?.close() } catch (_: Exception) {}
            }
        }

        return try {
            val rBan = (h * banRH).toInt().coerceAtLeast(10)
            val cyBan = (h * banCy).toInt()
            for (i in 0 until 5) {
                evalSlot((w * leftBanCx[i]).toInt(), cyBan, rBan, isBan = true)?.let { (champ, sim) ->
                    bans.add(champ)
                    topLeft.add(champ)
                    debugInfo.add("L${i + 1}=$champ(${(sim * 100).toInt()}%)")
                }
            }
            for (i in 0 until 5) {
                evalSlot((w * rightBanCx[i]).toInt(), cyBan, rBan, isBan = true)?.let { (champ, sim) ->
                    bans.add(champ)
                    topRight.add(champ)
                    debugInfo.add("R${i + 1}=$champ(${(sim * 100).toInt()}%)")
                }
            }

            val rPick = (h * pickRH).toInt().coerceAtLeast(14)
            val leftX = (w * leftPickCx).toInt()
            val rightX = (w * rightPickCx).toInt()
            for (i in 0 until 5) {
                val cy = (h * pickCy[i]).toInt()
                evalSlot(leftX, cy, rPick, isBan = false)?.let { (champ, sim) ->
                    leftPicks[i + 1] = champ
                    debugInfo.add("A${i + 1}=$champ(${(sim * 100).toInt()}%)")
                }
                evalSlot(rightX, cy, rPick, isBan = false)?.let { (champ, sim) ->
                    rightPicks[i + 1] = champ
                    debugInfo.add("E${i + 1}=$champ(${(sim * 100).toInt()}%)")
                }
            }

            val elapsedMs = (System.nanoTime() - t0) / 1_000_000L
            Log.i(TAG, "WR-Vision Embeddings OTA (${elapsedMs}ms) | bans=${bans.toList()} | A=$leftPicks | E=$rightPicks | det=$debugInfo")
            NeuralDraftScan(
                bans = bans.toList(),
                topLeft = topLeft.toList(),
                topRight = topRight.toList(),
                leftPicks = leftPicks,
                rightPicks = rightPicks,
                latencyMs = elapsedMs
            )
        } catch (e: Throwable) {
            Log.e(TAG, "Error ejecutando WR-Vision Embeddings OTA: ${e.message}")
            NeuralDraftScan()
        }
    }

    private fun top1Softmax(logits: FloatArray): Pair<String, Float> {
        if (logits.isEmpty() || classifierLabels.isEmpty()) return EMPTY_LABEL to 0f
        var maxLogit = Float.NEGATIVE_INFINITY
        var bestIdx = 0
        for (i in logits.indices) {
            if (logits[i] > maxLogit) {
                maxLogit = logits[i]
                bestIdx = i
            }
        }
        var sumExp = 0.0
        for (v in logits) sumExp += exp((v - maxLogit).toDouble())
        val prob = (1.0 / sumExp).toFloat()
        val label = if (bestIdx < classifierLabels.size) classifierLabels[bestIdx] else EMPTY_LABEL
        return label to prob
    }

    private fun scanWithClassifierFallback(bitmap: Bitmap): NeuralDraftScan {
        val env = ortEnv ?: return NeuralDraftScan()
        val session = ortSession ?: return NeuralDraftScan()
        val w = bitmap.width
        val h = bitmap.height
        val t0 = System.nanoTime()

        val batchSize = 20
        val singleSize = 3 * CLASSIFIER_IMG_SIZE * CLASSIFIER_IMG_SIZE
        val inputData = FloatArray(batchSize * singleSize)

        val rBan = (h * 0.035f).toInt().coerceAtLeast(10)
        val cyBan = (h * 0.052f).toInt()
        for (i in 0 until 5) {
            val c1 = cropSquare(bitmap, (w * leftBanCx[i]).toInt(), cyBan, rBan, 0f)
            fillNchw(c1, CLASSIFIER_IMG_SIZE, inputData, i * singleSize)
            if (!c1.isRecycled) c1.recycle()
            val c2 = cropSquare(bitmap, (w * rightBanCx[i]).toInt(), cyBan, rBan, 0f)
            fillNchw(c2, CLASSIFIER_IMG_SIZE, inputData, (5 + i) * singleSize)
            if (!c2.isRecycled) c2.recycle()
        }
        val rPick = (h * 0.054f).toInt().coerceAtLeast(14)
        val leftX = (w * leftPickCx).toInt()
        val rightX = (w * rightPickCx).toInt()
        for (i in 0 until 5) {
            val cy = (h * pickCy[i]).toInt()
            val cL = cropSquare(bitmap, leftX, cy, rPick, 0f)
            fillNchw(cL, CLASSIFIER_IMG_SIZE, inputData, (10 + i) * singleSize)
            if (!cL.isRecycled) cL.recycle()
            val cR = cropSquare(bitmap, rightX, cy, rPick, 0f)
            fillNchw(cR, CLASSIFIER_IMG_SIZE, inputData, (15 + i) * singleSize)
            if (!cR.isRecycled) cR.recycle()
        }

        var tensor: OnnxTensor? = null
        var result: OrtSession.Result? = null
        return try {
            val shape = longArrayOf(batchSize.toLong(), 3L, CLASSIFIER_IMG_SIZE.toLong(), CLASSIFIER_IMG_SIZE.toLong())
            tensor = OnnxTensor.createTensor(env, FloatBuffer.wrap(inputData), shape)
            result = session.run(mapOf(inputName to tensor))

            @Suppress("UNCHECKED_CAST")
            val logitsBatch = result[0].value as Array<FloatArray>

            val bans = LinkedHashSet<String>()
            val topLeft = LinkedHashSet<String>()
            val topRight = LinkedHashSet<String>()
            val leftPicks = LinkedHashMap<Int, String>()
            val rightPicks = LinkedHashMap<Int, String>()

            for (i in 0 until 10) {
                val (champ, prob) = top1Softmax(logitsBatch[i])
                if (champ != EMPTY_LABEL && prob >= MIN_PROB_BAN) {
                    bans.add(champ)
                    if (i < 5) topLeft.add(champ) else topRight.add(champ)
                }
            }
            for (i in 0 until 5) {
                val (champ, prob) = top1Softmax(logitsBatch[10 + i])
                if (champ != EMPTY_LABEL && prob >= MIN_PROB_PICK) leftPicks[i + 1] = champ
            }
            for (i in 0 until 5) {
                val (champ, prob) = top1Softmax(logitsBatch[15 + i])
                if (champ != EMPTY_LABEL && prob >= MIN_PROB_PICK) rightPicks[i + 1] = champ
            }
            val elapsedMs = (System.nanoTime() - t0) / 1_000_000L
            Log.i(TAG, "WR-VisionNet Fallback (${elapsedMs}ms) | bans=${bans.toList()} | A=$leftPicks | E=$rightPicks")
            NeuralDraftScan(bans.toList(), topLeft.toList(), topRight.toList(), leftPicks, rightPicks, elapsedMs)
        } catch (e: Throwable) {
            Log.e(TAG, "Error ejecutando WR-VisionNet Fallback: ${e.message}")
            NeuralDraftScan()
        } finally {
            try { result?.close() } catch (_: Exception) {}
            try { tensor?.close() } catch (_: Exception) {}
        }
    }

    /**
     * Escanea los 20 slots del draft (10 bans + 5 aliados + 5 enemigos).
     * Usa Embeddings OTA (`mnv3s_feat_fp16.onnx`) como motor primario y el clasificador como fallback.
     */
    fun scanDraft(context: Context, bitmap: Bitmap): NeuralDraftScan {
        ensureLoaded(context)
        val w = bitmap.width
        val h = bitmap.height
        if (w < 320 || h < 160) return NeuralDraftScan()
        return when (mode) {
            EngineMode.EMBEDDINGS_OTA -> scanWithEmbeddingsOta(bitmap)
            EngineMode.CLASSIFIER_FALLBACK -> scanWithClassifierFallback(bitmap)
            EngineMode.NONE -> NeuralDraftScan()
        }
    }

    fun extractBans(context: Context, bitmap: Bitmap): List<String> {
        return scanDraft(context, bitmap).bans
    }
}
