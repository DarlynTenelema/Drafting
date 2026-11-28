package com.drafting.app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.util.Log
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

/**
 * Motor de Voz Humana Local (Piper / VITS ONNX vía Sherpa-ONNX) para Android 100% offline.
 *
 * Cómo funciona:
 *  - Los archivos de la voz personalizada entrenada (model.onnx, tokens.txt y carpeta espeak-ng-data)
 *    se guardan en `context.filesDir/local_voice/`.
 *  - Si el AAR oficial de `sherpa-onnx` está incluido en `app/libs/` y existe el pack de voz,
 *    sintetiza audio neural humano (< 300 ms por frase en Helio G99) y lo reproduce por AudioTrack.
 *  - Si aún no se ha instalado el pack de voz o el AAR, devuelve `false` limpiamente para que
 *    CaptureService use el TTS estándar de Android sin interrupciones.
 */
object LocalVoiceEngine {

    private const val TAG = "LocalVoiceEngine"
    const val VOICE_DIR_NAME = "local_voice"
    const val MODEL_ONNX_NAME = "voice_model.onnx"
    const val TOKENS_FILE_NAME = "tokens.txt"
    const val ESPEAK_DIR_NAME = "espeak-ng-data"

    @Volatile
    private var activeTrack: AudioTrack? = null

    @Volatile
    private var isSpeakingFlag: Boolean = false

    @Volatile
    private var ttsInstance: Any? = null

    @Volatile
    private var ttsLoadedDir: String = ""

    private val lock = Any()

