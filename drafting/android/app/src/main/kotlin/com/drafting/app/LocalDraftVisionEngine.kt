package com.drafting.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Matrix
import android.util.Log
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import java.text.Normalizer
import java.util.concurrent.TimeUnit

/**
 * Motor de Visión Local 100% Offline para la pantalla de Draft de Wild Rift (< 80 ms en CPU).
 *
 * Aprovecha la geometría real de la pantalla de selección de campeones de Wild Rift:
 *  - Columna izquierda (x < 30%): 5 slots aliados con el nombre del campeón en MAYÚSCULAS
 *    (ej. CHO'GATH, YUNARA, VIEGO, VAYNE) y el slot del usuario resaltado con barra dorada + rol (APOYO, BARÓN, etc.).
 *  - Columna derecha (x > 70%): 5 slots enemigos con el nombre del campeón en MAYÚSCULAS
 *    (ej. CAITLYN, RELL, VI, SETT) sobre "Jugador 1..5".
 *  - Centro inferior (y > 80%): botón "CONFIRMAR" / "CONFIRM" para saber si el usuario aún no lockea su pick.
 *
 * Ventaja clave: al leer el texto oficial junto a cada círculo, es 100% inmune a skins y a
 * miniaturas circulares difíciles de distinguir.
 */
object LocalDraftVisionEngine {

    private const val TAG = "LocalDraftVision"

    private val recognizer by lazy {
        TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
    }

    enum class DraftScreenType {
        PRE_SELECT,
        DRAFT_PICKING,
        PICKED_IN_DRAFT,
        PREPARATION_PHASE,
        LOADING_SCREEN,
        UNKNOWN
    }

    /**
     * Coordenadas normalizadas (0..1) de un campeón visible en la grilla central 5x4 de Wild Rift
     * para pintar el badge PNG de Tier directamente en la esquina superior derecha de su cuadrito.
     */
    data class GridChampionBox(
        val name: String,
        val normLabelCx: Float,
        val normLabelCy: Float
    )

    data class LocalVisionResult(
        val isConfident: Boolean,
        val needsBanVision: Boolean,
        val role: String,
        val roleConfirmed: Boolean = false,
        val roleSource: String = "fallback",
        val mySlot: Int,
        val draftPhase: String,
        val myPick: String,
        val allies: List<String>,
        val enemies: List<String>,
        val bans: List<String> = emptyList(),
        val latencyMs: Long = 0L,
        val screenType: DraftScreenType = DraftScreenType.DRAFT_PICKING,
        val enemyByRole: Map<String, String> = emptyMap(),
        val gridChampions: List<GridChampionBox> = emptyList(),
        val unidentifiedNotes: List<String> = emptyList()
    )

    // Nombres oficiales de los 5 roles en la pantalla de selección de campeones de Wild Rift
    // en Español (ES/LATAM), Inglés (EN), Portugués (PT-BR) y Francés (FR).
    // Se evalúan en orden de frase más específica a más corta.
    private val exactRoleKeywords = mapOf(
        // Español (ES / LATAM)
        "calle del baron" to "Baron",
        "carril del baron" to "Baron",
        "linea del baron" to "Baron",
        "baron" to "Baron",
        "jungla" to "Jungle",
        "calle central" to "Mid",
        "carril central" to "Mid",
        "linea central" to "Mid",
        "central" to "Mid",
        "medio" to "Mid",
        "calle del dragon" to "Dragon",
        "carril del dragon" to "Dragon",
        "linea del dragon" to "Dragon",
        "dragon" to "Dragon",
        "duo" to "Dragon",
        "tirador" to "Dragon",
        "apoyo" to "Support",
        "soporte" to "Support",
        // Inglés (EN)
        "baron lane" to "Baron",
        "solo lane" to "Baron",
        "solo" to "Baron",
        "top lane" to "Baron",
        "top" to "Baron",
        "jungle" to "Jungle",
        "mid lane" to "Mid",
        "middle lane" to "Mid",
        "middle" to "Mid",
        "mid" to "Mid",
        "dragon lane" to "Dragon",
        "duo lane" to "Dragon",
        "bot lane" to "Dragon",
        "bot" to "Dragon",
        "adc" to "Dragon",
        "support" to "Support",
        // Portugués (PT-BR)
        "rota do barao" to "Baron",
        "barao" to "Baron",
        "topo" to "Baron",
        "selva" to "Jungle",
        "cacador" to "Jungle",
        "rota do meio" to "Mid",
        "meio" to "Mid",
        "rota do dragao" to "Dragon",
        "dragao" to "Dragon",
        "atirador" to "Dragon",
        "suporte" to "Support",
        // Francés (FR)
        "voie du baron" to "Baron",
        "voie solo" to "Baron",
        "voie du milieu" to "Mid",
        "milieu" to "Mid",
        "voie du dragon" to "Dragon",
        "voie du duo" to "Dragon",
        "tireur" to "Dragon",
        "soutien" to "Support"
    )

    private val phraseRoleMatchers: List<Pair<String, String>> = listOf(
        "calle del baron" to "Baron",
        "carril del baron" to "Baron",
        "baron lane" to "Baron",
        "rota do barao" to "Baron",
        "voie du baron" to "Baron",
        "calle central" to "Mid",
        "carril central" to "Mid",
        "mid lane" to "Mid",
        "middle lane" to "Mid",
        "rota do meio" to "Mid",
        "voie du milieu" to "Mid",
        "calle del dragon" to "Dragon",
        "carril del dragon" to "Dragon",
        "dragon lane" to "Dragon",
        "rota do dragao" to "Dragon",
        "voie du dragon" to "Dragon",
        "voie du duo" to "Dragon"
    )

    private val allRoles = listOf("Baron", "Jungle", "Mid", "Dragon", "Support")

    private fun matchRoleFromLine(normLine: String): String? {
        if (normLine.isEmpty() || normLine.length > 28) return null
        exactRoleKeywords[normLine]?.let { return it }
        for ((phrase, role) in phraseRoleMatchers) {
            if (normLine.contains(phrase)) return role
        }
        return null
    }

    private fun normalizeToken(raw: String): String {
        val nfkd = Normalizer.normalize(raw.lowercase().trim(), Normalizer.Form.NFD)
        return nfkd.replace(Regex("\\p{InCombiningDiacriticalMarks}+"), "")
            .replace(Regex("[^a-z0-9' .-]"), "")
            .replace(Regex("\\s+"), " ")
            .trim()
    }

    private data class OcrSlotLine(
        val raw: String,
        val norm: String,
        val cy: Float,
        val cx: Float,
        val box: android.graphics.Rect,
        val goldPx: Int
    )

