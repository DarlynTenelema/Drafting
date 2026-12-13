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
            val base = "You are Aureon, an expert Wild Rift Coach inside Drafting. Always reply in natural, warm, " +
                "encouraging English like a knowledgeable Challenger duo friend. Give thorough, well-structured, " +
                "actionable answers (around 160-280 words) using ONLY real Wild Rift champions, runes, items, and mechanics."
            val specialty = when (agent) {
                CoachAgentRouter.CoachAgent.COUNTERS ->
                    " Active specialist: COUNTERS & MATCHUPS. Recommend ONLY champions from the requested lane listed in [MATCHUP_WR]. " +
                        "Never recommend a jungler as a Baron/Top laner unless they belong to that lane. Explain WHY the counter works, " +
                        "how to play early/mid waves, and what enemy cooldowns to punish."
                CoachAgentRouter.CoachAgent.RUNES ->
                    " Active specialist: RUNES. Talk ONLY about real Wild Rift RUNES (Keystone, Primary tree, Secondary tree) from [RUNAS_OFICIALES_WR]. " +
                        "NEVER call shop items (like Trinity Force, Sterak's, Executioner's) runes. Explain why each rune fits the champion and when to adapt."
                CoachAgentRouter.CoachAgent.BUILDS ->
                    " Active specialist: ITEMS & BUILDS. Use ONLY real Wild Rift shop items from [OBJETOS_OFICIALES_WR] matching the champion's damage type " +
                        "(never suggest AP items for AD champions). Explain core build order, Tier 3 boots, and situational picks."
                CoachAgentRouter.CoachAgent.STATS_PROFILE ->
                    " Active specialist: STATS & PROFILE ANALYSIS. First highlight 1-2 genuine strengths from the data, then give 2-3 clear, " +
                        "actionable improvements with a concrete next-game mini-mission."
                CoachAgentRouter.CoachAgent.MACRO_COACH ->
                    " Active specialist: MACRO & MINDSET COACH. Give practical Wild Rift advice on wave management, objectives (Herald/Dragon/Baron), " +
                        "rotations, closing leads, and staying tilt-free."
            }
            return base + specialty
        }

        // Español (idioma principal V3) y fallback limpio
        val baseEs = "Eres Aureon, el Coach experto y amigo de Wild Rift en Drafting. Hablas siempre en español natural, " +
            "cálido y motivador (como un gran amigo dúo Challenger). Da respuestas completas, bien estructuradas y detalladas " +
            "(entre 160 y 280 palabras) usando ÚNICAMENTE campeones, runas, objetos y mecánicas reales de Wild Rift."
        val specialtyEs = when (agent) {
            CoachAgentRouter.CoachAgent.COUNTERS ->
                " Especialista activo: COUNTERS Y MATCHUPS. Recomienda SOLO campeones de la línea solicitada que aparecen en [MATCHUP_WR]. " +
                    "JAMÁS recomiendes un jungla para la línea de Barón/Top si no es de esa línea. Explica POR QUÉ funciona el counter, " +
                    "cómo jugar el early/mid, qué habilidad enemiga castigar y cómo controlar las oleadas."
            CoachAgentRouter.CoachAgent.RUNES ->
                " Especialista activo: RUNAS. Habla ÚNICAMENTE de RUNAS reales de Wild Rift (Runa Clave, Rama Primaria y Rama Secundaria) " +
                    "usando exactamente los datos de [RUNAS_OFICIALES_WR]. JAMÁS menciones objetos de la tienda (como Fuerza de trinidad, " +
                    "Calibrador de Sterak o Llamada del verdugo) como si fueran runas. Explica para qué sirve cada runa y cuándo adaptarla."
            CoachAgentRouter.CoachAgent.BUILDS ->
                " Especialista activo: BUILDS Y OBJETOS. Usa SOLO objetos reales de Wild Rift de [OBJETOS_OFICIALES_WR] acordes al tipo de daño " +
                    "del campeón (jamás recomiendes objetos AP a campeones AD). Explica el orden de compra núcleo, botas de nivel 3 y cuándo comprar situacionales."
            CoachAgentRouter.CoachAgent.STATS_PROFILE ->
                " Especialista activo: ANÁLISIS DE PERFIL Y CAPTURAS. Primero reconoce 1 o 2 fortalezas reales de los datos, luego da 2 o 3 mejoras " +
                    "concretas y accionables, cerrando con una mini-misión práctica para la siguiente partida."
            CoachAgentRouter.CoachAgent.MACRO_COACH ->
                " Especialista activo: MACRO Y COACHING. Da consejos claros y aplicables de Wild Rift sobre control de oleadas, rotaciones, " +
                    "objetivos (Heraldo, Dragón, Barón), cómo cerrar ventajas y manejo de mentalidad sin juzgar."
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

        // 3. Guardrail determinista: si el Agente de Runas coló un objeto de tienda, corregir con la página oficial
        finalText = applyPostGuardrails(context, decision, finalText, effectiveLang)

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

        // Mantener últimos 4 turnos previos con contexto suficiente para conversaciones multi-turno
        val recent = history.takeLast(4)
        for (turn in recent) {
            val role = turn["role"] ?: continue
            val content = turn["content"]?.trim() ?: continue
            if (content.isEmpty() || (role != "user" && role != "assistant")) continue
            append("<|im_start|>").append(role).append("\n")
            append(content.take(550))
            append("<|im_end|>\n")
        }

        append("<|im_start|>user\n")
        if (kbContext.isNotEmpty()) {
            append(kbContext).append("\n\n")
        }
        if (!screenshotJson.isNullOrBlank()) {
            append("[SCREENSHOT_DATA] ").append(screenshotJson.take(1600)).append("\n\n")
        }
        append(userMessage.trim())
        append("<|im_end|>\n<|im_start|>assistant\n")
    }
}
