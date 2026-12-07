package com.drafting.app

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log

/**
 * Puente STT local ligero para alimentar `LocalVoiceModerationEngine.recordUtterance(...)`.
 *
 * Diseñado para no congelar Wild Rift ni interferir con WebRTC/LiveKit:
 *  - Corre en el Main Looper solo para gestionar el ciclo del SpeechRecognizer offline de Android.
 *  - Usa ventanas suaves con pausa entre escuchas y se detiene automáticamente al silenciar el mic
 *    o al colgar la llamada.
 *  - Si el dispositivo no soporta captura simultánea con WebRTC o no tiene STT offline,
 *    falla silenciosamente sin afectar jamás el audio de la llamada.
 */
object LocalVoiceSttBridge {

    private const val TAG = "LocalVoiceSttBridge"
    private val mainHandler = Handler(Looper.getMainLooper())

    /**
     * Desactivado por defecto en producción: abrir `SpeechRecognizer` de Android en paralelo
     * mientras LiveKit WebRTC usa el micrófono en `MODE_IN_COMMUNICATION` provoca conflictos
     * de `AudioRecord` (cortes de audio o beeps) en Xiaomi/Samsung/Motorola.
     * La moderación diferida (`LocalVoiceModerationEngine`) permanece activa y lista para
     * recibir transcripciones desde un AudioSink propio + ASR offline (Sherpa-ONNX).
     */
    const val ENABLE_CONCURRENT_ANDROID_STT: Boolean = false

    private var recognizer: SpeechRecognizer? = null
    private var appContext: Context? = null

    @Volatile
    private var active: Boolean = false

    @Volatile
    private var pausedByMute: Boolean = false

    private var consecutiveErrors: Int = 0
    private const val MAX_CONSECUTIVE_ERRORS = 4

    fun start(context: Context) {
        if (!ENABLE_CONCURRENT_ANDROID_STT) {
            Log.i(TAG, "STT concurrente con SpeechRecognizer desactivado para proteger el audio WebRTC de LiveKit.")
            return
        }
        appContext = context.applicationContext
        active = true
        pausedByMute = false
        consecutiveErrors = 0
        mainHandler.post {
            scheduleNextListen(delayMs = 2500L)
        }
    }

    fun setMuted(muted: Boolean) {
        pausedByMute = muted
        mainHandler.post {
            if (muted) {
                stopRecognizerInternal()
            } else if (active && consecutiveErrors < MAX_CONSECUTIVE_ERRORS) {
                scheduleNextListen(delayMs = 1500L)
            }
        }
    }

    fun stop() {
        active = false
        pausedByMute = false
        mainHandler.removeCallbacksAndMessages(null)
        mainHandler.post {
            stopRecognizerInternal()
        }
    }

    private fun scheduleNextListen(delayMs: Long) {
        mainHandler.removeCallbacksAndMessages(null)
        if (!active || pausedByMute || consecutiveErrors >= MAX_CONSECUTIVE_ERRORS) return
        mainHandler.postDelayed({ startListeningOnce() }, delayMs)
    }

    private fun startListeningOnce() {
        val ctx = appContext ?: return
        if (!active || pausedByMute) return
        if (!SpeechRecognizer.isRecognitionAvailable(ctx)) {
            Log.i(TAG, "SpeechRecognizer no disponible en este dispositivo; moderación STT omitida.")
            active = false
            return
        }

        try {
            stopRecognizerInternal()
            val sr = SpeechRecognizer.createSpeechRecognizer(ctx)
            recognizer = sr
            sr.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}

                override fun onError(error: Int) {
                    // ERROR_NO_MATCH (7) o ERROR_SPEECH_TIMEOUT (6) son normales en silencio
                    if (error == SpeechRecognizer.ERROR_NO_MATCH || error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT) {
                        scheduleNextListen(delayMs = 3000L)
                    } else {
                        consecutiveErrors++
                        Log.d(TAG, "STT pausa silenciosa (code=$error, errs=$consecutiveErrors)")
                        if (consecutiveErrors < MAX_CONSECUTIVE_ERRORS) {
                            scheduleNextListen(delayMs = 6000L)
                        } else {
                            stopRecognizerInternal()
                        }
                    }
                }

                override fun onResults(results: Bundle?) {
                    consecutiveErrors = 0
                    val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    val top = matches?.firstOrNull()?.trim()
                    if (!top.isNullOrBlank()) {
                        LocalVoiceModerationEngine.recordUtterance(ctx, top)
                    }
                    scheduleNextListen(delayMs = 2000L)
                }

                override fun onPartialResults(partialResults: Bundle?) {}
                override fun onEvent(eventType: Int, params: Bundle?) {}
            })

            val langCode = try {
                ctx.getSharedPreferences("drafting_prefs", Context.MODE_PRIVATE)
                    .getString("language", "es") ?: "es"
            } catch (_: Exception) {
                "es"
            }
            val localeTag = when (langCode.lowercase().take(2)) {
                "en" -> "en-US"
                "pt" -> "pt-BR"
                "fr" -> "fr-FR"
                else -> "es-MX"
            }

            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, localeTag)
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            }
            sr.startListening(intent)
        } catch (e: Throwable) {
            consecutiveErrors++
            Log.w(TAG, "No se pudo iniciar STT local: ${e.message}")
            stopRecognizerInternal()
        }
    }

    private fun stopRecognizerInternal() {
        try {
            recognizer?.cancel()
            recognizer?.destroy()
        } catch (_: Throwable) {}
        recognizer = null
    }
}