    /**
     * Detecta el color naranja / amarillo dorado con el que Wild Rift resalta SIEMPRE
     * al jugador local (barra vertical dorada, nombre de rol, campeón en Preparación y
     * nickname dorado en Draft / Preparación / Pantalla de Carga).
     * Calibrado contra capturas reales (16:9..21:9) rechazando beige/piel, blanco y azul/rojo.
     */
    private fun isWarmGoldPixel(px: Int): Boolean {
        val r = Color.red(px)
        val g = Color.green(px)
        val b = Color.blue(px)
        return r >= 135 && g >= 100 && b <= 135 && r >= g &&
            (r - b) >= 48 && (g - b) >= 24 && (r - g) <= 75
    }

    private fun isAllyBluePixel(px: Int): Boolean {
        val r = Color.red(px)
        val g = Color.green(px)
        val b = Color.blue(px)
        return b >= 125 && g >= 75 && (b - r) >= 42 && (g - r) >= 12
    }

    private fun isEnemyRedPixel(px: Int): Boolean {
        val r = Color.red(px)
        val g = Color.green(px)
        val b = Color.blue(px)
        return r >= 125 && (r - b) >= 48 && (r - g) >= 34 && g <= 115
    }

    /**
     * Verifica la orientación real del draft usando los colores fijos de Wild Rift:
     *  - Lado del usuario (aliados) = AZUL (siempre a la izquierda en orientación normal)
     *  - Lado rival (enemigos) = ROJO (siempre a la derecha en orientación normal)
     *
     * En ciertos teléfonos/marcas, MediaProjection en horizontal invertido (270°) puede entregar
     * el frame rotado 180°, dejando la columna ROJA a la izquierda y la AZUL a la derecha.
     * Si detecta esa inversión con margen claro, devuelve un Bitmap rotado 180° para normalizarlo.
     */
    private fun ensureNormalDraftOrientation(src: Bitmap): Pair<Bitmap, Boolean> {
        val w = src.width
        val h = src.height
        if (w < 320 || h < 160) return src to false

        val topY = (h * 0.12f).toInt().coerceIn(0, h - 1)
        val botY = (h * 0.84f).toInt().coerceIn(topY + 1, h)
        val leftX0 = (w * 0.02f).toInt().coerceIn(0, w - 1)
        val leftX1 = (w * 0.17f).toInt().coerceIn(leftX0 + 1, w)
        val rightX0 = (w * 0.83f).toInt().coerceIn(0, w - 1)
        val rightX1 = (w * 0.98f).toInt().coerceIn(rightX0 + 1, w)

        val stepX = (w / 240).coerceAtLeast(3)
        val stepY = (h / 120).coerceAtLeast(3)

        var leftBlue = 0
        var leftRed = 0
        var rightBlue = 0
        var rightRed = 0

        var y = topY
        while (y < botY) {
            var x = leftX0
            while (x < leftX1) {
                val px = src.getPixel(x, y)
                if (isAllyBluePixel(px)) leftBlue++
                else if (isEnemyRedPixel(px)) leftRed++
                x += stepX
            }
            x = rightX0
            while (x < rightX1) {
                val px = src.getPixel(x, y)
                if (isAllyBluePixel(px)) rightBlue++
                else if (isEnemyRedPixel(px)) rightRed++
                x += stepX
            }
            y += stepY
        }

        val normalScore = leftBlue + rightRed
        val invertedScore = leftRed + rightBlue
        val isInverted = invertedScore >= 40 &&
            leftRed > (leftBlue * 1.25).toInt() &&
            rightBlue > (rightRed * 1.25).toInt() &&
            invertedScore > (normalScore * 1.35).toInt()

        if (!isInverted) {
            return src to false
        }

        return try {
            val matrix = Matrix().apply { postRotate(180f) }
            val rotated = Bitmap.createBitmap(src, 0, 0, w, h, matrix, true)
            Log.w(
                TAG,
                "Captura invertida 180° detectada por color Azul/Rojo " +
                    "(L: B=$leftBlue/R=$leftRed, R: B=$rightBlue/R=$rightRed) -> rotada automáticamente"
            )
            rotated to true
        } catch (e: Throwable) {
            Log.w(TAG, "No se pudo rotar captura invertida: ${e.message}")
            src to false
        }
    }

    /**
     * Detecta qué slot (1..5) en la columna izquierda pertenece al jugador local.
     *
     * Evita la franja de hechizos de invocador (x ≈ 5.5%..8.8%, donde Destello/Barrera son amarillos)
     * y evalúa dos zonas limpias:
     *  - Zona A (texto dorado del jugador: x = 13.8%..27.5%): en Wild Rift solo tu texto de rol y tu
     *    nickname son dorados; los otros 4 aliados son blancos/grises.
     *  - Zona B (barra vertical dorada del borde izquierdo: x = 3.5%..5.2%): activa en preselección/turno.
     */
    private fun detectGoldSlot(bitmap: Bitmap): Int {
        val w = bitmap.width
        val h = bitmap.height
        if (w < 200 || h < 100) return 0

        val slotScores = IntArray(5)
        // Soporta relaciones de aspecto desde 16:9 hasta 21:9 (barra dorada ~3.0%..5.6%, texto ~10.5%..27.5%)
        val barX0 = (w * 0.030f).toInt().coerceIn(0, w - 1)
        val barX1 = (w * 0.056f).toInt().coerceIn(barX0 + 1, w)
        val textX0 = (w * 0.105f).toInt().coerceIn(0, w - 1)
        val textX1 = (w * 0.275f).toInt().coerceIn(textX0 + 1, w)

        val topY = (h * 0.12f).toInt()
        val bottomY = (h * 0.84f).toInt()
        val slotHeight = ((bottomY - topY) / 5).coerceAtLeast(1)

        for (slot in 0 until 5) {
            val y0 = (topY + slot * slotHeight + slotHeight * 0.08f).toInt().coerceIn(0, h - 1)
            val y1 = (topY + (slot + 1) * slotHeight - slotHeight * 0.08f).toInt().coerceIn(y0 + 1, h)
            var barGold = 0
            var textGold = 0

            var y = y0
            while (y < y1) {
                var x = barX0
                while (x < barX1) {
                    if (isWarmGoldPixel(bitmap.getPixel(x, y))) barGold++
                    x += 1
                }
                x = textX0
                while (x < textX1) {
                    if (isWarmGoldPixel(bitmap.getPixel(x, y))) textGold++
                    x += 2
                }
                y += 2
            }
            slotScores[slot] = textGold * 3 + barGold * 2
        }

        var bestSlot = 0
        var bestScore = 0
        var secondScore = 0
        for (i in 0 until 5) {
            val s = slotScores[i]
            if (s > bestScore) {
                secondScore = bestScore
                bestScore = s
                bestSlot = i + 1
            } else if (s > secondScore) {
                secondScore = s
            }
        }
        return if (bestScore >= 12 && bestScore >= (secondScore * 1.25).toInt().coerceAtLeast(secondScore + 5)) {
            bestSlot
        } else {
            0
        }
    }

