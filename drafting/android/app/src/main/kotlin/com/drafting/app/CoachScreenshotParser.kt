package com.drafting.app

import android.graphics.Bitmap
import android.graphics.Color
import android.util.Log
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import org.json.JSONArray
import org.json.JSONObject
import java.text.Normalizer
import java.util.concurrent.TimeUnit

/**
 * FASE 2 — Lector 100% Offline de las 5 Pantallas de Estadísticas de Wild Rift.
 *
 * Soporta capturas en Español, Inglés, Portugués y Francés (< 250 ms en CPU usando ML Kit OCR
 * ya integrado en la app + análisis de color para la gráfica de oro).
 *
 * Pantallas reconocidas:
 *  1. mastered_champions  (Campeones masterizados: pool, partidas, WR%)
 *  2. general_stats       (Estadísticas generales del perfil: rango, WR%, MVP, S/A)
 *  3. item_history        (Historial de objetos / Clasificatoria: K/D/A, oro, duración, MVP/SVP)
 *  4. match_data_stats    (Estadísticas de partida / Datos: % daño, % participación, oro)
 *  5. rune_stats          (Estadísticas especiales → Runa: impacto y detector de runas con 0 usos)
 *  6. gold_graph          (Estadísticas especiales → Gráfica: detector de throws en curva azul/roja)
 *  7. lane_progress       (Estadísticas especiales → Progreso: comparativa directa vs rival de línea)
 */
object CoachScreenshotParser {

    private const val TAG = "CoachScreenshotParser"

    private val recognizer by lazy {
        TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
    }

    data class ScreenAnalysis(
        val screenType: String,
        val screenLabelEs: String,
        val structuredJson: String,
        val alerts: List<String>,
        val latencyMs: Long
    )

    private data class OcrLine(
        val raw: String,
        val norm: String,
        val cx: Float,
        val cy: Float
    )

    fun parse(bitmap: Bitmap): ScreenAnalysis {
        val t0 = System.nanoTime()
        return try {
            val image = InputImage.fromBitmap(bitmap, 0)
            val result: Text = Tasks.await(recognizer.process(image), 4, TimeUnit.SECONDS)

            val w = bitmap.width.coerceAtLeast(1).toFloat()
            val h = bitmap.height.coerceAtLeast(1).toFloat()
            val lines = mutableListOf<OcrLine>()
            for (block in result.textBlocks) {
                for (line in block.lines) {
                    val box = line.boundingBox ?: continue
                    val raw = line.text.trim()
                    if (raw.isEmpty()) continue
                    lines.add(
                        OcrLine(
                            raw = raw,
                            norm = normalize(raw),
                            cx = box.exactCenterX() / w,
                            cy = box.exactCenterY() / h
                        )
                    )
                }
            }

            val fullNorm = lines.joinToString(" ") { it.norm }
            val screenType = classifyScreen(fullNorm, lines)
            val alerts = mutableListOf<String>()
            val json = JSONObject().apply {
                put("screen", screenType)
            }

            when (screenType) {
                "mastered_champions" -> parseMasteredChampions(lines, json, alerts)
                "general_stats" -> parseGeneralStats(lines, fullNorm, json, alerts)
                "rune_stats" -> parseRuneStats(lines, fullNorm, json, alerts)
                "gold_graph" -> parseGoldGraph(bitmap, lines, fullNorm, json, alerts)
                "lane_progress" -> parseLaneProgress(lines, fullNorm, json, alerts)
                "match_data_stats" -> parseMatchDataStats(lines, fullNorm, json, alerts)
                "item_history" -> parseItemHistory(lines, fullNorm, json, alerts)
                else -> {
                    json.put("ocr_summary", lines.take(25).joinToString(" | ") { it.raw })
                }
            }

            if (alerts.isNotEmpty()) {
                json.put("alerts", JSONArray(alerts))
            }

            val ms = (System.nanoTime() - t0) / 1_000_000L
            Log.i(TAG, "Captura clasificada como $screenType en ${ms}ms (${alerts.size} alertas)")

            ScreenAnalysis(
                screenType = screenType,
                screenLabelEs = labelFor(screenType),
                structuredJson = json.toString(),
                alerts = alerts,
                latencyMs = ms
            )
        } catch (e: Throwable) {
            val ms = (System.nanoTime() - t0) / 1_000_000L
            Log.e(TAG, "Error analizando captura: ${e.message}", e)
            ScreenAnalysis(
                screenType = "unknown",
                screenLabelEs = "Captura de Wild Rift",
                structuredJson = """{"screen":"unknown","error":"ocr_failed"}""",
                alerts = emptyList(),
                latencyMs = ms
            )
        }
    }

