package com.drafting.app

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.util.Log
import org.json.JSONArray
import java.nio.FloatBuffer
import kotlin.math.exp

/**
 * Capa D (V3 — WR-VisionNet ONNX) — Motor Neuronal 100% Offline para Wild Rift.
 *
 * Usa MobileNetV3-Small entrenado específicamente en las 144 clases de Wild Rift
 * (143 campeones oficiales incluyendo Norra + clase explícita EMPTY).
 *
 * Ejecuta los 20 slots del draft en UN solo batch [20, 3, 96, 96] (~15-35 ms en CPU):
 *  - Slots 0..4:  5 bans izquierda (L1..L5)
 *  - Slots 5..9:  5 bans derecha (R1..R5)
 *  - Slots 10..14: 5 retratos aliados (A1..A5, incluyendo hovers sin texto)
 *  - Slots 15..19: 5 retratos enemigos (E1..E5, incluyendo hovers sin texto como Lux)
 */
object LocalBanVisionEngine {

    private const val TAG = "LocalBanVision"
    private const val MODEL_ASSET = "wr_champ_classifier.onnx"
    private const val LABELS_ASSET = "wr_vision_labels.json"
    private const val IMG_SIZE = 96
    private const val EMPTY_LABEL = "EMPTY"

    private const val MIN_PROB_BAN = 0.55f
    private const val MIN_PROB_PICK = 0.55f

    private val MEAN = floatArrayOf(0.485f, 0.456f, 0.406f)
    private val STD = floatArrayOf(0.229f, 0.224f, 0.225f)

    // Coordenadas relativas calibradas sobre Wild Rift (validadas 40/40 en Captura y Captura2)
    private val leftBanCx = floatArrayOf(0.070f, 0.104f, 0.140f, 0.175f, 0.210f)
    private val rightBanCx = floatArrayOf(0.788f, 0.823f, 0.858f, 0.893f, 0.928f)
    private const val BAN_CY = 0.052f
    private const val BAN_R_H = 0.035f

    private const val LEFT_PICK_CX = 0.114f
    private const val RIGHT_PICK_CX = 0.916f
    private val pickCy = floatArrayOf(0.188f, 0.326f, 0.464f, 0.602f, 0.740f)
    private const val PICK_R_H = 0.054f

    data class NeuralDraftScan(
        val bans: List<String> = emptyList(),
        val topLeft: List<String> = emptyList(),
        val topRight: List<String> = emptyList(),
        val leftPicks: Map<Int, String> = emptyMap(),
        val rightPicks: Map<Int, String> = emptyMap(),
        val latencyMs: Long = 0L
    )

    @Volatile
    private var loaded = false
    private var ortEnv: OrtEnvironment? = null
    private var ortSession: OrtSession? = null
    private var inputName: String = "images"
    private var labels: List<String> = emptyList()

    @Synchronized
    fun ensureLoaded(context: Context) {
        if (loaded && ortSession != null && labels.isNotEmpty()) return
        try {
            val labelsText = context.assets.open(LABELS_ASSET).bufferedReader(Charsets.UTF_8).use { it.readText() }
            val arr = JSONArray(labelsText)
            val parsedLabels = ArrayList<String>(arr.length())
            for (i in 0 until arr.length()) {
                parsedLabels.add(arr.getString(i))
            }

            val modelBytes = context.assets.open(MODEL_ASSET).use { it.readBytes() }
            val env = OrtEnvironment.getEnvironment()
            val opts = OrtSession.SessionOptions().apply {
                setIntraOpNumThreads(2)
                setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            }
            val session = env.createSession(modelBytes, opts)

            ortEnv = env
            ortSession = session
            inputName = session.inputNames.firstOrNull() ?: "images"
            labels = parsedLabels
            loaded = true
            Log.i(TAG, "WR-VisionNet ONNX cargado (${labels.size} clases, ${modelBytes.size / 1024} KB)")
        } catch (e: Throwable) {
            Log.e(TAG, "Error cargando WR-VisionNet ONNX: ${e.message}")
            loaded = false
        }
    }