    /**
     * Detecta la pestaña de rol iluminada en blanco puro en la barra superior central de filtros
     * de Wild Rift (orden fijo: Baron, Jungle, Mid, Dragon, Support).
     * Se usa solo como respaldo cuando el texto de rol ya no está visible en el slot del usuario.
     */
    private fun detectHighlightedFilterRole(bitmap: Bitmap): String? {
        val w = bitmap.width
        val h = bitmap.height
        if (w < 400 || h < 200) return null

        // En pantallas 16:9..20:9 de Wild Rift, los 5 iconos de rol están en el centro superior
        // entre "Favoritos" (x≈38.5%) y la lupa de búsqueda (x≈66%).
        val roleCentersX = floatArrayOf(0.433f, 0.481f, 0.528f, 0.575f, 0.623f)
        val y0 = (h * 0.115f).toInt().coerceIn(0, h - 1)
        val y1 = (h * 0.168f).toInt().coerceIn(y0 + 1, h)
        val halfWinX = (w * 0.017f).toInt().coerceAtLeast(4)

        val scores = IntArray(5)
        for (idx in 0 until 5) {
            val cx = (w * roleCentersX[idx]).toInt()
            val x0 = (cx - halfWinX).coerceIn(0, w - 1)
            val x1 = (cx + halfWinX).coerceIn(x0 + 1, w)
            var brightWhite = 0
            var y = y0
            while (y < y1) {
                var x = x0
                while (x < x1) {
                    val px = bitmap.getPixel(x, y)
                    val r = Color.red(px)
                    val g = Color.green(px)
                    val b = Color.blue(px)
                    // Icono seleccionado: blanco/celeste muy brillante (r,g,b >= 210)
                    if (r >= 210 && g >= 210 && b >= 200) {
                        brightWhite++
                    }
                    x += 2
                }
                y += 2
            }
            scores[idx] = brightWhite
        }

        var bestIdx = -1
        var bestScore = 0
        var secondScore = 0
        for (i in 0 until 5) {
            val s = scores[i]
            if (s > bestScore) {
                secondScore = bestScore
                bestScore = s
                bestIdx = i
            } else if (s > secondScore) {
                secondScore = s
            }
        }
        return if (bestIdx in 0..4 && bestScore >= 12 && bestScore >= (secondScore * 1.45).toInt().coerceAtLeast(secondScore + 6)) {
            allRoles[bestIdx]
        } else {
            null
        }
    }

    private fun countGoldPixelsInBox(bitmap: Bitmap, box: android.graphics.Rect): Int {
        val x0 = box.left.coerceIn(0, bitmap.width - 1)
        val y0 = box.top.coerceIn(0, bitmap.height - 1)
        val x1 = box.right.coerceIn(x0 + 1, bitmap.width)
        val y1 = box.bottom.coerceIn(y0 + 1, bitmap.height)
        var count = 0
        var y = y0
        while (y < y1) {
            var x = x0
            while (x < x1) {
                if (isWarmGoldPixel(bitmap.getPixel(x, y))) count++
                x += 1
            }
            y += 1
        }
        return count
    }

    /**
     * Escanea la franja del nickname en cada tarjeta superior de la Pantalla de Carga (y=33.5%..38.0%)
     * para detectar el nombre dorado/naranja del jugador local incluso si el OCR no lo leyó.
     */
    private fun detectLoadingGoldColFromPixels(bitmap: Bitmap): IntArray {
        val w = bitmap.width
        val h = bitmap.height
        val scores = IntArray(5)
        if (w < 300 || h < 150) return scores
        val y0 = (h * 0.335f).toInt().coerceIn(0, h - 1)
        val y1 = (h * 0.380f).toInt().coerceIn(y0 + 1, h)
        for (col in 0..4) {
            val cardX0 = w * (0.185f + col * 0.630f / 5f)
            val cardW = w * (0.630f / 5f)
            val x0 = (cardX0 + cardW * 0.14f).toInt().coerceIn(0, w - 1)
            val x1 = (cardX0 + cardW * 0.86f).toInt().coerceIn(x0 + 1, w)
            var count = 0
            var y = y0
            while (y < y1) {
                var x = x0
                while (x < x1) {
                    if (isWarmGoldPixel(bitmap.getPixel(x, y))) count++
                    x += 1
                }
                y += 1
            }
            scores[col] = count
        }
        return scores
    }

    /**
     * Escanea la zona de texto (excluyendo hechizos amarillos a la izquierda) de las 5 columnas
     * inferiores de la Fase de Preparación para detectar al jugador local resaltado en dorado.
     */
    private fun detectPrepGoldColFromPixels(bitmap: Bitmap): IntArray {
        val w = bitmap.width
        val h = bitmap.height
        val scores = IntArray(5)
        if (w < 300 || h < 150) return scores
        val y0 = (h * 0.685f).toInt().coerceIn(0, h - 1)
        val y1 = (h * 0.775f).toInt().coerceIn(y0 + 1, h)
        for (col in 0..4) {
            val colX0 = w * (0.14f + col * 0.72f / 5f)
            val colW = w * (0.72f / 5f)
            // Evitar el 26% izquierdo de cada caja donde están Destello/Barrera/Prender
            val x0 = (colX0 + colW * 0.26f).toInt().coerceIn(0, w - 1)
            val x1 = (colX0 + colW * 0.86f).toInt().coerceIn(x0 + 1, w)
            var count = 0
            var y = y0
            while (y < y1) {
                var x = x0
                while (x < x1) {
                    if (isWarmGoldPixel(bitmap.getPixel(x, y))) count++
                    x += 1
                }
                y += 1
            }
            scores[col] = count
        }
        return scores
    }

    private fun isUpperHalfOfSlot(centerY: Float, height: Int, slot: Int): Boolean {
        val topY = height * 0.11f
        val bottomY = height * 0.85f
        val slotH = (bottomY - topY) / 5f
        val slotStartY = topY + (slot - 1) * slotH
        val relInSlot = (centerY - slotStartY) / slotH
        return relInSlot <= 0.56f
    }

    private fun slotIndexForY(centerY: Float, height: Int): Int {
        val topY = height * 0.11f
        val bottomY = height * 0.85f
        if (centerY < topY || centerY > bottomY) return 0
        val rel = ((centerY - topY) / (bottomY - topY)) * 5f
        return rel.toInt().coerceIn(0, 4) + 1
    }