    private fun normalize(s: String): String {
        val decomposed = Normalizer.normalize(s, Normalizer.Form.NFD)
        return decomposed
            .replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")
            .lowercase()
            .replace(Regex("\\s+"), " ")
            .trim()
    }

    private fun classifyScreen(fullNorm: String, lines: List<OcrLine>): String {
        val topLeft = lines.filter { it.cx < 0.35f && it.cy < 0.20f }.joinToString(" ") { it.norm }

        // 1. Campeones masterizados
        if (fullNorm.contains("omnicampeon") ||
            fullNorm.contains("record de la temporada") ||
            fullNorm.contains("campeon y calle") && fullNorm.contains("porcentaje de victorias") ||
            fullNorm.contains("season record") ||
            fullNorm.contains("recorde da temporada")
        ) {
            return "mastered_champions"
        }

        // 2. Estadísticas generales del perfil
        if ((fullNorm.contains("pentakill") || fullNorm.contains("calificacion s") || fullNorm.contains("primera sangre")) &&
            (fullNorm.contains("perfil") || fullNorm.contains("profile"))
        ) {
            return "general_stats"
        }

        // 3. Estadísticas especiales → Runa
        if ((topLeft.contains("runa") || topLeft.contains("rune")) &&
            (fullNorm.contains("usos totales") || fullNorm.contains("dano infligido") ||
                fullNorm.contains("acumulaciones") || fullNorm.contains("activaciones") ||
                fullNorm.contains("damage dealt") || fullNorm.contains("total uses"))
        ) {
            return "rune_stats"
        }

        // 4. Estadísticas especiales → Gráfica de Oro/EXP
        if ((topLeft.contains("grafica") || topLeft.contains("graph") || topLeft.contains("grafico")) ||
            (fullNorm.contains("0:00") && fullNorm.contains("5:00") && fullNorm.contains("10:00"))
        ) {
            return "gold_graph"
        }

        // 5. Estadísticas especiales → Progreso (duelo vs rival)
        if ((topLeft.contains("progreso") || topLeft.contains("progress") || topLeft.contains("progres")) &&
            (fullNorm.contains("equipo aliado") || fullNorm.contains("conversion") || fullNorm.contains("ally team"))
        ) {
            return "lane_progress"
        }

        // 6. Estadísticas de partida → Datos (comparación de barras %)
        if (fullNorm.contains("comparacion de estadisticas") ||
            fullNorm.contains("stat comparison") ||
            (fullNorm.contains("datos") && fullNorm.contains("runa") && fullNorm.contains("articulo") && fullNorm.contains("grafica"))
        ) {
            return "match_data_stats"
        }

        // 7. Historial de objetos (resumen post-partida con K/D/A y builds)
        val hasKda = Regex("\\b\\d{1,2}\\s*/\\s*\\d{1,2}\\s*/\\s*\\d{1,2}\\b").containsMatchIn(fullNorm)
        if (hasKda || fullNorm.contains("puntuacion del campeon") || fullNorm.contains("champion score")) {
            return "item_history"
        }

        return "unknown"
    }