    @Synchronized
    fun release() {
        try {
            ortSession?.close()
        } catch (_: Exception) {}
        ortSession = null
        loaded = false
    }

    private fun writeCropToNchwBuffer(
        bitmap: Bitmap,
        cx: Int,
        cy: Int,
        r: Int,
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
            scaled = Bitmap.createScaledBitmap(cropped, IMG_SIZE, IMG_SIZE, true)
            val area = IMG_SIZE * IMG_SIZE
            val pixels = IntArray(area)
            scaled.getPixels(pixels, 0, IMG_SIZE, 0, 0, IMG_SIZE, IMG_SIZE)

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
        if (logits.isEmpty() || labels.isEmpty()) return EMPTY_LABEL to 0f
        var maxLogit = Float.NEGATIVE_INFINITY
        var bestIdx = 0
        for (i in logits.indices) {
            if (logits[i] > maxLogit) {
                maxLogit = logits[i]
                bestIdx = i
            }
        }
        var sumExp = 0.0
        for (v in logits) {
            sumExp += exp((v - maxLogit).toDouble())
        }
        val prob = (1.0 / sumExp).toFloat()
        val label = if (bestIdx < labels.size) labels[bestIdx] else EMPTY_LABEL
        return label to prob
    }

    /**
     * Escanea los 20 slots del draft (10 bans + 5 aliados + 5 enemigos) en 1 solo batch ONNX.
     */
    fun scanDraft(context: Context, bitmap: Bitmap): NeuralDraftScan {
        ensureLoaded(context)
        val env = ortEnv
        val session = ortSession
        if (!loaded || env == null || session == null || labels.isEmpty()) {
            return NeuralDraftScan()
        }
        val w = bitmap.width
        val h = bitmap.height
        if (w < 320 || h < 160) return NeuralDraftScan()

        val t0 = System.nanoTime()
        val batchSize = 20
        val singleSize = 3 * IMG_SIZE * IMG_SIZE
        val inputData = FloatArray(batchSize * singleSize)

        val rBan = (h * BAN_R_H).toInt().coerceAtLeast(10)
        val cyBan = (h * BAN_CY).toInt()
        for (i in 0 until 5) {
            writeCropToNchwBuffer(bitmap, (w * leftBanCx[i]).toInt(), cyBan, rBan, inputData, i * singleSize)
        }
        for (i in 0 until 5) {
            writeCropToNchwBuffer(bitmap, (w * rightBanCx[i]).toInt(), cyBan, rBan, inputData, (5 + i) * singleSize)
        }

        val rPick = (h * PICK_R_H).toInt().coerceAtLeast(14)
        val leftX = (w * LEFT_PICK_CX).toInt()
        val rightX = (w * RIGHT_PICK_CX).toInt()
        for (i in 0 until 5) {
            val cy = (h * pickCy[i]).toInt()
            writeCropToNchwBuffer(bitmap, leftX, cy, rPick, inputData, (10 + i) * singleSize)
            writeCropToNchwBuffer(bitmap, rightX, cy, rPick, inputData, (15 + i) * singleSize)
        }

        var tensor: OnnxTensor? = null
        var result: OrtSession.Result? = null
        return try {
            val shape = longArrayOf(batchSize.toLong(), 3L, IMG_SIZE.toLong(), IMG_SIZE.toLong())
            tensor = OnnxTensor.createTensor(env, FloatBuffer.wrap(inputData), shape)
            result = session.run(mapOf(inputName to tensor))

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
                }
            }
            for (i in 0 until 5) {
                val (champ, prob) = top1Softmax(logitsBatch[10 + i])
                if (champ != EMPTY_LABEL && prob >= MIN_PROB_PICK) {
                    leftPicks[i + 1] = champ
                    debugInfo.add("A${i + 1}=$champ(${(prob * 100).toInt()}%)")
                }
            }
            for (i in 0 until 5) {
                val (champ, prob) = top1Softmax(logitsBatch[15 + i])
                if (champ != EMPTY_LABEL && prob >= MIN_PROB_PICK) {
                    rightPicks[i + 1] = champ
                    debugInfo.add("E${i + 1}=$champ(${(prob * 100).toInt()}%)")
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
