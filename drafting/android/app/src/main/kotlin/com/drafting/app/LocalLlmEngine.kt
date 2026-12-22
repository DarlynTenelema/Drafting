package com.drafting.app

import android.app.ActivityManager
import android.content.Context
import android.util.Log
import kotlin.concurrent.thread

/**
 * Motor de Inferencia Local Ultra-Ligero (Capa A — Arquitectura Skeleton-First).
 *
 * Flujo optimizado (< 0.2 s visual útil, 3–5 s total en Helio G99 con Wild Rift abierto):
 *  1. DraftMathEngine (< 1 ms): Poda por rol + vectores de 143 campeones → Top 3, runas y objetos verificados.
 *  2. Esqueleto Determinista (< 0.1 ms): Emite de inmediato PLAN A + Runas + Objetos + Plan B/C a la UI.
 *  3. Micro-SLM Local en streaming (max 72 tokens, prompt ~85 tokens, 2 hilos A76, ctx=384):
 *     Redacta únicamente las 2 frases de táctica personalizada en vivo sobre la línea `• Táctica:`.
 */
object LocalLlmEngine {

    private const val TAG = "LocalLlmEngine"

    // En ARM big.LITTLE (ej. Helio G99: 2x A76 + 6x A55), 2 hilos evitan esperas en los A55
    // y mantienen fluido Wild Rift en segundo plano.
    const val MAX_CPU_THREADS = 2
    private const val MIN_FREE_RAM_MB_FOR_SLM = 1100L
    private const val TACTIC_MAX_TOKENS_V3 = 72
    private const val TACTIC_MAX_TOKENS_V4 = 190

    data class LocalDraftResponse(
        val recommendation: String,
        val compactDisplayText: String,
        val voiceScript: String,
        val draftContext: String,
        val slmInputJson: String,
        val latencyMs: Double,
        val engineMode: String // "math_instant" | "skeleton_plus_slm"
    )

    interface NativeSlmBackend {
        fun isLoaded(): Boolean
        fun load(modelPath: String, threads: Int, grammarText: String): Boolean
        fun generate(systemPrompt: String, userJson: String, maxTokens: Int): String?
        fun generateStream(
            systemPrompt: String,
            userPrompt: String,
            assistantPrefix: String,
            maxTokens: Int,
            onPartial: (String) -> Unit
        ): String?
        fun unload()
    }

    @Volatile
    var slmBackend: NativeSlmBackend? = LlamaCppSlmBackend()

    @Volatile
    private var isWarmingUp = false