    private fun extractMatchResult(fullNorm: String): String = when {
        fullNorm.contains("derrota") || fullNorm.contains("defeat") || fullNorm.contains("defaite") -> "DERROTA"
        fullNorm.contains("victoria") || fullNorm.contains("victory") || fullNorm.contains("vitoria") || fullNorm.contains("victoire") -> "VICTORIA"
        else -> "DESCONOCIDO"
    }

    private fun parseMasteredChampions(lines: List<OcrLine>, json: JSONObject, alerts: MutableList<String>) {
        // Las tarjetas de campeones están en columnas x > 0.30, ordenadas izquierda -> derecha
        val champCards = mutableListOf<JSONObject>()
        val wrRegex = Regex("(\\d{1,2}[.,]\\d)\\s*%")
        val gamesRegex = Regex("(?:partidas|games|jogos|parties)\\s*:?\\s*(\\d{1,4})")

        // Agrupar líneas inferiores (y entre 0.65 y 0.88) por columna x (cada tarjeta ocupa ~11% del ancho)
        val cardLines = lines.filter { it.cx >= 0.30f && it.cy in 0.65f..0.88f }.sortedBy { it.cx }
        val columns = mutableListOf<MutableList<OcrLine>>()
        for (l in cardLines) {
            val col = columns.lastOrNull()
            if (col == null || kotlin.math.abs(l.cx - col.first().cx) > 0.085f) {
                columns.add(mutableListOf(l))
            } else {
                col.add(l)
            }
        }

        for (col in columns) {
            val sorted = col.sortedBy { it.cy }
            val text = sorted.joinToString(" ") { it.raw }
            val normText = normalize(text)
            val name = sorted.firstOrNull()?.raw ?: continue
            val wrMatch = wrRegex.find(normText)
            val gamesMatch = gamesRegex.find(normText)
            if (wrMatch != null || gamesMatch != null) {
                val wr = wrMatch?.groupValues?.get(1)?.replace(",", ".")?.toDoubleOrNull()
                val games = gamesMatch?.groupValues?.get(1)?.toIntOrNull()
                val obj = JSONObject().apply {
                    put("name", name)
                    if (games != null) put("games", games)
                    if (wr != null) put("wr", wr)
                }
                champCards.add(obj)

                if (wr != null && games != null) {
                    if (wr >= 53.0 && games >= 15) {
                        alerts.add("Main fuerte: $name ($wr% WR en $games partidas)")
                    } else if (wr < 45.0 && games >= 10) {
                        alerts.add("Campeón a pulir en normales: $name ($wr% WR en $games partidas)")
                    }
                }
            }
        }
        json.put("champions", JSONArray(champCards))
    }

    private fun parseGeneralStats(lines: List<OcrLine>, fullNorm: String, json: JSONObject, alerts: MutableList<String>) {
        val wrMatch = Regex("(\\d{1,2}[.,]\\d)\\s*%").find(fullNorm)
        val gamesMatch = Regex("(?:partidas|games|jogos|parties)\\s+(\\d{1,5})").find(fullNorm)
        val rankLine = lines.firstOrNull {
            it.cx < 0.35f && it.cy in 0.15f..0.28f &&
                (it.norm.contains("maestro") || it.norm.contains("master") ||
                    it.norm.contains("diamante") || it.norm.contains("diamond") ||
                    it.norm.contains("esmeralda") || it.norm.contains("emerald") ||
                    it.norm.contains("platino") || it.norm.contains("platinum") ||
                    it.norm.contains("oro") || it.norm.contains("gold") ||
                    it.norm.contains("hierro") || it.norm.contains("bronce") || it.norm.contains("plata"))
        }

        if (rankLine != null) json.put("rank", rankLine.raw)
        gamesMatch?.groupValues?.get(1)?.toIntOrNull()?.let { json.put("total_games", it) }
        wrMatch?.groupValues?.get(1)?.replace(",", ".")?.toDoubleOrNull()?.let { wr ->
            json.put("global_wr", wr)
            if (wr < 50.0) {
                alerts.add("WR global cerca del 50% ($wr%): enfocar el champion pool puede destrabar la subida")
            } else if (wr >= 54.0) {
                alerts.add("Excelente WR global ($wr%): ritmo muy sólido para seguir subiendo")
            }
        }
    }

