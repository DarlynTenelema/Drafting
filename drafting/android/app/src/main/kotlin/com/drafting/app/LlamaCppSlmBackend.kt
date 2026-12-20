package com.drafting.app

import android.util.Log
import com.llamatik.library.platform.GenStream
import com.llamatik.library.platform.LlamaBridge
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Backend nativo llama.cpp (via Llamatik arm64-v8a) optimizado para latencia < 5 s
 * en dispositivos ARM big.LITTLE (ej. Infinix Hot 40 Pro — Helio G99: 2x A76 + 6x A55).
 *
 * Optimizaciones Capa A:
 * - contextLength = 384 (ahorra RAM y mejora localidad de caché L2/L3)
 * - numThreads = 2 (evita cuellos de sincronización con núcleos A55 y deja CPU a Wild Rift)
 * - useMmap = true, gpuLayers = 0
 * - Streaming real via LlamaBridge.generateStream con corte temprano y telemetría exacta
 */
class LlamaCppSlmBackend : LocalLlmEngine.NativeSlmBackend {

    companion object {
        private const val TAG = "LlamaCppSlmBackend"
        const val CONTEXT_LENGTH = 768
        const val DEFAULT_MAX_TOKENS = 160
        private const val STREAM_TIMEOUT_SECONDS = 24L

        private val STOP_MARKERS = listOf(
            "<|im_end|>",
            "<|endoftext|>",
            "\nPLAN A",
            "\nPlan A",
            "\n• Runas",
            "\n• Objetos",
            "\n• ",
            "\nAnálisis:"
        )
    }

    @Volatile
    private var loaded = false

    @Volatile
    private var loadedPath: String = ""

    @Volatile
    private var activeThreads: Int = LocalLlmEngine.MAX_CPU_THREADS

    private val lock = Any()

    override fun isLoaded(): Boolean = loaded

    override fun load(modelPath: String, threads: Int, grammarText: String): Boolean {
        synchronized(lock) {
            if (loaded && loadedPath == modelPath) return true
            val t0 = System.nanoTime()
            return try {
                val safeThreads = threads.coerceIn(1, 4)
                activeThreads = safeThreads
                // Llamatik 0.15.0 expone estos 5 parámetros en updateGenerateParams
                // (contextLength/numThreads los gestiona internamente el AAR en esta versión).
                LlamaBridge.updateGenerateParams(
                    temperature = 0.25f,
                    maxTokens = DEFAULT_MAX_TOKENS,
                    topP = 0.88f,
                    topK = 30,
                    repeatPenalty = 1.10f
                )
                val ok = LlamaBridge.initGenerateModel(modelPath)
                loaded = ok
                val loadMs = (System.nanoTime() - t0) / 1_000_000L
                if (ok) {
                    loadedPath = modelPath
                    Log.i(
                        TAG,
                        "[LocalLlmPerf] Modelo GGUF cargado en ${loadMs}ms (threads=$safeThreads, ctx=$CONTEXT_LENGTH): $modelPath"
                    )
                } else {
                    Log.w(TAG, "No se pudo inicializar el modelo GGUF (${loadMs}ms): $modelPath")
                }
                ok
            } catch (e: Throwable) {
                Log.e(TAG, "Error cargando llama.cpp: ${e.message}", e)
                loaded = false
                false
            }
        }
    }

    private fun buildChatMlPrompt(
        systemPrompt: String,
        userPrompt: String,
        assistantPrefix: String
    ): String = buildString {
        append("<|im_start|>system\n")
        append(systemPrompt.trim())
        append("<|im_end|>\n")
        append("<|im_start|>user\n")
        append(userPrompt.trim())
        append("<|im_end|>\n")
        append("<|im_start|>assistant\n")
        if (assistantPrefix.isNotEmpty()) {
            append(assistantPrefix)
        }
    }

    private fun cleanGeneratedTactic(raw: String): String {
        var text = raw
        for (marker in STOP_MARKERS) {
            val idx = text.indexOf(marker)
            if (idx >= 0) {
                text = text.substring(0, idx)
            }
        }
        return text
            .replace("**", "")
            .replace(Regex("""^[\s•\-:]*Táctica\s*:\s*""", RegexOption.IGNORE_CASE), "")
            .replace(Regex("""\[(?:PRIMER PICK|MITAD DE DRAFT|ÚLTIMO PICK|ESTRATEGIA DE PARTIDA)\]""", RegexOption.IGNORE_CASE), "")
            .replace(Regex("""\s+"""), " ")
            .trim()
    }

    private fun hasHitStopMarker(raw: String): Boolean {
        return STOP_MARKERS.any { raw.contains(it) }
    }