    private fun matchChampionFromLine(lineText: String): String? {
        // Intento directo sobre la línea completa
        DraftMathEngine.normalizeChamp(lineText)?.let { return it }
        // Limpiar símbolos típicos de OCR (ej. "CHO'GATH" leído como "CHO GATH" o "CHO`GATH")
        val cleaned = lineText.replace("`", "'").replace("’", "'").replace("|", "I").replace("0", "O").trim()
        DraftMathEngine.normalizeChamp(cleaned)?.let { return it }

        // Coincidencia estricta por prefijo más largo contra el catálogo oficial (incluye nuevos campeones OTA)
        // Ignora automáticamente cualquier nombre de skin al final (ej. "Sett dragón de obsidiana" -> "Sett",
        // "Evelynn K/DA HEATBRINGER de prestigio" -> "Evelynn", "Miss Fortune guardiana..." -> "Miss Fortune").
        val normCleaned = normalizeToken(cleaned)
        if (normCleaned.length >= 2) {
            for (champName in DraftMathEngine.getChampionNamesByLengthDesc()) {
                val normChamp = normalizeToken(champName)
                if (normChamp.length < 2) continue
                if (normCleaned == normChamp ||
                    normCleaned.startsWith("$normChamp ") ||
                    normCleaned.startsWith("$normChamp-") ||
                    normCleaned.startsWith("$normChamp:")
                ) {
                    return champName
                }
            }
        }

        // Intentar prefijos de 3, 2 o 1 palabra como respaldo
        val words = cleaned.split(Regex("\\s+")).filter { it.isNotBlank() }
        if (words.size >= 3) {
            DraftMathEngine.normalizeChamp("${words[0]} ${words[1]} ${words[2]}")?.let { return it }
        }
        if (words.size >= 2) {
            DraftMathEngine.normalizeChamp("${words[0]} ${words[1]}")?.let { return it }
        }
        if (words.size >= 2 && words[0].length >= 2) {
            DraftMathEngine.normalizeChamp(words[0])?.let { return it }
        }
        // Fallback fuzzy solo para líneas cortas (evita confundir frases de skins con otros campeones)
        if (words.size <= 2) {
            return DraftMathEngine.normalizeChampFuzzy(cleaned)
        }
        return null
    }

    /**
     * Extrae únicamente las coordenadas normalizadas (0..1) de los nombres visibles en la
     * grilla central 5x4 de Wild Rift para pintar los badges de Tier (S+..D).
     * Se usa junto con la Visión Cloud Híbrida (Gemini 2.5 Flash) sin ejecutar ONNX.
     */
    fun extractGridChampionsOnly(context: Context, bitmap: Bitmap): List<GridChampionBox> {
        if (bitmap.height > bitmap.width) return emptyList()
        var workingBitmap: Bitmap = bitmap
        var ownsWorkingBitmap = false
        return try {
            DraftMathEngine.ensureLoaded(context)
            val (orientedBitmap, wasRotated) = ensureNormalDraftOrientation(bitmap)
            workingBitmap = orientedBitmap
            ownsWorkingBitmap = wasRotated && orientedBitmap !== bitmap

            val w = workingBitmap.width
            val h = workingBitmap.height
            val inputImage = InputImage.fromBitmap(workingBitmap, 0)
            val visionText = Tasks.await(recognizer.process(inputImage), 2000, TimeUnit.MILLISECONDS)
            val centerGridChamps = LinkedHashMap<String, GridChampionBox>()

            for (block in visionText.textBlocks) {
                for (line in block.lines) {
                    val box = line.boundingBox ?: continue
                    val cx = box.exactCenterX()
                    val cy = box.exactCenterY()
                    val raw = line.text.trim()
                    if (raw.isEmpty()) continue
                    if (cx in (w * 0.31f)..(w * 0.69f) && cy in (h * 0.24f)..(h * 0.86f)) {
                        val gridChamp = matchChampionFromLine(raw)
                        if (gridChamp != null && !centerGridChamps.containsKey(gridChamp)) {
                            val nx = if (wasRotated) 1f - (cx / w.toFloat()) else (cx / w.toFloat())
                            val ny = if (wasRotated) 1f - (cy / h.toFloat()) else (cy / h.toFloat())
                            centerGridChamps[gridChamp] = GridChampionBox(gridChamp, nx, ny)
                        }
                    }
                }
            }
            centerGridChamps.values.toList()
        } catch (e: Exception) {
            Log.w(TAG, "No se pudo localizar grilla central 5x4: ${e.message}")
            emptyList()
        } finally {
            if (ownsWorkingBitmap && !workingBitmap.isRecycled) {
                try {
                    workingBitmap.recycle()
                } catch (_: Exception) {}
            }
        }
    }

    /**
     * Detector ultrarrápido (< 25 ms, 100% local, $0 Cloud) del campeón que el usuario
     * acaba de tocar/preseleccionar o fijar en su propio slot dorado (columna izquierda).
     *
     * Recorta únicamente la franja del slot del usuario (evitando leer el resto de la pantalla),
     * ignora nombres de rol ("CALLE DEL BARÓN", "APOYO", etc.) y el nickname inferior
     * ("Sett Zed y Zeri"), devolviendo el nombre normalizado del campeón o null si aún no eligió.
     */
    fun detectMySlotChampionFast(
        context: Context,
        bitmap: Bitmap,
        knownSlot: Int = 0
    ): String? {
        if (bitmap.height > bitmap.width || bitmap.width < 320 || bitmap.height < 160) return null
        var workingBitmap: Bitmap = bitmap
        var ownsWorkingBitmap = false
        var slotCrop: Bitmap? = null
        return try {
            DraftMathEngine.ensureLoaded(context)
            val (orientedBitmap, wasRotated) = ensureNormalDraftOrientation(bitmap)
            workingBitmap = orientedBitmap
            ownsWorkingBitmap = wasRotated && orientedBitmap !== bitmap

            val targetSlot = if (knownSlot in 1..5) knownSlot else detectGoldSlot(workingBitmap)
            if (targetSlot !in 1..5) return null

            val w = workingBitmap.width
            val h = workingBitmap.height
            val topY = h * 0.11f
            val bottomY = h * 0.85f
            val slotH = (bottomY - topY) / 5f

            val cropX0 = (w * 0.08f).toInt().coerceIn(0, w - 2)
            val cropX1 = (w * 0.30f).toInt().coerceIn(cropX0 + 1, w)
            val cropY0 = (topY + (targetSlot - 1) * slotH).toInt().coerceIn(0, h - 2)
            val cropY1 = (topY + targetSlot * slotH).toInt().coerceIn(cropY0 + 1, h)
            val cropW = (cropX1 - cropX0).coerceAtLeast(1)
            val cropH = (cropY1 - cropY0).coerceAtLeast(1)

            slotCrop = Bitmap.createBitmap(workingBitmap, cropX0, cropY0, cropW, cropH)
            val inputImage = InputImage.fromBitmap(slotCrop, 0)
            val visionText = Tasks.await(recognizer.process(inputImage), 1200, TimeUnit.MILLISECONDS)

            val lines = mutableListOf<Pair<Float, String>>()
            for (block in visionText.textBlocks) {
                for (line in block.lines) {
                    val box = line.boundingBox ?: continue
                    val raw = line.text.trim()
                    if (raw.isNotEmpty()) {
                        lines.add(box.exactCenterY() to raw)
                    }
                }
            }
            if (lines.isEmpty()) return null
            lines.sortBy { it.first }

            // Si alguna línea muestra un rol asignado (ej. CALLE DEL BARÓN), aún no ha tocado ningún campeón
            for ((_, raw) in lines) {
                if (matchRoleFromLine(normalizeToken(raw)) != null) {
                    return null
                }
            }

            // Solo evaluar la línea superior (mitad alta del slot) para jamás confundir el nickname inferior
            val (topCy, topRaw) = lines.first()
            if (topCy <= cropH * 0.56f) {
                matchChampionFromLine(topRaw)
            } else {
                null
            }
        } catch (e: Exception) {
            Log.w(TAG, "detectMySlotChampionFast fallo: ${e.message}")
            null
        } finally {
            if (slotCrop != null && !slotCrop.isRecycled) {
                try {
                    slotCrop.recycle()
                } catch (_: Exception) {}
            }
            if (ownsWorkingBitmap && !workingBitmap.isRecycled) {
                try {
                    workingBitmap.recycle()
                } catch (_: Exception) {}
            }
        }
    }

