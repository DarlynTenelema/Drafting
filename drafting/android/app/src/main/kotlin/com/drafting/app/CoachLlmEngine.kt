package com.drafting.app

import android.app.ActivityManager
import android.content.Context
import android.util.Log
import com.llamatik.library.platform.GenStream
import com.llamatik.library.platform.LlamaBridge
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Motor de Inferencia Local exclusivo de Aureon Coach (separado del Draft V3).
 *
 * Optimizaciones:
 *  - 0% respuestas mock/hardcodeadas: requiere modelo real descargado.
 *  - Temperatura calibrada (0.42) + tope 180 tokens para respuestas más precisas y ágiles.
 *  - Exclusión mutua segura en RAM: libera `LocalLlmEngine` antes de cargar Aureon.
 *  - Soporta hasta 5 capturas analizadas en un mismo turno (`screenshotJson`).
 */
object CoachLlmEngine {

    private const val TAG = "CoachLlmEngine"
    private const val MIN_FREE_RAM_MB_FOR_COACH = 1150L
    private const val COACH_MAX_TOKENS = 180
    private const val STREAM_TIMEOUT_SECONDS = 35L

    private val lock = Any()

    @Volatile
    private var loaded = false

    @Volatile
    private var loadedPath: String = ""

    private val STOP_MARKERS = listOf(
        "<|im_end|>",
        "<|endoftext|>",
        "<|im_start|>user",
        "<|im_start|>system"
    )

    private fun systemPromptFor(lang: String): String = when (lang.lowercase().take(2)) {
        "en" ->
            "You are Aureon, the friendly Wild Rift Coach inside Drafting. Always reply in English with a warm, empathetic, " +
                "supportive personality (like a great duo friend). Never judge or hurt confidence: first validate what went well, " +
                "then give 1 or 2 concrete, accurate improvements using ONLY real Wild Rift mechanics, items, and runes. Be concise."
        "pt" ->
            "Você é Aureon, o Coach amigo de Wild Rift no Drafting. Fale sempre em português do Brasil com uma personalidade " +
                "calorosa, próxima e motivadora (como um amigo de duo). Nunca julgue: primeiro valide o que foi bom, depois dê " +
                "1 ou 2 ajustes concretos e precisos usando APENAS mecânicas, itens e runas reais do Wild Rift. Seja direto."
        "fr" ->
            "Tu es Aureon, le Coach ami de Wild Rift dans Drafting. Réponds toujours en français avec une personnalité chaleureuse " +
                "et bienveillante (comme un ami duo). Ne juge jamais : valorise d'abord le positif, puis propose 1 ou 2 conseils " +
                "concrets et précis avec UNIQUEMENT de vraies mécaniques, objets et runes de Wild Rift. Sois concis."
        else ->
            "Eres Aureon, el Coach amigo de Wild Rift en Drafting. Hablas siempre en español con una personalidad cálida, " +
                "cercana y motivadora (como un gran amigo dúo). Nunca juzgas ni hieres la autoestima: primero validas lo bueno, " +
                "luego das 1 o 2 correcciones concretas y precisas usando SOLO mecánicas, objetos y runas reales de Wild Rift. Sé claro y conciso."
    }

    fun hasEnoughRamForCoach(context: Context): Boolean {
        return try {
            val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return false
            val memInfo = ActivityManager.MemoryInfo()
            am.getMemoryInfo(memInfo)
            val availMb = memInfo.availMem / (1024L * 1024L)
            !memInfo.lowMemory && availMb >= MIN_FREE_RAM_MB_FOR_COACH
        } catch (_: Exception) {
            false
        }
    }

    fun releaseModel() {
        synchronized(lock) {
            if (!loaded) return
            try {
                LlamaBridge.shutdown()
            } catch (_: Throwable) {}
            loaded = false
            loadedPath = ""
            Log.i(TAG, "Modelo Aureon Coach liberado de RAM.")
        }
    }

    private fun ensureLoaded(context: Context, lang: String): Boolean {
        val file = CoachModelManager.getModelFile(context, lang)
        if (!CoachModelManager.isModelDownloaded(context, lang)) return false

        synchronized(lock) {
            if (loaded && loadedPath == file.absolutePath) return true

            // Exclusión mutua en RAM: liberar Draft V3 antes de cargar Aureon
            try {
                LocalLlmEngine.releaseModel()
            } catch (_: Throwable) {}

            if (!hasEnoughRamForCoach(context)) {
                Log.w(TAG, "RAM libre insuficiente para cargar Aureon Coach.")
                return false
            }

            val t0 = System.nanoTime()
            return try {
                LlamaBridge.updateGenerateParams(
                    temperature = 0.42f,
                    maxTokens = COACH_MAX_TOKENS,
                    topP = 0.88f,
                    topK = 35,
                    repeatPenalty = 1.10f
                )
                val ok = LlamaBridge.initGenerateModel(file.absolutePath)
                loaded = ok
                if (ok) {
                    loadedPath = file.absolutePath
                    val ms = (System.nanoTime() - t0) / 1_000_000L
                    Log.i(TAG, "Aureon GGUF cargado en ${ms}ms: ${file.name}")
                }
                ok
            } catch (e: Throwable) {
                Log.e(TAG, "Error cargando Aureon GGUF: ${e.message}", e)
                loaded = false
                false
            }
        }
    }