    private fun tryCancelNativeGeneration() {
        try {
            val method = LlamaBridge::class.java.methods.firstOrNull {
                it.name == "nativeCancelGenerate" || it.name == "cancelGenerate"
            }
            method?.invoke(LlamaBridge)
        } catch (_: Throwable) {
            // Si la versión de Llamatik no expone cancelación explícita, el tope maxTokens detiene pronto.
        }
    }

    override fun generate(systemPrompt: String, userJson: String, maxTokens: Int): String? {
        return generateStream(
            systemPrompt = systemPrompt,
            userPrompt = userJson,
            assistantPrefix = "",
            maxTokens = maxTokens,
            onPartial = {}
        )
    }

    override fun generateStream(
        systemPrompt: String,
        userPrompt: String,
        assistantPrefix: String,
        maxTokens: Int,
        onPartial: (String) -> Unit
    ): String? {
        synchronized(lock) {
            if (!loaded) return null
            try {
                LlamaBridge.updateGenerateParams(
                    temperature = 0.25f,
                    maxTokens = maxTokens.coerceIn(48, 220),
                    topP = 0.88f,
                    topK = 30,
                    repeatPenalty = 1.10f
                )
            } catch (_: Throwable) {}
            val tStart = System.nanoTime()
            var tFirstToken = 0L
            var chunkCount = 0
            val sb = StringBuilder()
            val stoppedEarly = AtomicBoolean(false)
            val latch = CountDownLatch(1)
            var lastUiEmitMs = 0L

            return try {
                val safeMax = maxTokens.coerceIn(32, 128)
                LlamaBridge.updateGenerateParams(
                    temperature = 0.25f,
                    maxTokens = safeMax,
                    topP = 0.88f,
                    topK = 30,
                    repeatPenalty = 1.10f
                )

                val chatMlPrompt = buildChatMlPrompt(systemPrompt, userPrompt, assistantPrefix)

                LlamaBridge.generateStream(
                    prompt = chatMlPrompt,
                    callback = object : GenStream {
                        override fun onDelta(text: String) {
                            if (stoppedEarly.get()) return
                            val now = System.nanoTime()
                            if (tFirstToken == 0L) {
                                tFirstToken = now
                            }
                            chunkCount++
                            sb.append(text)
                            val rawNow = sb.toString()

                            if (hasHitStopMarker(rawNow)) {
                                stoppedEarly.set(true)
                                val cleaned = cleanGeneratedTactic(rawNow)
                                if (cleaned.isNotBlank()) onPartial(cleaned)
                                tryCancelNativeGeneration()
                                latch.countDown()
                                return
                            }

                            val nowMs = now / 1_000_000L
                            if (nowMs - lastUiEmitMs >= 75L) {
                                lastUiEmitMs = nowMs
                                val cleaned = cleanGeneratedTactic(rawNow)
                                if (cleaned.isNotBlank()) {
                                    onPartial(cleaned)
                                }
                            }
                        }

                        override fun onComplete() {
                            latch.countDown()
                        }

                        override fun onError(message: String) {
                            Log.w(TAG, "Error en generateStream: $message")
                            latch.countDown()
                        }
                    }
                )

                latch.await(STREAM_TIMEOUT_SECONDS, TimeUnit.SECONDS)

                val tEnd = System.nanoTime()
                val totalMs = (tEnd - tStart) / 1_000_000L
                val ttftMs = if (tFirstToken > 0L) (tFirstToken - tStart) / 1_000_000L else totalMs
                val decodeMs = if (tFirstToken > 0L) ((tEnd - tFirstToken) / 1_000_000L).coerceAtLeast(1L) else 1L
                val chunksPerSec = (chunkCount * 1000.0) / decodeMs

                val finalText = cleanGeneratedTactic(sb.toString())
                Log.i(
                    TAG,
                    "[LocalLlmPerf] ttft=${ttftMs}ms | decode=${decodeMs}ms | chunks=$chunkCount | " +
                        "speed=${"%.1f".format(chunksPerSec)} ch/s | total=${totalMs}ms | " +
                        "threads=$activeThreads | ctx=$CONTEXT_LENGTH | earlyStop=${stoppedEarly.get()}"
                )

                if (finalText.isNotBlank()) {
                    onPartial(finalText)
                    finalText
                } else {
                    null
                }
            } catch (e: Throwable) {
                Log.e(TAG, "Error generando respuesta streaming con llama.cpp: ${e.message}", e)
                null
            }
        }
    }

    override fun unload() {
        synchronized(lock) {
            if (!loaded) return
            try {
                LlamaBridge.shutdown()
            } catch (e: Throwable) {
                Log.w(TAG, "Error liberando llama.cpp: ${e.message}")
            } finally {
                loaded = false
                loadedPath = ""
            }
        }
    }
}