    fun extractFromBitmap(
        context: Context,
        bitmap: Bitmap,
        fallbackRole: String = "Auto",
        rememberedRole: String? = null
    ): LocalVisionResult {
        val t0 = System.nanoTime()
        var workingBitmap: Bitmap = bitmap
        var ownsWorkingBitmap = false
        return try {
            DraftMathEngine.ensureLoaded(context)
            // Si la captura llegó en vertical (height > width), no es un draft horizontal válido de Wild Rift:
            // evitar leer coordenadas desplazadas y delegar al fallback seguro.
            if (bitmap.height > bitmap.width) {
                val latencyMs = (System.nanoTime() - t0) / 1_000_000L
                Log.w(TAG, "Captura en vertical (${bitmap.width}x${bitmap.height}), omitiendo visión local")
                return LocalVisionResult(
                    isConfident = false,
                    needsBanVision = true,
                    role = rememberedRole?.takeIf { it.isNotBlank() && !it.equals("Auto", ignoreCase = true) }
                        ?: fallbackRole.takeIf { it != "Auto" } ?: "Mid",
                    roleConfirmed = false,
                    roleSource = "portrait_fallback",
                    mySlot = 0,
                    draftPhase = "",
                    myPick = "",
                    allies = emptyList(),
                    enemies = emptyList(),
                    latencyMs = latencyMs
                )
            }

            // Auto-corrección de orientación 180° usando Azul (aliados) vs Rojo (enemigos)
            val (orientedBitmap, wasRotated) = ensureNormalDraftOrientation(bitmap)
            workingBitmap = orientedBitmap
            ownsWorkingBitmap = wasRotated && orientedBitmap !== bitmap

            val w = workingBitmap.width
            val h = workingBitmap.height
            val inputImage = InputImage.fromBitmap(workingBitmap, 0)
            val visionText = Tasks.await(recognizer.process(inputImage), 2500, TimeUnit.MILLISECONDS)

            val goldSlotFromPixels = detectGoldSlot(workingBitmap)
            var confirmButtonVisible = false
            var isPreSelectHeader = false
            var isPickingHeader = false
            var isPrepPhaseHeader = false
            var hasPercentIndicator = false

            val leftSlotChamps = mutableMapOf<Int, String>()
            val leftSlotRoles = mutableMapOf<Int, String>()
            val leftSlotGoldText = IntArray(6)
            val rightSlotChamps = mutableMapOf<Int, String>()

            // Líneas OCR agrupadas por slot/columna para ordenarlas estrictamente de arriba hacia abajo (cy)
            // y evitar confundir el nickname del jugador (línea inferior, ej. "Sett Zed y Zeri") con un campeón.
            val leftSlotLines = Array(6) { mutableListOf<OcrSlotLine>() }
            val rightSlotLines = Array(6) { mutableListOf<OcrSlotLine>() }

            // Campeones visibles en la grilla central 5x4 (para pintar badges S+..D directamente en su esquina)
            val centerGridChamps = LinkedHashMap<String, GridChampionBox>()

            // Estructuras auxiliares para Pantalla 4 (Fase de Preparación) y Pantalla 5 (Carga)
            val prepBottomLines = Array(5) { mutableListOf<OcrSlotLine>() }
            val prepBottomChamps = mutableMapOf<Int, String>()
            val prepBottomGold = IntArray(5)
            val loadTopLines = Array(5) { mutableListOf<OcrSlotLine>() }
            val loadBottomLines = Array(5) { mutableListOf<OcrSlotLine>() }
            val loadTopChamps = mutableMapOf<Int, String>()
            val loadTopGold = IntArray(5)
            val loadBottomChamps = mutableMapOf<Int, String>()

            for (block in visionText.textBlocks) {
                for (line in block.lines) {
                    val box = line.boundingBox ?: continue
                    val cx = box.exactCenterX()
                    val cy = box.exactCenterY()
                    val raw = line.text.trim()
                    if (raw.isEmpty()) continue
                    val normLine = normalizeToken(raw)

                    // Encabezados superiores de pantalla (y < 12%)
                    if (cy < h * 0.12f && cx > w * 0.25f && cx < w * 0.75f) {
                        if (normLine.contains("preseleccion") ||
                            normLine.contains("pre pick") ||
                            normLine.contains("prepick") ||
                            normLine.contains("declare") ||
                            normLine.contains("pre selec")
                        ) {
                            isPreSelectHeader = true
                        }
                        if (normLine.contains("elige") ||
                            normLine.contains("eligiendo") ||
                            normLine.contains("choose") ||
                            normLine.contains("picking") ||
                            normLine.contains("escolha") ||
                            normLine.contains("escolhendo") ||
                            normLine.contains("chois")
                        ) {
                            isPickingHeader = true
                        }
                        if (normLine.contains("preparaci") ||
                            normLine.contains("preparation") ||
                            normLine.contains("finalize") ||
                            normLine.contains("loadout") ||
                            normLine.contains("preparacao")
                        ) {
                            isPrepPhaseHeader = true
                        }
                    }

                    if (raw.contains("%") && cy > h * 0.30f) {
                        hasPercentIndicator = true
                    }

                    // Detectar botón CONFIRMAR / FIJAR PRESELECCIÓN / CONFIRM / LOCK IN
                    if (cy > h * 0.72f && cx > w * 0.30f) {
                        if (normLine.contains("confirm") ||
                            normLine.contains("bloquear") ||
                            normLine.contains("fijar") ||
                            normLine.contains("preseleccion") ||
                            normLine.contains("lock") ||
                            normLine.contains("fixar") ||
                            normLine.contains("verrouiller")
                        ) {
                            confirmButtonVisible = true
                            continue
                        }
                    }

                    // Grilla central 5x4 de campeones en Pantalla 2 (x in 31%..69%, y in 24%..86%)
                    if (cx in (w * 0.31f)..(w * 0.69f) && cy in (h * 0.24f)..(h * 0.86f)) {
                        val gridChamp = matchChampionFromLine(raw)
                        if (gridChamp != null && !centerGridChamps.containsKey(gridChamp)) {
                            val nx = if (wasRotated) 1f - (cx / w.toFloat()) else (cx / w.toFloat())
                            val ny = if (wasRotated) 1f - (cy / h.toFloat()) else (cy / h.toFloat())
                            centerGridChamps[gridChamp] = GridChampionBox(gridChamp, nx, ny)
                        }
                    }

                    // Pantalla 4 (barra inferior horizontal de 5 aliados: y in 65%..80%)
                    if (cy in (h * 0.65f)..(h * 0.80f) && cx in (w * 0.14f)..(w * 0.86f)) {
                        val col = (((cx - w * 0.14f) / (w * 0.72f)) * 5f).toInt().coerceIn(0, 4)
                        val gPx = countGoldPixelsInBox(workingBitmap, box)
                        prepBottomLines[col].add(OcrSlotLine(raw, normLine, cy, cx, box, gPx))
                    }

                    // Pantalla 5 (Pantalla de Carga: 5 tarjetas arriba aliados, 5 abajo enemigos)
                    if (cx in (w * 0.16f)..(w * 0.84f)) {
                        val col = (((cx - w * 0.16f) / (w * 0.68f)) * 5f).toInt().coerceIn(0, 4)
                        if (cy in (h * 0.24f)..(h * 0.43f)) {
                            val gPx = countGoldPixelsInBox(workingBitmap, box)
                            loadTopLines[col].add(OcrSlotLine(raw, normLine, cy, cx, box, gPx))
                        } else if (cy in (h * 0.70f)..(h * 0.91f)) {
                            loadBottomLines[col].add(OcrSlotLine(raw, normLine, cy, cx, box, 0))
                        }
                    }

                    // Columna izquierda: aliados + rol asignado por slot
                    if (cx < w * 0.30f && cy > h * 0.11f && cy < h * 0.85f) {
                        val slot = slotIndexForY(cy, h)
                        if (slot in 1..5) {
                            val goldInLine = countGoldPixelsInBox(workingBitmap, box)
                            leftSlotLines[slot].add(OcrSlotLine(raw, normLine, cy, cx, box, goldInLine))
                        }
                    }

                    // Columna derecha: campeones enemigos
                    if (cx > w * 0.70f && cy > h * 0.11f && cy < h * 0.85f) {
                        if (normLine.startsWith("jugador") ||
                            normLine.startsWith("player") ||
                            normLine.startsWith("jogador") ||
                            normLine.startsWith("joueur")
                        ) continue
                        val slot = slotIndexForY(cy, h)
                        if (slot in 1..5) {
                            rightSlotLines[slot].add(OcrSlotLine(raw, normLine, cy, cx, box, 0))
                        }
                    }
                }
            }

            // Resolver líneas ordenadas de arriba hacia abajo (línea superior = campeón/rol; línea inferior = nickname)
            for (slot in 1..5) {
                val sortedLeft = leftSlotLines[slot].sortedBy { it.cy }
                for (ln in sortedLeft) {
                    if (ln.goldPx >= 3) leftSlotGoldText[slot] += ln.goldPx
                    if (!leftSlotRoles.containsKey(slot)) {
                        matchRoleFromLine(ln.norm)?.let { leftSlotRoles[slot] = it }
                    }
                }
                // Si el slot muestra un nombre de rol (ej. CALLE DEL BARÓN), aún no ha fijado campeón:
                // jamás leer la línea inferior (nickname, ej. "Sett Zed y Zeri") como campeón.
                if (!leftSlotRoles.containsKey(slot) && sortedLeft.isNotEmpty()) {
                    val topLine = sortedLeft.first()
                    if (isUpperHalfOfSlot(topLine.cy, h, slot)) {
                        matchChampionFromLine(topLine.raw)?.let { leftSlotChamps[slot] = it }
                    }
                }

                val sortedRight = rightSlotLines[slot].sortedBy { it.cy }
                if (sortedRight.isNotEmpty()) {
                    val topLine = sortedRight.first()
                    if (isUpperHalfOfSlot(topLine.cy, h, slot)) {
                        matchChampionFromLine(topLine.raw)?.let { rightSlotChamps[slot] = it }
                    }
                }
            }

            for (col in 0..4) {
                // Fase de Preparación: línea superior = nombre del campeón (ej. K'Sante), línea inferior = nickname
                val sortedPrep = prepBottomLines[col].sortedBy { it.cy }
                for (ln in sortedPrep) {
                    if (ln.goldPx >= 3) prepBottomGold[col] += ln.goldPx
                }
                if (sortedPrep.isNotEmpty()) {
                    // Solo evaluar la línea superior para evitar leer el nickname del jugador como campeón
                    matchChampionFromLine(sortedPrep.first().raw)?.let { prepBottomChamps[col] = it }
                }

                // Pantalla de Carga (arriba = aliados): línea superior = campeón/skin, última línea = nickname (dorado para ti)
                val sortedLoadTop = loadTopLines[col].sortedBy { it.cy }
                if (sortedLoadTop.isNotEmpty()) {
                    // Campeón siempre empieza en la línea más alta de la tarjeta
                    matchChampionFromLine(sortedLoadTop.first().raw)?.let { loadTopChamps[col] = it }
                    // El color dorado del jugador en Pantalla de Carga está en su nickname (línea inferior)
                    val nickLine = sortedLoadTop.last()
                    if (nickLine.goldPx >= 3) {
                        loadTopGold[col] += nickLine.goldPx * 3
                    }
                }

                // Pantalla de Carga (abajo = enemigos): línea superior = campeón/skin
                val sortedLoadBot = loadBottomLines[col].sortedBy { it.cy }
                if (sortedLoadBot.isNotEmpty()) {
                    matchChampionFromLine(sortedLoadBot.first().raw)?.let { loadBottomChamps[col] = it }
                }
            }

            // PANTALLA 5: PANTALLA DE CARGA
            val isLoadingScreen = !isPrepPhaseHeader && !isPreSelectHeader && !confirmButtonVisible &&
                leftSlotRoles.isEmpty() &&
                ((loadTopChamps.size >= 3 && loadBottomChamps.size >= 3) ||
                    (hasPercentIndicator && (loadTopChamps.size >= 2 || loadBottomChamps.size >= 2)))

            if (isLoadingScreen) {
                val pixelGoldCols = detectLoadingGoldColFromPixels(workingBitmap)
                var myCol = -1
                var bestGold = 0
                for (c in 0..4) {
                    val combined = loadTopGold[c] + pixelGoldCols[c] * 2
                    if (combined > bestGold) {
                        bestGold = combined
                        myCol = c
                    }
                }
                val myPickLoad = if (myCol in 0..4) loadTopChamps[myCol] ?: "" else ""
                val alliesLoad = loadTopChamps.filterKeys { it != myCol }.toSortedMap().values.distinct()
                val enemiesLoad = loadBottomChamps.toSortedMap().values.distinct()
                val roleOrder = listOf("Baron", "Jungle", "Mid", "Dragon", "Support")
                val roleLabelsEs = listOf("Barón", "Jungla", "Mid", "ADC", "Soporte")
                val enemyRoleMap = linkedMapOf<String, String>()
                val unidentifiedLoad = mutableListOf<String>()
                for (col in 0..4) {
                    val ch = loadBottomChamps[col]
                    if (ch != null) {
                        enemyRoleMap[roleOrder[col]] = ch
                    } else {
                        unidentifiedLoad.add("No he podido identificar al enemigo de ${roleLabelsEs[col]}")
                    }
                }
                if (myPickLoad.isEmpty()) {
                    unidentifiedLoad.add("No he podido identificar con seguridad tu campeón")
                }
                val roleLoad = when {
                    myCol in roleOrder.indices -> roleOrder[myCol]
                    !rememberedRole.isNullOrBlank() && !rememberedRole.equals("Auto", true) ->
                        DraftMathEngine.normalizeRole(rememberedRole)
                    myPickLoad.isNotEmpty() -> DraftMathEngine.primaryRoleFor(myPickLoad) ?: "Mid"
                    else -> "Mid"
                }
                val latencyMs = (System.nanoTime() - t0) / 1_000_000L
                Log.i(TAG, "Visión PANTALLA DE CARGA (${latencyMs}ms) | role=$roleLoad | myCol=$myCol (ocrGold=${loadTopGold.toList()}, pxGold=${pixelGoldCols.toList()}) | myPick=$myPickLoad | allies=$alliesLoad | enemies=$enemiesLoad | unid=$unidentifiedLoad")
                return LocalVisionResult(
                    isConfident = enemiesLoad.isNotEmpty() && (myPickLoad.isNotEmpty() || alliesLoad.isNotEmpty()),
                    needsBanVision = false,
                    role = roleLoad,
                    roleConfirmed = myCol in roleOrder.indices,
                    roleSource = if (myCol in roleOrder.indices) "loading_screen_col" else "fallback",
                    mySlot = if (myCol in 0..4) myCol + 1 else 0,
                    draftPhase = "full_locked",
                    myPick = myPickLoad,
                    allies = alliesLoad,
                    enemies = enemiesLoad,
                    bans = emptyList(),
                    latencyMs = latencyMs,
                    screenType = DraftScreenType.LOADING_SCREEN,
                    enemyByRole = enemyRoleMap,
                    unidentifiedNotes = unidentifiedLoad
                )
            }

            // Visión Neuronal WR-VisionNet (ONNX 144 clases, 1 solo batch para 10 bans + 10 picks/hovers)
            val neuralScan = LocalBanVisionEngine.scanDraft(context, workingBitmap)

            // PANTALLA 4: FASE DE PREPARACIÓN (arriba-izq=aliados, arriba-der=ENEMIGOS, no bans)
            val isPrepPhase = isPrepPhaseHeader ||
                (!confirmButtonVisible && !isPickingHeader && leftSlotRoles.isEmpty() && rightSlotChamps.isEmpty() &&
                    (prepBottomChamps.size >= 2 || (centerGridChamps.isEmpty() && neuralScan.topRight.size >= 3)))

            if (isPrepPhase) {
                val pixelPrepGold = detectPrepGoldColFromPixels(workingBitmap)
                var myCol = -1
                var bestGold = 0
                for (c in 0..4) {
                    val combined = prepBottomGold[c] + pixelPrepGold[c] * 2
                    if (combined > bestGold) {
                        bestGold = combined
                        myCol = c
                    }
                }
                if (myCol !in 0..4 && prepBottomChamps.containsKey(2)) myCol = 2
                val myPickPrep = if (myCol in 0..4) prepBottomChamps[myCol] ?: "" else ""
                // En Fase de Preparación NO forzamos la lectura de los circulitos enemigos (evita falsos positivos):
                // nos enfocamos estrictamente en los 5 nombres aliados leídos en texto limpio abajo.
                val enemiesPrep = emptyList<String>()
                val alliesPrep = prepBottomChamps.filterKeys { it != myCol }.toSortedMap().values
                    .filter { it != myPickPrep }
                    .distinct()
                val unidentifiedPrep = mutableListOf<String>()
                if (myPickPrep.isEmpty()) {
                    unidentifiedPrep.add("No he podido identificar con seguridad tu campeón")
                }
                val missingAllies = (0..4).count { it != myCol && !prepBottomChamps.containsKey(it) }
                if (missingAllies > 0) {
                    unidentifiedPrep.add("No he podido identificar a $missingAllies aliado(s) en pantalla")
                }
                val cleanRememberedPrep = rememberedRole?.takeIf { it.isNotBlank() && !it.equals("Auto", true) }
                    ?.let { DraftMathEngine.normalizeRole(it) }
                val deducedFromPick = if (myPickPrep.isNotEmpty()) DraftMathEngine.primaryRoleFor(myPickPrep) else null
                val (rolePrep, roleConfPrep, roleSrcPrep) = when {
                    cleanRememberedPrep != null -> Triple(cleanRememberedPrep, true, "prep_match_memory")
                    deducedFromPick != null -> Triple(deducedFromPick, true, "prep_pick_role")
                    else -> Triple("Mid", false, "prep_fallback")
                }
                val latencyMs = (System.nanoTime() - t0) / 1_000_000L
                Log.i(TAG, "Visión FASE DE PREPARACIÓN (${latencyMs}ms) | role=$rolePrep ($roleSrcPrep) | myCol=$myCol (ocrGold=${prepBottomGold.toList()}, pxGold=${pixelPrepGold.toList()}) | myPick=$myPickPrep | allies=$alliesPrep | unid=$unidentifiedPrep")
                return LocalVisionResult(
                    isConfident = myPickPrep.isNotEmpty() || alliesPrep.isNotEmpty(),
                    needsBanVision = false,
                    role = rolePrep,
                    roleConfirmed = roleConfPrep,
                    roleSource = roleSrcPrep,
                    mySlot = if (myCol in 0..4) myCol + 1 else 0,
                    draftPhase = "full_locked",
                    myPick = myPickPrep,
                    allies = alliesPrep,
                    enemies = enemiesPrep,
                    bans = emptyList(),
                    latencyMs = latencyMs,
                    screenType = DraftScreenType.PREPARATION_PHASE,
                    unidentifiedNotes = unidentifiedPrep
                )
            }

            // PANTALLAS 1, 2 Y 3: DRAFT ESTÁNDAR
            for (s in 1..5) {
                if (!leftSlotChamps.containsKey(s) && !leftSlotRoles.containsKey(s)) {
                    neuralScan.leftPicks[s]?.let { leftSlotChamps[s] = it }
                }
                if (!rightSlotChamps.containsKey(s)) {
                    neuralScan.rightPicks[s]?.let { rightSlotChamps[s] = it }
                }
            }

            // 1. Determinar el slot del usuario (prioriza texto OCR dorado -> píxeles dorados de barra/texto)
            var goldTextSlot = 0
            var bestGoldText = 0
            for (s in 1..5) {
                if (leftSlotGoldText[s] > bestGoldText) {
                    bestGoldText = leftSlotGoldText[s]
                    goldTextSlot = s
                }
            }
            val mySlot = when {
                goldTextSlot in 1..5 && bestGoldText >= 4 -> goldTextSlot
                goldSlotFromPixels in 1..5 -> goldSlotFromPixels
                else -> 0
            }

            // 2. Resolver rol del usuario en cascada determinista de 5 niveles:
            //    (1) Texto de rol directamente en TU slot (goldSlot)
            //    (2) Descarte matemático si los otros 4 aliados muestran 4 roles distintos
            //    (3) Rol recordado de una captura anterior de esta misma partida
            //    (4) Pestaña de rol iluminada en blanco en la barra superior de filtros
            //    (5) Preferencia de rol en la app / fallback seguro
            val roleFromMySlot = if (mySlot in 1..5) leftSlotRoles[mySlot] else null
            val otherAllyRoles = leftSlotRoles.filterKeys { it != mySlot }.values.toSet()
            val deducedByElimination = if (mySlot in 1..5 && otherAllyRoles.size == 4) {
                allRoles.firstOrNull { it !in otherAllyRoles }
            } else {
                null
            }
            val cleanRemembered = rememberedRole?.takeIf { it.isNotBlank() && !it.equals("Auto", ignoreCase = true) }
                ?.let { DraftMathEngine.normalizeRole(it) }
            val filterTabRole = if (roleFromMySlot == null && deducedByElimination == null && cleanRemembered == null) {
                detectHighlightedFilterRole(workingBitmap)
            } else {
                null
            }

            val (finalRole, roleConfirmed, roleSource) = when {
                roleFromMySlot != null -> Triple(roleFromMySlot, true, "my_slot_ocr")
                deducedByElimination != null -> Triple(deducedByElimination, true, "elimination")
                cleanRemembered != null -> Triple(cleanRemembered, true, "match_memory")
                filterTabRole != null -> Triple(filterTabRole, true, "filter_tab")
                !fallbackRole.isBlank() && !fallbackRole.equals("Auto", ignoreCase = true) ->
                    Triple(DraftMathEngine.normalizeRole(fallbackRole), false, "app_fallback")
                else -> Triple("Mid", false, "default")
            }

            val enemies = rightSlotChamps
                .toSortedMap()
                .values
                .distinct()

            // Si el usuario aún ve el botón CONFIRMAR/FIJAR, su campeón en su slot es solo un hover (no lockeado).
            // Nunca asignar como myPick un campeón que ya figure en el equipo enemigo (columna roja).
            val rawMyPick = if (!confirmButtonVisible && mySlot in 1..5) {
                leftSlotChamps[mySlot] ?: ""
            } else {
                ""
            }
            val myPick = if (rawMyPick.isNotEmpty() && rawMyPick !in enemies) rawMyPick else ""

            val allies = leftSlotChamps
                .filterKeys { it != mySlot }
                .toSortedMap()
                .values
                .filter { it !in enemies }
                .distinct()

            val draftPhase = when {
                myPick.isNotEmpty() || (allies.size >= 4 && enemies.size >= 5) -> "full_locked"
                enemies.isEmpty() -> "first_pick"
                mySlot >= 5 || enemies.size >= 4 -> "last_pick"
                else -> "mid_draft"
            }

            val bans = neuralScan.bans
                .filter { it !in allies && it !in enemies && it != myPick }

            val latencyMs = (System.nanoTime() - t0) / 1_000_000L
            // 100% Visión Local (Capa D):
            // - Si hay enemigos o bans visibles y rol confirmado/contexto -> 100% offline.
            val hasRoleContext = roleConfirmed || allies.isNotEmpty() || !fallbackRole.equals("Auto", ignoreCase = true)
            val isPreSelectScreen = isPreSelectHeader ||
                (!isPickingHeader && !isPrepPhaseHeader && enemies.isEmpty() && bans.isEmpty() && allies.isEmpty() && myPick.isEmpty())
            val screenType = when {
                isPreSelectScreen -> DraftScreenType.PRE_SELECT
                myPick.isNotEmpty() && !confirmButtonVisible -> DraftScreenType.PICKED_IN_DRAFT
                else -> DraftScreenType.DRAFT_PICKING
            }
            val hasEnoughContext = !isPreSelectScreen && (enemies.isNotEmpty() || bans.isNotEmpty()) && hasRoleContext
            val needsBans = enemies.isEmpty() && bans.isEmpty()

            Log.i(
                TAG,
                "Visión 100% local (${latencyMs}ms) | rotated180=$wasRotated | screen=$screenType | grid=${centerGridChamps.size} | confident=$hasEnoughContext | " +
                    "role=$finalRole ($roleSource) | slot=$mySlot (ocrGold=$goldTextSlot:$bestGoldText, pxGold=$goldSlotFromPixels) | " +
                    "slotRoles=$leftSlotRoles | phase=$draftPhase | confirm=$confirmButtonVisible | " +
                    "myPick=$myPick | bans=$bans | allies=$allies | enemies=$enemies"
            )

            LocalVisionResult(
                isConfident = hasEnoughContext,
                needsBanVision = needsBans,
                role = finalRole,
                roleConfirmed = roleConfirmed,
                roleSource = roleSource,
                mySlot = mySlot,
                draftPhase = draftPhase,
                myPick = myPick,
                allies = allies,
                enemies = enemies,
                bans = bans,
                latencyMs = latencyMs,
                screenType = screenType,
                gridChampions = centerGridChamps.values.toList()
            )
        } catch (e: Exception) {
            val latencyMs = (System.nanoTime() - t0) / 1_000_000L
            Log.w(TAG, "Visión local no pudo leer la captura (${latencyMs}ms): ${e.message}")
            LocalVisionResult(
                isConfident = false,
                needsBanVision = true,
                role = rememberedRole?.takeIf { it.isNotBlank() && !it.equals("Auto", ignoreCase = true) }
                    ?: fallbackRole.takeIf { it != "Auto" } ?: "Mid",
                roleConfirmed = false,
                roleSource = "error_fallback",
                mySlot = 0,
                draftPhase = "",
                myPick = "",
                allies = emptyList(),
                enemies = emptyList(),
                latencyMs = latencyMs
            )
        } finally {
            if (ownsWorkingBitmap && !workingBitmap.isRecycled) {
                try {
                    workingBitmap.recycle()
                } catch (_: Exception) {}
            }
        }
    }
}