    fun getVoiceDir(context: Context): File {
        val dir = File(context.filesDir, VOICE_DIR_NAME)
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    fun isVoiceInstalled(context: Context): Boolean {
        val dir = getVoiceDir(context)
        val model = File(dir, MODEL_ONNX_NAME)
        val tokens = File(dir, TOKENS_FILE_NAME)
        return model.exists() && model.length() > 1024 * 1024L && tokens.exists()
    }

    fun isSherpaRuntimeAvailable(): Boolean {
        return try {
            Class.forName("com.k2fsa.sherpa.onnx.OfflineTts")
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun isReady(context: Context): Boolean = isVoiceInstalled(context) && isSherpaRuntimeAvailable()

    /**
     * Descarga el archivo .onnx y tokens.txt de una voz personalizada desde Hugging Face / CDN.
     */
    fun downloadVoicePackAsync(
        context: Context,
        modelOnnxUrl: String,
        tokensUrl: String,
        onComplete: (Boolean, String) -> Unit
    ) {
        thread(name = "LocalVoiceDownloader") {
            try {
                val dir = getVoiceDir(context)
                downloadSingleFile(modelOnnxUrl, File(dir, MODEL_ONNX_NAME))
                downloadSingleFile(tokensUrl, File(dir, TOKENS_FILE_NAME))
                release()
                onComplete(true, dir.absolutePath)
            } catch (e: Exception) {
                Log.e(TAG, "Error descargando pack de voz local: ${e.message}", e)
                onComplete(false, e.message ?: "Error descargando voz local")
            }
        }
    }

    private fun downloadSingleFile(urlStr: String, target: File) {
        val tmp = File(target.parentFile, "${target.name}.part")
        var conn: HttpURLConnection? = null
        try {
            conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 20_000
                readTimeout = 60_000
                instanceFollowRedirects = true
            }
            if (conn.responseCode !in 200..299) {
                throw IllegalStateException("HTTP ${conn.responseCode} descargando ${target.name}")
            }
            conn.inputStream.use { input ->
                FileOutputStream(tmp).use { out ->
                    input.copyTo(out, bufferSize = 64 * 1024)
                }
            }
            if (target.exists()) target.delete()
            if (!tmp.renameTo(target)) {
                throw IllegalStateException("No se pudo guardar ${target.name}")
            }
        } finally {
            conn?.disconnect()
            if (tmp.exists()) tmp.delete()
        }
    }

    /**
     * Inicializa Sherpa-ONNX OfflineTts (VITS / Piper) usando reflexión segura para que el proyecto
     * compile sin obligar a tener el AAR hasta que el usuario integre su voz entrenada.
     */
    private fun ensureInitialized(context: Context): Any? {
        synchronized(lock) {
            if (!isReady(context)) return null
            val dir = getVoiceDir(context)
            if (ttsInstance != null && ttsLoadedDir == dir.absolutePath) {
                return ttsInstance
            }
            return try {
                val vitsCls = Class.forName("com.k2fsa.sherpa.onnx.OfflineTtsVitsModelConfig")
                val modelCfgCls = Class.forName("com.k2fsa.sherpa.onnx.OfflineTtsModelConfig")
                val cfgCls = Class.forName("com.k2fsa.sherpa.onnx.OfflineTtsConfig")
                val ttsCls = Class.forName("com.k2fsa.sherpa.onnx.OfflineTts")

                val modelPath = File(dir, MODEL_ONNX_NAME).absolutePath
                val tokensPath = File(dir, TOKENS_FILE_NAME).absolutePath
                val dataDir = File(dir, ESPEAK_DIR_NAME).takeIf { it.exists() }?.absolutePath ?: ""

                val vitsCfg = vitsCls.getDeclaredConstructor().newInstance()
                vitsCls.getMethod("setModel", String::class.java).invoke(vitsCfg, modelPath)
                vitsCls.getMethod("setTokens", String::class.java).invoke(vitsCfg, tokensPath)
                if (dataDir.isNotEmpty()) {
                    vitsCls.getMethod("setDataDir", String::class.java).invoke(vitsCfg, dataDir)
                }

                val modelCfg = modelCfgCls.getDeclaredConstructor().newInstance()
                modelCfgCls.getMethod("setVits", vitsCls).invoke(modelCfg, vitsCfg)
                modelCfgCls.getMethod("setNumThreads", Int::class.javaPrimitiveType).invoke(modelCfg, 2)
                modelCfgCls.getMethod("setProvider", String::class.java).invoke(modelCfg, "cpu")

                val cfg = cfgCls.getDeclaredConstructor().newInstance()
                cfgCls.getMethod("setModel", modelCfgCls).invoke(cfg, modelCfg)

                val instance = ttsCls.getConstructor(android.content.res.AssetManager::class.java, cfgCls)
                    .newInstance(null, cfg)
                ttsInstance = instance
                ttsLoadedDir = dir.absolutePath
                Log.i(TAG, "Voz neuronal local Sherpa-ONNX inicializada: $modelPath")
                instance
            } catch (e: Throwable) {
                Log.w(TAG, "No se pudo inicializar Sherpa-ONNX: ${e.message}")
                null
            }
        }
    }

    /**
     * Sintetiza y reproduce el texto en un hilo secundario usando la voz humana local.
     * Devuelve `true` si se inició la reproducción neural; `false` para usar fallback de Android TTS.
     */
    fun speak(
        context: Context,
        text: String,
        speakerId: Int = 0,
        speed: Float = 1.05f,
        onStart: () -> Unit = {},
        onComplete: () -> Unit = {}
    ): Boolean {
        if (text.isBlank() || !isReady(context)) return false
        stop()

        thread(name = "LocalVoiceSpeak") {
            try {
                val engine = ensureInitialized(context) ?: run {
                    onComplete()
                    return@thread
                }
                isSpeakingFlag = true
                onStart()

                val genMethod = engine.javaClass.getMethod(
                    "generate",
                    String::class.java,
                    Int::class.javaPrimitiveType,
                    Float::class.javaPrimitiveType
                )
                val audioObj = genMethod.invoke(engine, text, speakerId, speed) ?: run {
                    isSpeakingFlag = false
                    onComplete()
                    return@thread
                }

                val samples = audioObj.javaClass.getMethod("getSamples").invoke(audioObj) as? FloatArray
                val sampleRate = (audioObj.javaClass.getMethod("getSampleRate").invoke(audioObj) as? Int) ?: 22050
                if (samples == null || samples.isEmpty()) {
                    isSpeakingFlag = false
                    onComplete()
                    return@thread
                }

                playFloatPcm(samples, sampleRate)
            } catch (e: Throwable) {
                Log.e(TAG, "Error reproduciendo voz local Sherpa-ONNX: ${e.message}", e)
            } finally {
                isSpeakingFlag = false
                onComplete()
            }
        }
        return true
    }

    private fun playFloatPcm(samples: FloatArray, sampleRate: Int) {
        val pcm16 = ShortArray(samples.size) { i ->
            (samples[i].coerceIn(-1f, 1f) * 32767f).toInt().toShort()
        }
        val minBuf = AudioTrack.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(4096)

        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANT)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(sampleRate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build()
            )
            .setBufferSizeInBytes(minBuf)
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()

        activeTrack = track
        try {
            track.play()
            var offset = 0
            val chunk = 2048
            while (offset < pcm16.size && isSpeakingFlag) {
                val count = minOf(chunk, pcm16.size - offset)
                track.write(pcm16, offset, count)
                offset += count
            }
        } finally {
            try {
                track.stop()
                track.release()
            } catch (_: Exception) {}
            if (activeTrack === track) activeTrack = null
        }
    }

    fun stop() {
        isSpeakingFlag = false
        try {
            activeTrack?.stop()
            activeTrack?.release()
        } catch (_: Exception) {}
        activeTrack = null
    }

    fun release() {
        stop()
        synchronized(lock) {
            try {
                ttsInstance?.javaClass?.getMethod("release")?.invoke(ttsInstance)
            } catch (_: Throwable) {}
            ttsInstance = null
            ttsLoadedDir = ""
        }
    }
}