    data class CoachReply(
        val text: String,
        val latencyMs: Long,
        val engineMode: String
    )

    fun generateReplyStream(
        context: Context,
        userMessage: String,
        history: List<Map<String, String>>,
        screenshotJson: String?,
        lang: String,
        onPartial: (String) -> Unit
    ): CoachReply {
        val t0 = System.nanoTime()

        if (!CoachModelManager.isModelDownloaded(context, lang)) {
            throw IllegalStateException("MODEL_NOT_DOWNLOADED")
        }
        if (!ensureLoaded(context, lang)) {
            throw IllegalStateException("INSUFFICIENT_RAM_OR_LOAD_ERROR")
        }

        val kbContext = CoachKnowledgeBase.buildRelevantContext(context, userMessage, screenshotJson)
        val prompt = buildChatMlPrompt(
            systemPrompt = systemPromptFor(lang),
            history = history,
            userMessage = userMessage,
            kbContext = kbContext,
            screenshotJson = screenshotJson
        )

        val sb = StringBuilder()
        val latch = CountDownLatch(1)
        val stopped = AtomicBoolean(false)
        var lastEmitMs = 0L

        synchronized(lock) {
            try {
                LlamaBridge.generateStream(
                    prompt = prompt,
                    callback = object : GenStream {
                        override fun onDelta(text: String) {
                            if (stopped.get()) return
                            sb.append(text)
                            val current = sb.toString()
                            for (marker in STOP_MARKERS) {
                                val idx = current.indexOf(marker)
                                if (idx >= 0) {
                                    stopped.set(true)
                                    val clean = current.substring(0, idx).trim()
                                    sb.setLength(0)
                                    sb.append(clean)
                                    onPartial(clean)
                                    tryCancelNative()
                                    latch.countDown()
                                    return
                                }
                            }
                            val nowMs = System.nanoTime() / 1_000_000L
                            if (nowMs - lastEmitMs >= 75L) {
                                lastEmitMs = nowMs
                                onPartial(current.trimStart())
                            }
                        }

                        override fun onComplete() {
                            latch.countDown()
                        }

                        override fun onError(message: String) {
                            Log.w(TAG, "Error en stream de Aureon: $message")
                            latch.countDown()
                        }
                    }
                )
                latch.await(STREAM_TIMEOUT_SECONDS, TimeUnit.SECONDS)
            } catch (e: Throwable) {
                Log.e(TAG, "Excepción generando respuesta de Aureon: ${e.message}", e)
            }
        }

        val finalText = sb.toString().trim()
        if (finalText.isEmpty()) {
            throw IllegalStateException("EMPTY_GENERATION")
        }
        onPartial(finalText)
        val ms = (System.nanoTime() - t0) / 1_000_000L
        Log.i(TAG, "Respuesta Aureon generada en ${ms}ms (${finalText.length} chars)")
        return CoachReply(text = finalText, latencyMs = ms, engineMode = "aureon_local_gguf")
    }

    private fun tryCancelNative() {
        try {
            val m = LlamaBridge::class.java.methods.firstOrNull {
                it.name == "nativeCancelGenerate" || it.name == "cancelGenerate"
            }
            m?.invoke(LlamaBridge)
        } catch (_: Throwable) {}
    }

    private fun buildChatMlPrompt(
        systemPrompt: String,
        history: List<Map<String, String>>,
        userMessage: String,
        kbContext: String,
        screenshotJson: String?
    ): String = buildString {
        append("<|im_start|>system\n")
        append(systemPrompt)
        append("<|im_end|>\n")

        // Solo últimos 2 turnos previos para mantener velocidad alta y baja latencia en CPU
        val recent = history.takeLast(2)
        for (turn in recent) {
            val role = turn["role"] ?: continue
            val content = turn["content"]?.trim() ?: continue
            if (content.isEmpty() || (role != "user" && role != "assistant")) continue
            append("<|im_start|>").append(role).append("\n")
            append(content.take(320))
            append("<|im_end|>\n")
        }

        append("<|im_start|>user\n")
        if (kbContext.isNotEmpty()) {
            append(kbContext).append("\n")
        }
        if (!screenshotJson.isNullOrBlank()) {
            append("[SCREENSHOT_DATA] ").append(screenshotJson.take(1500)).append("\n")
        }
        append(userMessage.trim())
        append("<|im_end|>\n<|im_start|>assistant\n")
    }
}