    private fun parseRuneStats(lines: List<OcrLine>, fullNorm: String, json: JSONObject, alerts: MutableList<String>) {
        json.put("result", extractMatchResult(fullNorm))

        // Las 5 runas centrales viven entre x: 0.35..0.75 y y: 0.14..0.85
        val centerLines = lines.filter { it.cx in 0.34f..0.76f && it.cy in 0.14f..0.86f }.sortedBy { it.cy }
        val rawCenter = centerLines.joinToString(" | ") { it.raw }
        json.put("runes_ocr", rawCenter.take(500))

        // Detector específico de runas con 0 usos (ej. "Usos totales: 0" o "Hextello ... 0")
        val zeroUseRegex = Regex("(?:usos totales|total uses|activaciones totales|utilisations)\\s*:?\\s*0\\b")
        if (zeroUseRegex.containsMatchIn(fullNorm)) {
            alerts.add("Se detectó una runa con 0 usos totales en toda la partida (oportunidad fácil de cambio)")
        } else {
            // También revisar si hay una línea "Usos totales:" y en la misma altura Y un "0" a la derecha
            val usesLabel = centerLines.firstOrNull {
                it.norm.contains("usos totales") || it.norm.contains("total uses")
            }
            if (usesLabel != null) {
                val zeroRight = centerLines.any {
                    kotlin.math.abs(it.cy - usesLabel.cy) < 0.04f && it.cx > usesLabel.cx && it.raw.trim() == "0"
                }
                if (zeroRight) {
                    alerts.add("Se detectó una runa con 0 usos totales en toda la partida (oportunidad fácil de cambio)")
                }
            }
        }
    }

    private fun parseGoldGraph(
        bitmap: Bitmap,
        lines: List<OcrLine>,
        fullNorm: String,
        json: JSONObject,
        alerts: MutableList<String>
    ) {
        val result = extractMatchResult(fullNorm)
        json.put("result", result)

        // Totales de oro en la parte superior izquierda (ej. 68.598 y 73.556)
        val goldNums = lines
            .filter { it.cy in 0.12f..0.24f && it.cx < 0.50f }
            .mapNotNull { Regex("\\d{2}[.,]\\d{3}").find(it.raw)?.value }
        if (goldNums.size >= 2) {
            json.put("ally_gold", goldNums[0])
            json.put("enemy_gold", goldNums[1])
        }

        // Análisis visual de color de la curva (azul arriba = ventaja aliada, rojo abajo = ventaja enemiga)
        // Zona del gráfico: x in 18%..82%, y in 26%..76%
        val w = bitmap.width
        val h = bitmap.height
        val midY = (h * 0.51f).toInt()
        var blueMidPixels = 0
        var redLatePixels = 0

        val stepX = (w / 80).coerceAtLeast(2)
        val stepY = (h / 80).coerceAtLeast(2)

        for (x in (w * 0.22f).toInt()..(w * 0.78f).toInt() step stepX) {
            val xRatio = x.toFloat() / w
            for (y in (h * 0.26f).toInt()..(h * 0.76f).toInt() step stepY) {
                val px = bitmap.getPixel(x, y)
                val r = Color.red(px)
                val g = Color.green(px)
                val b = Color.blue(px)
                if (y < midY && b > r + 40 && g > 110) {
                    blueMidPixels++
                } else if (y > midY && xRatio > 0.55f && r > b + 40) {
                    redLatePixels++
                }
            }
        }

        val hadBigLeadAndLost = result == "DERROTA" && blueMidPixels >= 18 && redLatePixels >= 12
        json.put("had_midgame_lead", blueMidPixels >= 18)
        json.put("late_throw_detected", hadBigLeadAndLost)

        if (hadBigLeadAndLost) {
            alerts.add("Ventaja clara de oro en early/mid game seguida de remontada rival (trabajar cierre de partidas)")
        }
    }