    // Prompts ultra-compactos por idioma y modo V4.1 (INDEX, LABORATORIO, LIBRO)
    private fun systemPromptFor(lang: String, isV4: Boolean = false, mode: String = "INDEX"): String {
        val code = lang.lowercase().take(2)
        if (isV4) {
            return when (mode.uppercase()) {
                "LABORATORIO" -> when (code) {
                    "en" ->
                        "You are Drafting's V4 Wild Rift Draft Lab analyst. Speak directly in clear English, NO asterisks or " +
                            "lists. Use ONLY the provided JSON data (including newly added patch champions, runes, or items). " +
                            "Explain in 3 to 4 sentences: how your champion matches up against the lane rival and threats, why " +
                            "the runes and Tier 3 boots fit, the exact reason for situational items, and the patch objective priority."
                    else ->
                        "Eres el analista de Laboratorio de Draft V4 de Wild Rift en Drafting. Habla en español claro y directo, " +
                            "SIN asteriscos ni listas. Usa EXCLUSIVAMENTE los datos del JSON (incluyendo campeones, runas u objetos " +
                            "nuevos de parche). Explica en 3 a 4 frases: cómo encaja tu campeón frente a su rival de línea y amenazas, " +
                            "por qué se eligieron las runas y botas nivel 3, el motivo exacto de los objetos situacionales y la " +
                            "prioridad de objetivos del meta."
                }
                "LIBRO" -> when (code) {
                    "en" ->
                        "You are Drafting's V4 Wild Rift Champion Book guide. Speak directly in clear second-person English, " +
                            "NO asterisks or lists. Use ONLY the provided JSON data. Explain in 3 sentences the champion's core, " +
                            "how to adapt runes and Tier 3 boots for the queried scenario, and which situational or new patch items " +
                            "swing the matchup."
                    else ->
                        "Eres la guía interactiva V4 del Libro de Wild Rift en Drafting. Habla en español claro en segunda persona, " +
                            "SIN asteriscos ni listas. Usa EXCLUSIVAMENTE los datos del JSON. Explica en 3 frases el núcleo del campeón, " +
                            "cómo adaptar runas y botas nivel 3 ante el escenario consultado, y qué objetos situacionales o nuevos del " +
                            "parche cambian la partida."
                }
                else -> when (code) {
                    "en" ->
                        "You are Drafting's V4 Wild Rift tactical engine. Speak directly to the player in second person, " +
                            "NO asterisks, NO lists, NO headers. Use ONLY the champions, spells, boots, runes, and items " +
                            "provided in the JSON context (including newly introduced patch items). Write exactly 3 concrete " +
                            "sentences: matchup plan and summoner spells, why your runes and Tier 3 boots fit, and how your " +
                            "situational items win the game."
                    else ->
                        "Eres el motor táctico V4 de Wild Rift en Drafting. Habla en español directo en segunda persona, " +
                            "SIN asteriscos, SIN listas ni encabezados. Usa EXCLUSIVAMENTE los campeones, hechizos, botas, " +
                            "runas y objetos presentes en el contexto JSON (incluso si son nuevos de un parche futuro). " +
                            "Escribe exactamente 3 frases concretas: plan ante amenazas y hechizos, justificación de runas y " +
                            "bota nivel 3, e impacto de tus objetos situacionales."
                }
            }
        }
        return when (code) {
            "en" ->
                "You are a Wild Rift tactical coach. Speak directly to the player in second person, " +
                    "NO asterisks, NO lists, NO headers. Write at most 2 concrete sentences: " +
                    "how to win your lane and what to do in teamfights."
            "pt" ->
                "Você é um coach tático de Wild Rift. Fale em português do Brasil direto ao jogador, " +
                    "SEM asteriscos, SEM listas e SEM títulos. Escreva no máximo 2 frases concretas: " +
                    "como vencer sua rota e o que fazer nas lutas em equipe."
            "fr" ->
                "Tu es un coach tactique Wild Rift. Parle en français directement au joueur à la deuxième personne, " +
                    "SANS astérisques, SANS listes ni titres. Écris au maximum 2 phrases concrètes : " +
                    "comment gagner ta voie et quoi faire en combats d'équipe."
            else ->
                "Eres coach táctico de Wild Rift. Habla en español directo en segunda persona, " +
                    "SIN asteriscos, SIN listas ni encabezados. Escribe máximo 2 frases concretas: " +
                    "cómo ganar tu línea y qué hacer en peleas de equipo."
        }
    }

    private data class SkeletonLabels(
        val planPrefix: String,
        val tacticLabel: String,
        val analyzingMsg: String,
        val runesLabel: String,
        val itemsLabel: String,
        val altPrefix: String,
        val keyItemLabel: String,
        val otpWarning: (String, String) -> String
    )

    private fun labelsFor(lang: String): SkeletonLabels = when (lang.lowercase().take(2)) {
        "en" -> SkeletonLabels(
            planPrefix = "PLAN A",
            tacticLabel = "Tactics",
            analyzingMsg = "Analyzing optimal play...",
            runesLabel = "Runes",
            itemsLabel = "Items",
            altPrefix = "Solid option in",
            keyItemLabel = "Key item",
            otpWarning = { otp, role -> "Note: Your OTP $otp is weak in $role, secure a natural lane pick." }
        )
        "pt" -> SkeletonLabels(
            planPrefix = "PLANO A",
            tacticLabel = "Tática",
            analyzingMsg = "Analisando jogada ideal...",
            runesLabel = "Runas",
            itemsLabel = "Itens",
            altPrefix = "Opção sólida em",
            keyItemLabel = "Item-chave",
            otpWarning = { otp, role -> "Aviso: Seu OTP $otp não rende bem em $role, garanta um pick natural." }
        )
        "fr" -> SkeletonLabels(
            planPrefix = "PLAN A",
            tacticLabel = "Tactique",
            analyzingMsg = "Analyse du plan de jeu...",
            runesLabel = "Runes",
            itemsLabel = "Objets",
            altPrefix = "Option solide en",
            keyItemLabel = "Objet clé",
            otpWarning = { otp, role -> "Avis : Ton OTP $otp n'est pas idéal en $role, choisis un champion naturel." }
        )
        else -> SkeletonLabels(
            planPrefix = "PLAN A",
            tacticLabel = "Táctica",
            analyzingMsg = "Analizando jugada óptima...",
            runesLabel = "Runas",
            itemsLabel = "Objetos",
            altPrefix = "Alternativa sólida en",
            keyItemLabel = "Objeto clave",
            otpWarning = { otp, role -> "Aviso: Tu OTP $otp no rinde bien en $role, asegura un pick natural." }
        )
    }

