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
 * Capa D (V4 Híbrida — Clasificador WR-VisionNet 40/40 Primario + Embeddings OTA para Campeones Nuevos).
 *
 * Arquitectura sin regresiones:
 *  1. Motor Primario: `assets/wr_champ_classifier.onnx` (MobileNetV3-Small fine-tuned en Wild Rift,
 *     1 solo batch [20, 3, 96, 96] en ~15-35 ms con precisión 40/40 en los 143 campeones entrenados).
 *  2. Especialista OTA para Campeones Nuevos: Si `V4KnowledgeStore` (`filesDir/v4_knowledge/vision/wr_champ_embeddings.bin`)
 *     o `assets/wr_champ_embeddings.bin` contiene prototipos de campeones NUEVOS que NO existían en
 *     `wr_vision_labels.json` (ej. Rek'Sai o futuros lanzamientos), se evalúan SOLO en los slots donde
 *     el clasificador primario tuvo baja confianza (< 0.55) usando `assets/mnv3s_feat_fp16.onnx`.
 */
object LocalBanVisionEngine {

    private const val TAG = "LocalBanVision"

    // Motor Primario: Clasificador WR-VisionNet fine-tuned (40/40)
    private const val CLASSIFIER_MODEL_ASSET = "wr_champ_classifier.onnx"
    private const val CLASSIFIER_LABELS_ASSET = "wr_vision_labels.json"
    private const val CLASSIFIER_IMG_SIZE = 96
    private const val EMPTY_LABEL = "EMPTY"
    private const val MIN_PROB_BAN = 0.55f
    private const val MIN_PROB_PICK = 0.55f

    // Motor Secundario OTA: Embeddings solo para campeones nuevos no presentes en wr_vision_labels.json
    private const val EMBED_MODEL_ASSET = "mnv3s_feat_fp16.onnx"
    private const val EMBED_BIN_ASSET = "wr_champ_embeddings.bin"
    private const val EMBED_IMG_SIZE = 224

    private val MEAN = floatArrayOf(0.485f, 0.456f, 0.406f)
    private val STD = floatArrayOf(0.229f, 0.224f, 0.225f)

    // Coordenadas relativas calibradas sobre Wild Rift (validadas 40/40)
    private val leftBanCx = floatArrayOf(0.070f, 0.104f, 0.140f, 0.175f, 0.210f)
    private val rightBanCx = floatArrayOf(0.788f, 0.823f, 0.858f, 0.893f, 0.928f)
    private const val BAN_CY = 0.052f
    private const val BAN_R_H = 0.035f

    private const val LEFT_PICK_CX = 0.114f
    private const val RIGHT_PICK_CX = 0.916f
    private val pickCy = floatArrayOf(0.188f, 0.326f, 0.464f, 0.602f, 0.740f)
    private const val PICK_R_H = 0.054f

    @Volatile private var minCosineNewChamp = 0.62f
    @Volatile private var minMarginNewChamp = 0.05f

    data class NeuralDraftScan(
        val bans: List<String> = emptyList(),
        val topLeft: List<String> = emptyList(),
        val topRight: List<String> = emptyList(),
        val leftPicks: Map<Int, String> = emptyMap(),
        val rightPicks: Map<Int, String> = emptyMap(),
        val latencyMs: Long = 0L
    )

    @Volatile private var loaded = false
    private var ortEnv: OrtEnvironment? = null
    private var classifierSession: OrtSession? = null
    private var classifierInputName: String = "images"
    private var classifierLabels: List<String> = emptyList()
    private var classifierLabelSetLower: Set<String> = emptySet()

    // Embeddings OTA opcionales (solo se activan si hay campeones nuevos fuera de classifierLabels)
    @Volatile private var loadedEmbeddingsStamp: Long = -1L
    private var embedSession: OrtSession? = null
    private var embedInputName: String = "image"
    private var protoNames: List<String> = emptyList()
    private var protoDim: Int = 0
    private var protoVectors: FloatArray = FloatArray(0)
    @Volatile private var hasNewOtaChampions: Boolean = false

    @Synchronized
    fun ensureLoaded(context: Context) {
        if (loaded && classifierSession != null && classifierLabels.isNotEmpty()) {
            reloadEmbeddingsIfUpdated(context)
            return
        }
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
            classifierSession = session
            classifierInputName = session.inputNames.firstOrNull() ?: "images"
            classifierLabels = parsedLabels
            classifierLabelSetLower = parsedLabels.map { it.lowercase() }.toSet()
            loaded = true
            Log.i(TAG, "WR-VisionNet ONNX Primario cargado (${classifierLabels.size} clases, ${modelBytes.size / 1024} KB)")

            // Cargar embeddings OTA secundarios (solo si contienen campeones nuevos)
            reloadEmbeddingsIfUpdated(context)
        } catch (e: Throwable) {
            Log.e(TAG, "Error cargando WR-VisionNet ONNX: ${e.message}")
            loaded = false
        }
    }

    /**
     * Recarga los embeddings OTA si hay un `.bin` nuevo en `V4KnowledgeStore`.
     * Solo inicializa `mnv3s_feat_fp16.onnx` si el `.bin` incluye campeones nuevos que no están en `wr_vision_labels.json`.
     */
    @Synchronized
    fun reloadEmbeddingsIfUpdated(context: Context) {
        try {
            val otaFile = V4KnowledgeStore.getVisionEmbeddingsFile(context)
            val stamp = if (otaFile != null) otaFile.lastModified() * 31L + otaFile.length() else 0L
            if (stamp == loadedEmbeddingsStamp && loadedEmbeddingsStamp >= 0L) return

            val bytes = if (otaFile != null) {
                otaFile.readBytes()
            } else {
                try {
                    context.assets.open(EMBED_BIN_ASSET).use { it.readBytes() }
                } catch (_: Exception) {
                    loadedEmbeddingsStamp = 0L
                    return
                }
            }
            if (!parseEmbeddingsBin(bytes)) return
            loadedEmbeddingsStamp = stamp

            val newOnes = protoNames.filter { it.lowercase() !in classifierLabelSetLower }.distinct()
            hasNewOtaChampions = newOnes.isNotEmpty()
            if (hasNewOtaChampions && embedSession == null) {
                val env = ortEnv ?: OrtEnvironment.getEnvironment().also { ortEnv = it }
                val embModelBytes = context.assets.open(EMBED_MODEL_ASSET).use { it.readBytes() }
                val opts = OrtSession.SessionOptions().apply {
                    setIntraOpNumThreads(2)
                    setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
                }
                val s = env.createSession(embModelBytes, opts)
                embedSession = s
                embedInputName = s.inputNames.firstOrNull() ?: "image"
                Log.i(TAG, "Embeddings OTA activados para ${newOnes.size} campeones nuevos: $newOnes")
            }
        } catch (e: Throwable) {
            Log.w(TAG, "Embeddings OTA omitidos: ${e.message}")
            hasNewOtaChampions = false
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
        if (count <= 0 || dim <= 0 || 4 + headerLen + count * dim > bytes.size) return false

        val namesList = ArrayList<String>(count)
        for (i in 0 until count) namesList.add(namesArr.getString(i))

        val rawMatrix = ByteArray(count * dim)
        dis.readFully(rawMatrix)

        val normalized = FloatArray(count * dim)
        for (row in 0 until count) {
            val base = row * dim
            var sumSq = 0.0
            for (d in 0 until dim) {
                val v = rawMatrix[base + d].toFloat()
                sumSq += (v * v).toDouble()
            }
            val invNorm = if (sumSq > 1e-12) (1.0 / sqrt(sumSq)).toFloat() else 0f
            for (d in 0 until dim) normalized[base + d] = rawMatrix[base + d].toFloat() * invNorm
        }

        protoNames = namesList
        protoDim = dim
        protoVectors = normalized
        return true
    }

    @Synchronized
    fun release() {
        try { classifierSession?.close() } catch (_: Exception) {}
        try { embedSession?.close() } catch (_: Exception) {}
        classifierSession = null
        embedSession = null
        loaded = false
        loadedEmbeddingsStamp = -1L
        hasNewOtaChampions = false
    }

    private fun writeCropToNchwBuffer(
        bitmap: Bitmap,
        cx: Int,
        cy: Int,
        r: Int,
        imgSize: Int,
        dst: FloatArray,
        batchOffset: Int
    ) {
        val x0 = (cx - r).coerceIn(0, bitmap.width - 2)
        val y0 = (cy - r).coerceIn(0, bitmap.height - 2)
        val x1 = (cx + r).coerceIn(x0 + 1, bitmap.width)
        val y1 = (cy + r).coerceIn(y0 + 1, bitmap.height)
        val cropW = (x1 - x0).coerceAtLeast(1)
        val cropH = (y1 - y0).coerceAtLeast(1)

        var cropped: Bitmap? = null
        var scaled: Bitmap? = null
        try {
            cropped = Bitmap.createBitmap(bitmap, x0, y0, cropW, cropH)
            scaled = Bitmap.createScaledBitmap(cropped, imgSize, imgSize, true)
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
            if (scaled != null && scaled !== cropped && !scaled.isRecycled) scaled.recycle()
            if (cropped != null && !cropped.isRecycled) cropped.recycle()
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

    private fun tryMatchNewOtaChampion(bitmap: Bitmap, cx: Int, cy: Int, r: Int): Pair<String, Float>? {
        val env = ortEnv ?: return null
        val session = embedSession ?: return null
        if (!hasNewOtaChampions || protoDim <= 0 || protoNames.isEmpty()) return null

        val buf = FloatArray(3 * EMBED_IMG_SIZE * EMBED_IMG_SIZE)
        writeCropToNchwBuffer(bitmap, cx, cy, r, EMBED_IMG_SIZE, buf, 0)
        var tensor: OnnxTensor? = null
        var result: OrtSession.Result? = null
        return try {
            val shape = longArrayOf(1L, 3L, EMBED_IMG_SIZE.toLong(), EMBED_IMG_SIZE.toLong())
            tensor = OnnxTensor.createTensor(env, FloatBuffer.wrap(buf), shape)
            result = session.run(mapOf(embedInputName to tensor))
            @Suppress("UNCHECKED_CAST")
            val vec = (result[0].value as Array<FloatArray>)[0]
            var sumSq = 0.0
            for (d in 0 until protoDim) sumSq += (vec[d] * vec[d]).toDouble()
            val invNorm = if (sumSq > 1e-12) (1.0 / sqrt(sumSq)).toFloat() else return null
            val q = FloatArray(protoDim) { vec[it] * invNorm }

            val bestByChamp = HashMap<String, Float>(protoNames.size / 2)
            for (row in protoNames.indices) {
                val base = row * protoDim
                var dot = 0f
                for (d in 0 until protoDim) dot += q[d] * protoVectors[base + d]
                val cname = protoNames[row]
                val prev = bestByChamp[cname]
                if (prev == null || dot > prev) bestByChamp[cname] = dot
            }
            var bestName: String? = null
            var best1 = -2f
            var best2 = -2f
            for ((name, score) in bestByChamp) {
                if (score > best1) { best2 = best1; best1 = score; bestName = name }
                else if (score > best2) best2 = score
            }
            val winner = bestName ?: return null
            if (winner.lowercase() !in classifierLabelSetLower &&
                best1 >= minCosineNewChamp &&
                (best1 - best2) >= minMarginNewChamp
            ) {
                winner to best1
            } else null
        } catch (_: Throwable) {
            null
        } finally {
            try { result?.close() } catch (_: Exception) {}
            try { tensor?.close() } catch (_: Exception) {}
        }
    }

    /**
     * Escanea los 20 slots del draft (10 bans + 5 aliados + 5 enemigos) en 1 solo batch ONNX.
     */
    fun scanDraft(context: Context, bitmap: Bitmap): NeuralDraftScan {
        ensureLoaded(context)
        val env = ortEnv
        val session = classifierSession
        if (!loaded || env == null || session == null || classifierLabels.isEmpty()) {
            return NeuralDraftScan()
        }
        val w = bitmap.width
        val h = bitmap.height
        if (w < 320 || h < 160) return NeuralDraftScan()

        val t0 = System.nanoTime()
        val batchSize = 20
        val singleSize = 3 * CLASSIFIER_IMG_SIZE * CLASSIFIER_IMG_SIZE
        val inputData = FloatArray(batchSize * singleSize)

        val rBan = (h * BAN_R_H).toInt().coerceAtLeast(10)
        val cyBan = (h * BAN_CY).toInt()
        for (i in 0 until 5) {
            writeCropToNchwBuffer(bitmap, (w * leftBanCx[i]).toInt(), cyBan, rBan, CLASSIFIER_IMG_SIZE, inputData, i * singleSize)
        }
        for (i in 0 until 5) {
            writeCropToNchwBuffer(bitmap, (w * rightBanCx[i]).toInt(), cyBan, rBan, CLASSIFIER_IMG_SIZE, inputData, (5 + i) * singleSize)
        }

        val rPick = (h * PICK_R_H).toInt().coerceAtLeast(14)
        val leftX = (w * LEFT_PICK_CX).toInt()
        val rightX = (w * RIGHT_PICK_CX).toInt()
        for (i in 0 until 5) {
            val cy = (h * pickCy[i]).toInt()
            writeCropToNchwBuffer(bitmap, leftX, cy, rPick, CLASSIFIER_IMG_SIZE, inputData, (10 + i) * singleSize)
            writeCropToNchwBuffer(bitmap, rightX, cy, rPick, CLASSIFIER_IMG_SIZE, inputData, (15 + i) * singleSize)
        }

        var tensor: OnnxTensor? = null
        var result: OrtSession.Result? = null
        return try {
            val shape = longArrayOf(batchSize.toLong(), 3L, CLASSIFIER_IMG_SIZE.toLong(), CLASSIFIER_IMG_SIZE.toLong())
            tensor = OnnxTensor.createTensor(env, FloatBuffer.wrap(inputData), shape)
            result = session.run(mapOf(classifierInputName to tensor))

            @Suppress("UNCHECKED_CAST")
            val logitsBatch = result[0].value as Array<FloatArray>

            val bans = LinkedHashSet<String>()
            val topLeft = LinkedHashSet<String>()
            val topRight = LinkedHashSet<String>()
            val leftPicks = LinkedHashMap<Int, String>()
            val rightPicks = LinkedHashMap<Int, String>()
            val debugInfo = ArrayList<String>(20)

            for (i in 0 until 10) {
                val (champ, prob) = top1Softmax(logitsBatch[i])
                if (champ != EMPTY_LABEL && prob >= MIN_PROB_BAN) {
                    bans.add(champ)
                    if (i < 5) topLeft.add(champ) else topRight.add(champ)
                    val tag = if (i < 5) "L${i + 1}" else "R${i - 4}"
                    debugInfo.add("$tag=$champ(${(prob * 100).toInt()}%)")
                } else if (hasNewOtaChampions && champ != EMPTY_LABEL) {
                    val cx = if (i < 5) (w * leftBanCx[i]).toInt() else (w * rightBanCx[i - 5]).toInt()
                    tryMatchNewOtaChampion(bitmap, cx, cyBan, rBan)?.let { (newChamp, sim) ->
                        bans.add(newChamp)
                        if (i < 5) topLeft.add(newChamp) else topRight.add(newChamp)
                        val tag = if (i < 5) "L${i + 1}" else "R${i - 4}"
                        debugInfo.add("$tag=$newChamp[OTA:${(sim * 100).toInt()}%]")
                    }
                }
            }
            for (i in 0 until 5) {
                val (champ, prob) = top1Softmax(logitsBatch[10 + i])
                if (champ != EMPTY_LABEL && prob >= MIN_PROB_PICK) {
                    leftPicks[i + 1] = champ
                    debugInfo.add("A${i + 1}=$champ(${(prob * 100).toInt()}%)")
                } else if (hasNewOtaChampions && champ != EMPTY_LABEL) {
                    tryMatchNewOtaChampion(bitmap, leftX, (h * pickCy[i]).toInt(), rPick)?.let { (newChamp, sim) ->
                        leftPicks[i + 1] = newChamp
                        debugInfo.add("A${i + 1}=$newChamp[OTA:${(sim * 100).toInt()}%]")
                    }
                }
            }
            for (i in 0 until 5) {
                val (champ, prob) = top1Softmax(logitsBatch[15 + i])
                if (champ != EMPTY_LABEL && prob >= MIN_PROB_PICK) {
                    rightPicks[i + 1] = champ
                    debugInfo.add("E${i + 1}=$champ(${(prob * 100).toInt()}%)")
                } else if (hasNewOtaChampions && champ != EMPTY_LABEL) {
                    tryMatchNewOtaChampion(bitmap, rightX, (h * pickCy[i]).toInt(), rPick)?.let { (newChamp, sim) ->
                        rightPicks[i + 1] = newChamp
                        debugInfo.add("E${i + 1}=$newChamp[OTA:${(sim * 100).toInt()}%]")
                    }
                }
            }

            val elapsedMs = (System.nanoTime() - t0) / 1_000_000L
            Log.i(TAG, "WR-VisionNet ONNX (${elapsedMs}ms) | bans=${bans.toList()} | A=$leftPicks | E=$rightPicks | det=$debugInfo")
            NeuralDraftScan(
                bans = bans.toList(),
                topLeft = topLeft.toList(),
                topRight = topRight.toList(),
                leftPicks = leftPicks,
                rightPicks = rightPicks,
                latencyMs = elapsedMs
            )
        } catch (e: Throwable) {
            Log.e(TAG, "Error ejecutando WR-VisionNet ONNX: ${e.message}")
            NeuralDraftScan()
        } finally {
            try { result?.close() } catch (_: Exception) {}
            try { tensor?.close() } catch (_: Exception) {}
        }
    }

    fun extractBans(context: Context, bitmap: Bitmap): List<String> {
        return scanDraft(context, bitmap).bans
    }
}