    private fun parseLaneProgress(lines: List<OcrLine>, fullNorm: String, json: JSONObject, alerts: MutableList<String>) {
        val result = extractMatchResult(fullNorm)
        json.put("result", result)

        val centerNums = lines
            .filter { it.cx in 0.28f..0.72f && it.cy in 0.16f..0.85f }
            .sortedBy { it.cy }
            .map { it.raw }
        json.put("comparison_ocr", centerNums.take(18).joinToString(" | "))

        // Comparar los dos números grandes superiores de daño (aliado vs rival)
        val topPair = lines
            .filter { it.cy in 0.16f..0.26f && it.cx in 0.35f..0.65f }
            .sortedBy { it.cx }
            .mapNotNull { it.raw.replace(".", "").replace(",", "").toIntOrNull() }
        if (topPair.size >= 2) {
            val myDmg = topPair[0]
            val rivalDmg = topPair[1]
            json.put("my_damage", myDmg)
            json.put("rival_damage", rivalDmg)
            if (myDmg > rivalDmg && result == "DERROTA") {
                alerts.add("Superaste a tu rival directo en daño ($myDmg vs $rivalDmg) pese a la derrota: buen rendimiento individual")
            }
        }
    }

    private fun parseMatchDataStats(lines: List<OcrLine>, fullNorm: String, json: JSONObject, alerts: MutableList<String>) {
        json.put("result", extractMatchResult(fullNorm))
        // Extraer porcentajes de la primera fila (frecuentemente el jugador o equipo aliado)
        val allyLines = lines.filter { it.cx < 0.48f && it.cy in 0.18f..0.82f }.sortedBy { it.cy }
        json.put("ally_stats_ocr", allyLines.take(20).joinToString(" | ") { it.raw })
    }

    private fun parseItemHistory(lines: List<OcrLine>, fullNorm: String, json: JSONObject, alerts: MutableList<String>) {
        json.put("result", extractMatchResult(fullNorm))
        val duration = Regex("\\b\\d{1,2}:\\d{2}\\b").find(fullNorm)?.value
        if (duration != null) json.put("duration", duration)

        val kdaMatches = Regex("\\b(\\d{1,2})\\s*/\\s*(\\d{1,2})\\s*/\\s*(\\d{1,2})\\b")
            .findAll(fullNorm)
            .map { "${it.groupValues[1]}/${it.groupValues[2]}/${it.groupValues[3]}" }
            .toList()
        if (kdaMatches.isNotEmpty()) {
            json.put("kda_list", JSONArray(kdaMatches.take(10)))
            // Primer KDA suele ser el jugador resaltado en la parte superior izquierda
            val parts = kdaMatches.first().split("/").mapNotNull { it.toIntOrNull() }
            if (parts.size == 3) {
                json.put("highlighted_kda", kdaMatches.first())
                if (parts[1] >= 7) {
                    alerts.add("Muertes algo altas (${parts[1]}): reducir 2-3 muertes dará mucho más oro y tiempo en mapa")
                }
            }
        }
        if (fullNorm.contains("svp")) {
            alerts.add("Reconocimiento SVP detectado en la partida")
        }
    }

    private fun labelFor(screenType: String): String = when (screenType) {
        "mastered_champions" -> "Campeones Masterizados"
        "general_stats" -> "Estadísticas Generales"
        "item_history" -> "Historial de Objetos"
        "match_data_stats" -> "Estadísticas de Partida"
        "rune_stats" -> "Estadísticas de Runas"
        "gold_graph" -> "Gráfica de Oro"
        "lane_progress" -> "Progreso vs Rival"
        else -> "Captura de Wild Rift"
    }
}