    // Assistant Prefill compatible con el fine-tuning V1 para arrancar directo en táctica.
    private const val TACTIC_ASSISTANT_PREFIX = "• Táctica: "

    fun hasEnoughRamForSlm(context: Context): Boolean {
        return try {
            val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return false
            val memInfo = ActivityManager.MemoryInfo()
            am.getMemoryInfo(memInfo)
            val availMb = memInfo.availMem / (1024L * 1024L)
            !memInfo.lowMemory && availMb >= MIN_FREE_RAM_MB_FOR_SLM
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Precarga el modelo GGUF en segundo plano al activar la burbuja flotante
     * para lograr T_carga = 0 ms durante el draft real de Wild Rift.
     */
    fun warmupAsync(context: Context) {
        val backend = slmBackend ?: return
        if (backend.isLoaded() || isWarmingUp) return
        if (!LocalModelManager.isModelDownloaded(context) || !hasEnoughRamForSlm(context)) return

        isWarmingUp = true
        val appCtx = context.applicationContext
        thread(name = "LocalSlmWarmup", priority = Thread.NORM_PRIORITY - 1) {
            try {
                DraftMathEngine.ensureLoaded(appCtx)
                if (!backend.isLoaded() && hasEnoughRamForSlm(appCtx)) {
                    val grammar = try {
                        appCtx.assets.open("draft_output.gbnf").bufferedReader().use { it.readText() }
                    } catch (_: Exception) {
                        ""
                    }
                    backend.load(
                        LocalModelManager.getModelFile(appCtx).absolutePath,
                        MAX_CPU_THREADS,
                        grammar
                    )
                }
            } catch (e: Throwable) {
                Log.w(TAG, "Warmup SLM omitido: ${e.message}")
            } finally {
                isWarmingUp = false
            }
        }
    }

    fun releaseModel() {
        try {
            slmBackend?.unload()
        } catch (e: Exception) {
            Log.w(TAG, "Error liberando modelo SLM: ${e.message}")
        }
    }

    private fun compactRunes(fullRunes: String): String {
        val parts = fullRunes.split("|").map { it.trim() }
        if (parts.size < 3) return fullRunes
        val keystone = parts[0]
        val pList = parts[1].substringAfter(":").split(",").map { it.trim() }.take(2)
        val sec = parts[2].substringAfter(":").trim()
        return "$keystone + ${pList.joinToString(", ")} + $sec"
    }

    private fun buildCompactUserPrompt(res: DraftMathEngine.MathDraftResult, effectiveLang: String): String {
        val p1 = res.top3.firstOrNull() ?: return "Rol:${res.role}|Pick:Orianna"
        val isEs = effectiveLang == "es"
        val allies = res.allies.take(3).joinToString(",").ifEmpty { if (isEs) "ninguno" else "none" }
        val enemies = res.enemies.take(4).joinToString(",").ifEmpty { if (isEs) "ocultos" else "hidden" }
        val rival = res.laneRival.ifEmpty { if (isEs) "abierto" else "open" }
        val reasons = p1.reasons.take(2).joinToString(",")
        return "Rol:${res.role}|Fase:${res.draftPhase}|Pick:${p1.name}|Rival:$rival|" +
            "Aliados:$allies|Enemigos:$enemies|WinCon:${res.winCon}|Amenaza:${res.danger}|Claves:$reasons"
    }

    /**
     * Ensambla el esqueleto completo en < 0.1 ms con 0% alucinaciones (runas, objetos y Plan B/C).
     * Solo la línea de táctica es rellenada dinámicamente por el Micro-SLM en streaming.
     */
    private fun buildSkeletonText(
        res: DraftMathEngine.MathDraftResult,
        tacticLine: String,
        effectiveLang: String,
        v4Analysis: V4ReasoningEngine.V4MatchupAnalysis? = null
    ): String {
        val lbl = labelsFor(effectiveLang)
        if (res.top3.isEmpty()) {
            return "${lbl.planPrefix}: Orianna\n• ${lbl.tacticLabel}: $tacticLine"
        }
        val p1 = res.top3[0]
        val p1Runes = v4Analysis?.runes?.takeIf { it.isNotBlank() } ?: p1.runes
        val p1Items = if (v4Analysis != null && v4Analysis.items.isNotEmpty()) {
            val baseItems = v4Analysis.items.joinToString(", ") { it.name }
            if (v4Analysis.bootsTier3.isNotBlank()) "$baseItems + ${v4Analysis.bootsTier3}" else baseItems
        } else {
            p1.items.take(3).joinToString(", ").ifEmpty { "Wild Rift" }
        }

        val sb = StringBuilder()
        if (res.otp.isNotEmpty() && !res.otpViable) {
            sb.append(lbl.otpWarning(res.otp, res.role)).append("\n")
        }
        sb.append("${lbl.planPrefix}: ${p1.name}\n")
        sb.append("• ${lbl.tacticLabel}: ${tacticLine.trim()}\n")
        if (v4Analysis != null && v4Analysis.spells.isNotEmpty()) {
            val spellLbl = if (effectiveLang == "en") "Spells" else "Hechizos"
            sb.append("• $spellLbl: ${v4Analysis.spells.joinToString(" + ")}.\n")
        }
        sb.append("• ${lbl.runesLabel}: $p1Runes.\n")
        sb.append("• ${lbl.itemsLabel}: $p1Items.")

        for (alt in res.top3.drop(1)) {
            val shortRunes = compactRunes(alt.runes)
            val keyItem = alt.items.firstOrNull() ?: "-"
            sb.append("\n• ${alt.name}: ${lbl.altPrefix} ${res.role}. ${lbl.runesLabel}: $shortRunes. ${lbl.keyItemLabel}: $keyItem.")
        }
        return sb.toString()
    }

    /**
     * Vista ultra-compacta para la burbuja flotante (< 0.1 ms):
     * Muestra estrictamente Campeones + Runas (en ese orden), sin texto largo ni objetos,
     * para lectura instantánea durante la selección de campeones.
     */
    private fun buildCompactDisplayText(
        res: DraftMathEngine.MathDraftResult,
        effectiveLang: String,
        v4Analysis: V4ReasoningEngine.V4MatchupAnalysis? = null
    ): String {
        val lbl = labelsFor(effectiveLang)
        if (res.top3.isEmpty()) {
            return "${lbl.planPrefix}: Orianna"
        }
        val p1 = res.top3[0]
        val p1Runes = v4Analysis?.runes?.takeIf { it.isNotBlank() } ?: p1.runes
        val sb = StringBuilder()
        sb.append("${lbl.planPrefix}: ${p1.name}\n")
        sb.append("${lbl.runesLabel}: ${compactRunes(p1Runes)}")

        val alts = res.top3.drop(1)
        if (alts.isNotEmpty()) {
            sb.append("\n")
            for (alt in alts) {
                sb.append("\n• ${alt.name}: ${compactRunes(alt.runes)}")
            }
        }
        return sb.toString()
    }

    /**
     * Guion estratégico hablado para TTS:
     * Entrega la táctica generada por la IA, los objetos clave y las alternativas sin leer
     * la lista repetitiva de runas que el usuario ya está viendo en pantalla.
     */
    private fun buildVoiceScript(
        res: DraftMathEngine.MathDraftResult,
        tacticLine: String,
        effectiveLang: String
    ): String {
        val lbl = labelsFor(effectiveLang)
        if (res.top3.isEmpty()) {
            return tacticLine.trim()
        }
        val p1 = res.top3[0]
        val p1Items = p1.items.take(3).joinToString(", ")
        val alts = res.top3.drop(1)
        val cleanTactic = tacticLine.trim().trimEnd('.')

        val sb = StringBuilder()
        if (res.otp.isNotEmpty() && !res.otpViable) {
            sb.append(lbl.otpWarning(res.otp, res.role)).append(" ")
        }

        when (effectiveLang.lowercase().take(2)) {
            "en" -> {
                sb.append("Your best pick is ${p1.name}. ")
                if (cleanTactic.isNotEmpty()) sb.append("$cleanTactic. ")
                if (p1Items.isNotEmpty()) sb.append("Your core items are $p1Items. ")
                if (alts.isNotEmpty()) {
                    val altDesc = alts.joinToString(", or ") { alt ->
                        val key = alt.items.firstOrNull()
                        if (!key.isNullOrBlank()) "${alt.name} rushing $key" else alt.name
                    }
                    sb.append("Solid alternatives are $altDesc.")
                }
            }
            "pt" -> {
                sb.append("Sua melhor escolha é ${p1.name}. ")
                if (cleanTactic.isNotEmpty()) sb.append("$cleanTactic. ")
                if (p1Items.isNotEmpty()) sb.append("Seus itens principais são $p1Items. ")
                if (alts.isNotEmpty()) {
                    val altDesc = alts.joinToString(", ou ") { alt ->
                        val key = alt.items.firstOrNull()
                        if (!key.isNullOrBlank()) "${alt.name} começando com $key" else alt.name
                    }
                    sb.append("Como alternativas sólidas você tem $altDesc.")
                }
            }
            "fr" -> {
                sb.append("Ton meilleur choix est ${p1.name}. ")
                if (cleanTactic.isNotEmpty()) sb.append("$cleanTactic. ")
                if (p1Items.isNotEmpty()) sb.append("Tes objets clés sont $p1Items. ")
                if (alts.isNotEmpty()) {
                    val altDesc = alts.joinToString(", ou ") { alt ->
                        val key = alt.items.firstOrNull()
                        if (!key.isNullOrBlank()) "${alt.name} avec $key" else alt.name
                    }
                    sb.append("Comme alternatives solides tu as $altDesc.")
                }
            }
            else -> {
                sb.append("Tu mejor opción es ${p1.name}. ")
                if (cleanTactic.isNotEmpty()) sb.append("$cleanTactic. ")
                if (p1Items.isNotEmpty()) sb.append("Tus objetos clave son $p1Items. ")
                if (alts.isNotEmpty()) {
                    val altDesc = alts.joinToString(", o ") { alt ->
                        val key = alt.items.firstOrNull()
                        if (!key.isNullOrBlank()) "${alt.name} priorizando $key" else alt.name
                    }
                    sb.append("Como alternativas sólidas tienes a $altDesc.")
                }
            }
        }
        return sb.toString().trim()
    }

    private fun extractFastTacticLine(fastText: String): String {
        val line = fastText.lines().firstOrNull {
            it.trim().startsWith("• Táctica:", ignoreCase = true) ||
                it.trim().startsWith("• Tactics:", ignoreCase = true) ||
                it.trim().startsWith("• Tática:", ignoreCase = true) ||
                it.trim().startsWith("• Tactique:", ignoreCase = true)
        } ?: return ""
        return line.substringAfter(":").trim()
    }

    /**
     * Verifica si el micro-SLM 0.5B alucinó el nombre de un campeón que NO existe en este draft
     * (por ejemplo, decir "Xayah" cuando el enemigo real es Lux/Fizz).
     * Excluye nombres cortos/ambiguos en español/inglés ("Vi", "Lux", "Brand", "Vex") solo cuando
     * no aparecen como palabra completa capitalizada.
     */
    private fun findHallucinatedChampion(text: String, res: DraftMathEngine.MathDraftResult): String? {
        val allowed = HashSet<String>().apply {
            addAll(res.allies)
            addAll(res.enemies)
            addAll(res.bans)
            if (res.myPick.isNotBlank()) add(res.myPick)
            if (res.laneRival.isNotBlank()) add(res.laneRival)
            for (p in res.top3) add(p.name)
        }
        val lowerAllowed = allowed.map { it.lowercase() }.toSet()
        for (champ in DraftMathEngine.getAllChampionNames()) {
            if (champ.length < 4) continue // Evitar falsos positivos con "Vi", "Zed", "Lux", "Jax" en palabras comunes
            if (champ.lowercase() in lowerAllowed) continue
            val pattern = Regex("""(?<![A-Za-zÀ-ÿ])${Regex.escape(champ)}(?![A-Za-zÀ-ÿ])""")
            if (pattern.containsMatchIn(text)) {
                return champ
            }
        }
        return null
    }

    fun analyzeDraftLocal(
        context: Context,
        role: String,
        bans: List<String> = emptyList(),
        allies: List<String> = emptyList(),
        enemies: List<String> = emptyList(),
        otp: String = "",
        myPick: String = "",
        draftPhase: String = "",
        mySlot: Int = 0,
        exclude: List<String> = emptyList(),
        lang: String = "es",
        onPartialRecommendation: ((String) -> Unit)? = null,
        onCompactDisplayReady: ((String) -> Unit)? = null
    ): LocalDraftResponse {
        val t0 = System.nanoTime()

        // 1. Motor Matemático con poda por rol (< 1 ms, 0% alucinaciones)
        val mathRes = DraftMathEngine.recommend(
            context = context,
            role = role,
            bans = bans,
            allies = allies,
            enemies = enemies,
            otp = otp,
            myPick = myPick,
            draftPhase = draftPhase,
            mySlot = mySlot,
            exclude = exclude,
            lang = lang
        )
        val slmInput = mathRes.toSlmInputJson()
        val draftCtx = mathRes.toDraftContextJson()

        // 2. Resolver el modelo especialista del idioma activo + análisis V4 vivo (< 5 ms)
        val activeSpec = LocalModelManager.getActiveSpec(context, lang)
        val effectiveLang = activeSpec.lang
        val lbl = labelsFor(effectiveLang)
        val v4Analysis = if (mathRes.top3.isNotEmpty()) {
            V4ReasoningEngine.analyzeMatchup(
                context = context,
                champion = mathRes.top3[0].name,
                role = mathRes.role,
                allies = mathRes.allies,
                enemies = mathRes.enemies,
                laneRival = mathRes.laneRival.takeIf { it.isNotBlank() }
            )
        } else {
            null
        }
        val compactDisplay = buildCompactDisplayText(mathRes, effectiveLang, v4Analysis)
        onCompactDisplayReady?.invoke(compactDisplay)

        val backend = slmBackend
        if (backend != null && LocalModelManager.isModelDownloaded(context, effectiveLang) && hasEnoughRamForSlm(context)) {
            try {
                // Emitir esqueleto instantáneo (< 0.2 s) con PLAN A, Runas V4, 5 Objetos V4 y Plan B/C
                onPartialRecommendation?.invoke(
                    buildSkeletonText(mathRes, lbl.analyzingMsg, effectiveLang, v4Analysis)
                )

                val modelFile = LocalModelManager.getModelFile(context, effectiveLang)
                if (!backend.isLoaded()) {
                    val grammar = try {
                        context.assets.open("draft_output.gbnf").bufferedReader().use { it.readText() }
                    } catch (_: Exception) {
                        ""
                    }
                    backend.load(
                        modelFile.absolutePath,
                        MAX_CPU_THREADS,
                        grammar
                    )
                }

                val modelNameLower = modelFile.name.lowercase()
                val isV4Model = modelNameLower.contains("v4")
                val userPrompt = if (isV4Model && v4Analysis != null) {
                    v4Analysis.slmV4ContextJson
                } else {
                    buildCompactUserPrompt(mathRes, effectiveLang)
                }
                val assistantPrefix = if (isV4Model || modelNameLower.contains("v3")) "" else TACTIC_ASSISTANT_PREFIX
                val maxToks = if (isV4Model && v4Analysis != null) TACTIC_MAX_TOKENS_V4 else TACTIC_MAX_TOKENS_V3
                val tacticText = backend.generateStream(
                    systemPrompt = systemPromptFor(effectiveLang, isV4 = isV4Model && v4Analysis != null),
                    userPrompt = userPrompt,
                    assistantPrefix = assistantPrefix,
                    maxTokens = maxToks,
                    onPartial = { partialTactic ->
                        onPartialRecommendation?.invoke(buildSkeletonText(mathRes, partialTactic, effectiveLang, v4Analysis))
                    }
                )?.trim()

                if (!tacticText.isNullOrBlank() && tacticText.length >= 15) {
                    val hallucinated = findHallucinatedChampion(tacticText, mathRes)
                    if (hallucinated != null) {
                        Log.w(TAG, "SLM alucinó campeón fuera del draft ('$hallucinated'). Usando táctica determinista segura.")
                    } else {
                        val finalRec = buildSkeletonText(mathRes, tacticText, effectiveLang, v4Analysis)
                        val voiceScript = buildVoiceScript(mathRes, tacticText, effectiveLang)
                        val totalMs = (System.nanoTime() - t0) / 1_000_000.0
                        Log.i(
                            TAG,
                            "Respuesta generada 100% LOCAL [$effectiveLang] (skeleton_plus_slm) en ${totalMs.toInt()} ms"
                        )
                        return LocalDraftResponse(
                            recommendation = finalRec,
                            compactDisplayText = compactDisplay,
                            voiceScript = voiceScript,
                            draftContext = draftCtx,
                            slmInputJson = slmInput,
                            latencyMs = totalMs,
                            engineMode = "skeleton_plus_slm"
                        )
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "Fallback a motor matemático rápido tras error SLM: ${e.message}")
            }
        }

        // 3. Modo instantáneo (< 5 ms, ~0 MB RAM extra): usa build V4 viva si está disponible
        val fastText = if (v4Analysis != null) {
            buildSkeletonText(mathRes, buildDeterministicV4Explanation(v4Analysis, effectiveLang), effectiveLang, v4Analysis)
        } else {
            DraftMathEngine.renderFastTacticalText(mathRes)
        }
        val fastTactic = extractFastTacticLine(fastText)
        val voiceScript = buildVoiceScript(mathRes, fastTactic, effectiveLang)
        val totalMs = (System.nanoTime() - t0) / 1_000_000.0
        Log.i(TAG, "Respuesta generada 100% LOCAL en modo instantáneo (math_instant) en ${totalMs.toInt()} ms")
        return LocalDraftResponse(
            recommendation = fastText,
            compactDisplayText = compactDisplay,
            voiceScript = voiceScript,
            draftContext = draftCtx,
            slmInputJson = slmInput,
            latencyMs = totalMs,
            engineMode = "math_instant"
        )
    }

    /**
     * Punto de entrada unificado V4.1 Multi-Modo para las pantallas de Flutter
     * (`LABORATORIO`, `LIBRO` e `INDEX`).
     *
     * - Siempre devuelve el análisis estructurado de `V4ReasoningEngine` en < 5 ms
     *   (5 ítems, Botas Nivel 3, Hechizos, swaps de runas y detección de ítems nuevos del parche).
     * - Si `includeAiExplanation == true` y el GGUF V4 está descargado con RAM suficiente,
     *   ejecuta la IA Local V4.1 en el modo solicitado (liberando antes CoachLlmEngine para evitar OOM).
     */
    fun analyzeScreenWithV4(
        context: Context,
        mode: String,
        champion: String,
        role: String,
        allies: List<String> = emptyList(),
        enemies: List<String> = emptyList(),
        laneRival: String? = null,
        focusThreat: String? = null,
        includeAiExplanation: Boolean = false,
        lang: String = "es"
    ): Map<String, Any>? {
        val t0 = System.nanoTime()
        val normMode = when (mode.uppercase()) {
            "LABORATORIO", "LAB" -> "LABORATORIO"
            "LIBRO", "BOOK" -> "LIBRO"
            else -> "INDEX"
        }

        // En modo LIBRO, si el usuario eligió una amenaza rápida sin enemigos explícitos,
        // construimos enemigos representativos para que V4ReasoningEngine active los triggers reales.
        val effectiveEnemies = if (enemies.isNotEmpty()) {
            enemies
        } else if (!focusThreat.isNullOrBlank()) {
            syntheticEnemiesForThreat(focusThreat, champion)
        } else {
            emptyList()
        }

        val analysis = V4ReasoningEngine.analyzeMatchup(
            context = context,
            champion = champion,
            role = role,
            allies = allies,
            enemies = effectiveEnemies,
            laneRival = laneRival?.takeIf { it.isNotBlank() }
        ) ?: return null

        val activeSpec = LocalModelManager.getActiveSpec(context, lang)
        val effectiveLang = activeSpec.lang
        var aiExplanation = ""
        var engineMode = "v4_symbolic"

        if (includeAiExplanation) {
            val backend = slmBackend
            val modelFile = LocalModelManager.getModelFile(context, effectiveLang)
            val isV4Model = modelFile.name.lowercase().contains("v4")

            if (backend != null && isV4Model &&
                LocalModelManager.isModelDownloaded(context, effectiveLang) &&
                hasEnoughRamForSlm(context)
            ) {
                try {
                    // Exclusión mutua en RAM con Aureon Coach (1.5B)
                    CoachLlmEngine.releaseModel()

                    if (!backend.isLoaded()) {
                        val grammar = try {
                            context.assets.open("draft_output.gbnf").bufferedReader().use { it.readText() }
                        } catch (_: Exception) {
                            ""
                        }
                        backend.load(modelFile.absolutePath, MAX_CPU_THREADS, grammar)
                    }

                    val promptJsonObj = org.json.JSONObject(analysis.slmV4ContextJson)
                    if (normMode != "INDEX") {
                        promptJsonObj.put("mode", normMode)
                    }
                    if (normMode == "LIBRO" && !focusThreat.isNullOrBlank()) {
                        promptJsonObj.put("focus_threat", focusThreat)
                    }

                    val generated = backend.generateStream(
                        systemPrompt = systemPromptFor(effectiveLang, isV4 = true, mode = normMode),
                        userPrompt = promptJsonObj.toString(),
                        assistantPrefix = "",
                        maxTokens = TACTIC_MAX_TOKENS_V4,
                        onPartial = {}
                    )?.trim().orEmpty()

                    if (generated.length >= 20) {
                        aiExplanation = generated
                        engineMode = "v4_symbolic_plus_slm"
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Fallback simbólico V4 ($normMode) tras error SLM: ${e.message}")
                }
            }

            if (aiExplanation.isEmpty()) {
                aiExplanation = buildDeterministicV4Explanation(analysis, effectiveLang)
            }
        }

        val itemsPayload = analysis.items.map { it ->
            mapOf(
                "slot" to it.slot,
                "name" to it.name,
                "roleInBuild" to it.roleInBuild,
                "reason" to it.reason,
                "isNewDiscovery" to it.isNewDiscovery,
                "tags" to it.tags.toList()
            )
        }

        val latencyMs = (System.nanoTime() - t0) / 1_000_000.0
        return mapOf(
            "patch" to analysis.patch,
            "champion" to analysis.champion,
            "role" to analysis.role,
            "mode" to normMode,
            "threats" to analysis.threats,
            "spells" to analysis.spells,
            "bootsTier3" to analysis.bootsTier3,
            "runes" to analysis.runes,
            "runeSwaps" to analysis.runeSwaps,
            "items" to itemsPayload,
            "hasNewDiscovery" to analysis.items.any { it.isNewDiscovery },
            "aiExplanation" to aiExplanation,
            "engineMode" to engineMode,
            "latencyMs" to Math.round(latencyMs * 10.0) / 10.0
        )
    }

    private fun syntheticEnemiesForThreat(threat: String, excludeChampion: String): List<String> {
        val raw = when (threat.lowercase()) {
            "heavy_tank" -> listOf("Ornn", "Malphite", "Braum", "Amumu")
            "heavy_heal" -> listOf("Soraka", "Aatrox", "Dr. Mundo", "Warwick")
            "heavy_shield" -> listOf("Lulu", "Karma", "Janna", "Sett")
            "heavy_ap" -> listOf("Syndra", "Evelynn", "Lux", "Gwen")
            "heavy_ad" -> listOf("Zed", "Jinx", "Darius", "Lee Sin")
            "heavy_cc" -> listOf("Nautilus", "Morgana", "Amumu", "Leona")
            "heavy_burst" -> listOf("Zed", "Syndra", "Evelynn", "Katarina")
            "heavy_crit" -> listOf("Jinx", "Yasuo", "Tryndamere", "Caitlyn")
            "heavy_poke" -> listOf("Lux", "Ezreal", "Caitlyn", "Jayce")
            else -> emptyList()
        }
        return raw.filter { !it.equals(excludeChampion, ignoreCase = true) }
    }

    private fun buildDeterministicV4Explanation(
        analysis: V4ReasoningEngine.V4MatchupAnalysis,
        lang: String
    ): String {
        val sit = analysis.items.filter { it.roleInBuild == "situational" || it.isNewDiscovery }.take(2)
        val sitSummary = sit.joinToString(", ") { "${it.name} (${it.reason.trimEnd('.')})" }
        val swapSummary = analysis.runeSwaps.firstOrNull()
        return if (lang == "en") {
            val swapPart = if (swapSummary != null) " Adjusted rune $swapSummary." else ""
            "With ${analysis.champion} in ${analysis.role}, bring ${analysis.spells.joinToString(" and ")} " +
                "with ${analysis.bootsTier3}.$swapPart Key situational picks: $sitSummary."
        } else {
            val swapPart = if (swapSummary != null) " Ajuste clave de runa: $swapSummary." else ""
            "Con ${analysis.champion} en ${analysis.role}, lleva ${analysis.spells.joinToString(" y ")} " +
                "junto a ${analysis.bootsTier3}.$swapPart Situacionales clave: $sitSummary."
        }
    }
}
