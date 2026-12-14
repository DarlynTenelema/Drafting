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
 * Motor de Inferencia Local V3 Multi-Agente exclusivo de Aureon Coach.
 *
 * Arquitectura:
 *  - Enrutador determinista (`CoachAgentRouter`) selecciona 1 de 5 agentes especializados en <1 ms.
 *  - Mini-RAG aislado por agente (`CoachKnowledgeBase.buildAgentContext`) evita mezclar runas/objetos/roles.
 *  - Presupuesto de calidad calibrado: hasta 420 tokens y timeout de 120s para respuestas completas,
 *    profundas y bien estructuradas dentro de la ventana de 1-2 minutos.
 *  - Exclusión mutua segura en RAM: libera `LocalLlmEngine` (Draft V3) antes de cargar Aureon.
 *  - Guardrail post-generación para impedir que el Agente de Runas confunda objetos con runas.
 */
object CoachLlmEngine {

    private const val TAG = "CoachLlmEngine"
    private const val MIN_FREE_RAM_MB_FOR_COACH = 1150L
    private const val COACH_MAX_TOKENS = 420
    private const val STREAM_TIMEOUT_SECONDS = 120L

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

    private fun systemPromptFor(lang: String, agent: CoachAgentRouter.CoachAgent): String {
        val code = lang.lowercase().take(2)
        if (code == "en") {
            val base = "You are Aureon, a warm, expert Wild Rift Coach in Drafting. Reply in natural English with clear, structured, actionable advice using ONLY real Wild Rift data."
            val specialty = when (agent) {
                CoachAgentRouter.CoachAgent.COUNTERS ->
                    " Specialist: COUNTERS. Recommend ONLY lane-matched counters from [MATCHUP_WR]. Explain why the #1 pick works and how to play the lane."
                CoachAgentRouter.CoachAgent.RUNES ->
                    " Specialist: RUNES. Use ONLY real Wild Rift runes from [RUNAS_OFICIALES_WR] (Keystone, Primary, Secondary). NEVER mention shop items as runes."
                CoachAgentRouter.CoachAgent.BUILDS ->
                    " Specialist: BUILDS. Use ONLY real Wild Rift items from [OBJETOS_OFICIALES_WR] matching the champion's damage type, plus Tier 3 boots and situational buys."
                CoachAgentRouter.CoachAgent.STATS_PROFILE ->
                    " Specialist: STATS. Highlight 1-2 strengths, then 2 actionable improvements and a next-game mini-mission."
                CoachAgentRouter.CoachAgent.MACRO_COACH ->
                    " Specialist: MACRO & MINDSET. Give practical Wild Rift advice on waves, objectives, closing leads, and staying tilt-free."
            }
            return base + specialty
        }

        val baseEs = "Eres Aureon, el Coach experto y amigo de Wild Rift en Drafting. Responde en español natural, cálido y bien estructurado usando SOLO datos reales de Wild Rift."
        val specialtyEs = when (agent) {
            CoachAgentRouter.CoachAgent.COUNTERS ->
                " Especialista: COUNTERS. Recomienda SOLO los counters de la línea indicada en [MATCHUP_WR]. Explica por qué funciona el counter #1 y cómo jugar la línea."
            CoachAgentRouter.CoachAgent.RUNES ->
                " Especialista: RUNAS. Usa ÚNICAMENTE las runas reales de [RUNAS_OFICIALES_WR] (Runa Clave, Rama Primaria y Secundaria). JAMÁS menciones objetos de tienda como runas."
            CoachAgentRouter.CoachAgent.BUILDS ->
                " Especialista: BUILDS. Usa SOLO los objetos reales de [OBJETOS_OFICIALES_WR] acordes al tipo de daño, botas nivel 3 y situacionales."
            CoachAgentRouter.CoachAgent.STATS_PROFILE ->
                " Especialista: ESTADÍSTICAS. Destaca 1-2 fortalezas, da 2 mejoras concretas y cierra con una mini-misión."
            CoachAgentRouter.CoachAgent.MACRO_COACH ->
                " Especialista: MACRO Y COACHING. Da consejos prácticos de Wild Rift sobre oleadas, objetivos, cerrar ventajas y mentalidad."
        }
        return baseEs + specialtyEs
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
                    temperature = 0.38f,
                    maxTokens = COACH_MAX_TOKENS,
                    topP = 0.88f,
                    topK = 35,
                    repeatPenalty = 1.12f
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
        val effectiveLang = lang.takeIf { it.isNotBlank() } ?: CoachModelManager.getActiveLanguage(context)

        if (!CoachModelManager.isModelDownloaded(context, effectiveLang)) {
            throw IllegalStateException("MODEL_NOT_DOWNLOADED")
        }
        if (!ensureLoaded(context, effectiveLang)) {
            throw IllegalStateException("INSUFFICIENT_RAM_OR_LOAD_ERROR")
        }

        // 1. Enrutamiento Multi-Agente determinista (<1 ms)
        val knownChamps = CoachKnowledgeBase.getKnownChampionsMap(context)
        val decision = CoachAgentRouter.route(
            userMessage = userMessage,
            history = history,
            screenshotJson = screenshotJson,
            knownChampions = knownChamps
        )
        Log.i(
            TAG,
            "Agente=${decision.agent.tag} | Lane=${decision.requestedLane ?: "auto"} | Champs=${decision.matchedChampions}"
        )

        // 2. Contexto RAG estrictamente aislado para el agente activo
        val kbContext = CoachKnowledgeBase.buildAgentContext(
            context = context,
            decision = decision,
            userText = userMessage,
            screenshotJson = screenshotJson,
            lang = effectiveLang
        )

        val prompt = buildChatMlPrompt(
            systemPrompt = systemPromptFor(effectiveLang, decision.agent),
            agent = decision.agent,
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

        var finalText = sb.toString().trim()
        if (finalText.isEmpty()) {
            throw IllegalStateException("EMPTY_GENERATION")
        }

        // 3. Guardrail determinista + limpieza de cortes a mitad de palabra
        finalText = applyPostGuardrails(context, decision, finalText, effectiveLang)
        finalText = trimIncompleteEnding(finalText)

        onPartial(finalText)
        val ms = (System.nanoTime() - t0) / 1_000_000L
        Log.i(TAG, "Respuesta Aureon [${decision.agent.tag}] generada en ${ms}ms (${finalText.length} chars)")
        return CoachReply(
            text = finalText,
            latencyMs = ms,
            engineMode = "aureon_v3_${decision.agent.tag.lowercase()}"
        )
    }

    private fun applyPostGuardrails(
        context: Context,
        decision: CoachAgentRouter.RoutingDecision,
        rawText: String,
        lang: String
    ): String {
        if (decision.agent == CoachAgentRouter.CoachAgent.RUNES) {
            val badItem = CoachKnowledgeBase.findShopItemMentioned(context, rawText)
            val champ = decision.primaryChampion
            val officialRunes = CoachKnowledgeBase.getOfficialRunesFor(context, champ)
            if (badItem != null && !champ.isNullOrBlank() && !officialRunes.isNullOrBlank()) {
                Log.w(TAG, "Guardrail RUNES activado: se detectó ítem '$badItem' en respuesta de runas para $champ")
                val parts = officialRunes.split("|").map { it.trim() }.filter { it.isNotEmpty() }
                val keystone = parts.getOrNull(0) ?: officialRunes
                val primary = parts.getOrNull(1) ?: ""
                val secondary = parts.getOrNull(2) ?: ""
                return if (lang.lowercase().startsWith("en")) {
                    buildString {
                        append("Great question! Here is the verified Wild Rift rune page for **$champ**:\n\n")
                        append("### Recommended Runes for $champ\n")
                        append("- **Keystone:** **$keystone**\n")
                        if (primary.isNotEmpty()) append("- **Primary Tree:** $primary\n")
                        if (secondary.isNotEmpty()) append("- **Secondary Tree:** $secondary\n")
                        append("\n**Why it works:** **$keystone** maximizes $champ's combat value in trades and skirmishes, while the minor runes reinforce your early laning and scaling. ")
                        append("If you tell me who you're facing in lane, I can also suggest whether to adjust your defensive secondary rune!")
                    }
                } else {
                    buildString {
                        append("¡Excelente pregunta! Para **$champ** en Wild Rift, esta es la página de runas verificada que mejor rinde:\n\n")
                        append("### Runas recomendadas para $champ\n")
                        append("- **Runa Clave:** **$keystone**\n")
                        if (primary.isNotEmpty()) append("- **Rama Primaria:** $primary\n")
                        if (secondary.isNotEmpty()) append("- **Rama Secundaria:** $secondary\n")
                        append("\n**Por qué funciona:** **$keystone** potencia al máximo los intercambios y peleas de $champ, mientras que las runas menores te dan estabilidad en fase de líneas y mejor escalado al mid/late game. ")
                        append("¿Quieres que también revisemos los objetos núcleo o cómo adaptar la runa secundaria según tu rival de línea?")
                    }
                }
            }
        }
        return rawText
    }

    /**
     * Si el modelo alcanzó el límite de contexto/tokens a mitad de una palabra (ej. "alta mo"),
     * recorta limpiamente hasta el último cierre de oración completo para que nunca se vea cortado.
     */
    private fun trimIncompleteEnding(text: String): String {
        val t = text.trim()
        if (t.isEmpty()) return t
        val lastChar = t.last()
        if (lastChar == '.' || lastChar == '!' || lastChar == '?' || lastChar == ')' || lastChar == '*') {
            return t
        }
        val lastPunct = maxOf(t.lastIndexOf('.'), t.lastIndexOf('!'), t.lastIndexOf('?'))
        return if (lastPunct > (t.length * 0.55).toInt()) {
            t.substring(0, lastPunct + 1).trim()
        } else {
            t
        }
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
        agent: CoachAgentRouter.CoachAgent,
        history: List<Map<String, String>>,
        userMessage: String,
        kbContext: String,
        screenshotJson: String?
    ): String = buildString {
        append("<|im_start|>system\n")
        append(systemPrompt)
        append("<|im_end|>\n")

        // Aislamiento de historial por agente:
        // En agentes de consulta puntual (COUNTERS, RUNAS, BUILDS), CoachAgentRouter ya heredó
        // el campeón/línea del turno previo si hizo falta. No inyectar ensayos largos anteriores
        // evita que el SLM 1.5B repita el turno anterior y preserva toda la ventana de contexto.
        val includeHistory = agent == CoachAgentRouter.CoachAgent.MACRO_COACH ||
            agent == CoachAgentRouter.CoachAgent.STATS_PROFILE
        if (includeHistory) {
            val recent = history.takeLast(2)
            for (turn in recent) {
                val role = turn["role"] ?: continue
                val content = turn["content"]?.trim() ?: continue
                if (content.isEmpty() || (role != "user" && role != "assistant")) continue
                append("<|im_start|>").append(role).append("\n")
                append(content.take(240))
                append("<|im_end|>\n")
            }
        }

        append("<|im_start|>user\n")
        if (kbContext.isNotEmpty()) {
            append(kbContext).append("\n\n")
        }
        if (!screenshotJson.isNullOrBlank()) {
            append("[SCREENSHOT_DATA] ").append(screenshotJson.take(1200)).append("\n\n")
        }
        append(userMessage.trim())
        append("<|im_end|>\n<|im_start|>assistant\n")
    }
}
