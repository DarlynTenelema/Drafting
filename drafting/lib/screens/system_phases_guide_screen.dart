import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'app_guide_screen.dart';

class _DraftPhaseShowcaseItem {
  final String phaseBadge;
  final String title;
  final String detectsSummary;
  final String adviceSummary;
  final List<String> highlights;
  final String assetPath;
  final Color accentColor;
  final IconData icon;

  const _DraftPhaseShowcaseItem({
    required this.phaseBadge,
    required this.title,
    required this.detectsSummary,
    required this.adviceSummary,
    required this.highlights,
    required this.assetPath,
    required this.accentColor,
    required this.icon,
  });
}

/// Pantalla visual "Lo que hace el sistema":
/// Muestra paso a paso, con capturas reales en orden de Draft, cómo Drafting
/// adapta sus recomendaciones según la fase de la partida y lo que detecta en pantalla.
class SystemPhasesGuideScreen extends StatelessWidget {
  final VoidCallback? onOpenBugReport;

  const SystemPhasesGuideScreen({
    super.key,
    this.onOpenBugReport,
  });

  static const List<_DraftPhaseShowcaseItem> _phases = [
    _DraftPhaseShowcaseItem(
      phaseBadge: 'FASE 1 · SELECCIÓN DE CAMPEÓN',
      title: 'Tier List en vivo sobre tus campeones',
      detectsSummary:
          'Detecta tu línea asignada, los campeones bloqueados y los que siguen disponibles en pantalla.',
      adviceSummary:
          'Superpone la clasificación del meta (S+, S, A+, A, B, C) directo en tu pantalla para que elijas la opción más fuerte en segundos.',
      highlights: [
        'Lectura automática de tu rol (Barón, Jungla, Mid, ADC o Soporte)',
        'Etiquetas S+ hasta C visibles encima de cada campeón disponible',
        'Ideal para decidir rápido antes de que se acabe el tiempo',
      ],
      assetPath: 'assets/images/guide_phases/phase_1_tierlist.jpg',
      accentColor: AppTheme.hextechGold,
      icon: Icons.leaderboard_rounded,
    ),
    _DraftPhaseShowcaseItem(
      phaseBadge: 'FASE 2 · PICK CONFIRMADO (1/3)',
      title: 'Runas y Objetos Core al instante',
      detectsSummary:
          'Una vez que confirmas tu campeón, el sistema identifica tu pick y tu carril.',
      adviceSummary:
          'Al abrir el panel flotante, te muestra las runas óptimas y los objetos principales (Core) para no entrar improvisando.',
      highlights: [
        'Runa clave y runas secundarias listas para copiar',
        'Objetos Core recomendados para tu campeón y rol',
        'Puedes ajustar transparencia, tamaño o escucharlo por voz',
      ],
      assetPath: 'assets/images/guide_phases/phase_2_runes_core.jpg',
      accentColor: AppTheme.hextechCyan,
      icon: Icons.shield_rounded,
    ),
    _DraftPhaseShowcaseItem(
      phaseBadge: 'FASE 2 · PICK CONFIRMADO (2/3)',
      title: 'Estrategia de partida personalizada',
      detectsSummary:
          'Analiza los campeones aliados y rivales que ya aparecen en el Draft.',
      adviceSummary:
          'Te indica dónde brilla tu campeón, a quién atacar, a quién proteger y cómo jugar tu Early, Mid y Late Game.',
      highlights: [
        'Objetivo prioritario: a quién enfocar y a qué aliado ayudar',
        'Plan claro de Early Game (oleadas, intercambios y visión)',
        'Plan de Mid / Late Game para peleas de Dragón y Barón',
      ],
      assetPath: 'assets/images/guide_phases/phase_2_strategy.jpg',
      accentColor: AppTheme.hextechBlue,
      icon: Icons.psychology_rounded,
    ),
    _DraftPhaseShowcaseItem(
      phaseBadge: 'FASE 2 · PICK CONFIRMADO (3/3)',
      title: 'Objetos Situacionales ("Si se fedea...")',
      detectsSummary:
          'Reconoce cada campeón enemigo que el equipo rival va seleccionando.',
      adviceSummary:
          'Calcula qué ítems defensivos u ofensivos te convienen según quién del equipo enemigo tome ventaja en la partida.',
      highlights: [
        'Recomendación específica por cada amenaza rival detectada',
        'Te dice qué comprar si se fedea el Jungla, Mid o ADC enemigo',
        'Se actualiza conforme aparecen nuevos rivales en el Draft',
      ],
      assetPath: 'assets/images/guide_phases/phase_2_situational.jpg',
      accentColor: AppTheme.hextechPurple,
      icon: Icons.auto_fix_high_rounded,
    ),
    _DraftPhaseShowcaseItem(
      phaseBadge: 'FASE 3 · FASE DE PREPARACIÓN',
      title: 'Estrategia con tu equipo completo',
      detectsSummary:
          'Al terminar las selecciones, detecta los 5 campeones de tu equipo en la Fase de Preparación.',
      adviceSummary:
          'Actualiza el plan teniendo en cuenta tus 4 aliados: tu función exacta, la sinergia clave y el balance de daño de la composición.',
      highlights: [
        'Sinergia clave con tus aliados (iniciar, absorber daño o dar espacio)',
        'Aviso de composición (ej. exceso de daño mágico AP o físico AD)',
        'Consejos adaptados a la combinación real de tu equipo',
      ],
      assetPath: 'assets/images/guide_phases/phase_3_prep_team.jpg',
      accentColor: AppTheme.hextechEmerald,
      icon: Icons.groups_rounded,
    ),
    _DraftPhaseShowcaseItem(
      phaseBadge: 'FASE 4 · PANTALLA DE CARGA 5v5',
      title: 'Ajuste final con los 10 campeones (5v5)',
      detectsSummary:
          'Al entrar a la pantalla de carga, escanea el enfrentamiento 5v5 completo incluyendo los últimos picks rivales.',
      adviceSummary:
          'Completa los objetos situacionales y la estrategia 5v5 definitiva para que empieces la partida sabiendo cómo responder a cada rival.',
      highlights: [
        'Lectura completa de los 5 rivales (incluyendo el último pick)',
        'Situacionales actualizados para todo el equipo enemigo',
        'Botón de audio disponible para oír los consejos mientras carga',
      ],
      assetPath: 'assets/images/guide_phases/phase_4_loading_5v5.jpg',
      accentColor: AppColors.hextechYellowLight,
      icon: Icons.sports_esports_rounded,
    ),
  ];

  void _openImageViewer(BuildContext context, _DraftPhaseShowcaseItem item) {
    HapticFeedback.selectionClick();
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.92),
      builder: (ctx) {
        return Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: SafeArea(
            child: Stack(
              children: [
                Center(
                  child: InteractiveViewer(
                    minScale: 1.0,
                    maxScale: 4.0,
                    child: Image.asset(
                      item.assetPath,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  left: 16,
                  right: 16,
                  child: Row(
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: item.accentColor.withValues(alpha: 0.5),
                            ),
                          ),
                          child: Text(
                            '${item.phaseBadge} · ${item.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.display(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Material(
                        color: Colors.black.withValues(alpha: 0.75),
                        shape: const CircleBorder(),
                        child: IconButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  bottom: 18,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        'Pellizca para hacer zoom',
                        style: AppTypography.body(
                          fontSize: 11.5,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.deepDarkBg,
      appBar: AppBar(
        backgroundColor: AppTheme.background,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Lo que hace el sistema',
              style: AppTypography.display(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            Text(
              'Recorrido real por cada fase del Draft',
              style: AppTypography.body(
                fontSize: 11,
                color: Colors.white60,
              ),
            ),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
        children: [
          _buildIntroCard(),
          const SizedBox(height: 16),
          for (int i = 0; i < _phases.length; i++) ...[
            _buildPhaseCard(context, _phases[i], i + 1),
            const SizedBox(height: 16),
          ],
          _buildFooterActions(context),
        ],
      ),
    );
  }

  Widget _buildIntroCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppTheme.hextechCyan.withValues(alpha: 0.16),
            AppTheme.cardDark,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppTheme.hextechCyan.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppTheme.hextechCyan.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppTheme.hextechCyan.withValues(alpha: 0.45),
              ),
            ),
            child: const Icon(
              Icons.auto_awesome_rounded,
              color: AppTheme.hextechCyan,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Consejos inteligentes según la fase',
                  style: AppTypography.display(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  'Drafting analiza tu pantalla en cada momento del Draft —desde la Tier List al elegir campeón hasta el 5v5 en la pantalla de carga— y cambia sus recomendaciones automáticamente según lo que detecta.',
                  style: AppTypography.body(
                    fontSize: 12.4,
                    color: Colors.white.withValues(alpha: 0.84),
                    height: 1.42,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPhaseCard(
    BuildContext context,
    _DraftPhaseShowcaseItem item,
    int stepNumber,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.cardDark,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: item.accentColor.withValues(alpha: 0.32),
          width: 1.1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Cabecera de fase
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 15, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: item.accentColor.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: item.accentColor.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(item.icon, color: item.accentColor, size: 14),
                          const SizedBox(width: 5),
                          Text(
                            item.phaseBadge,
                            style: AppTypography.display(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                              color: item.accentColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '$stepNumber / ${_phases.length}',
                      style: AppTypography.display(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white38,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  item.title,
                  style: AppTypography.display(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),

          // Captura real interactiva (tocar para ampliar)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: InkWell(
              onTap: () => _openImageViewer(context, item),
              borderRadius: BorderRadius.circular(14),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Stack(
                  children: [
                    AspectRatio(
                      aspectRatio: 16 / 8.2,
                      child: Image.asset(
                        item.assetPath,
                        fit: BoxFit.cover,
                        width: double.infinity,
                      ),
                    ),
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.2),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.zoom_in_rounded,
                              color: Colors.white,
                              size: 14,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Ampliar',
                              style: AppTypography.display(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Explicación de qué detecta y qué aconseja
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildInfoLine(
                  label: 'Qué detecta:',
                  text: item.detectsSummary,
                  color: Colors.white70,
                ),
                const SizedBox(height: 8),
                _buildInfoLine(
                  label: 'Qué te entrega:',
                  text: item.adviceSummary,
                  color: Colors.white,
                ),
                const SizedBox(height: 11),
                for (final point in item.highlights)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.check_circle_rounded,
                            color: item.accentColor,
                            size: 15,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            point,
                            style: AppTypography.body(
                              fontSize: 12.2,
                              color: Colors.white.withValues(alpha: 0.85),
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoLine({
    required String label,
    required String text,
    required Color color,
  }) {
    return RichText(
      text: TextSpan(
        children: [
          TextSpan(
            text: '$label ',
            style: AppTypography.display(
              fontSize: 12.6,
              fontWeight: FontWeight.w800,
              color: AppTheme.hextechCyan,
            ),
          ),
          TextSpan(
            text: text,
            style: AppTypography.body(
              fontSize: 12.6,
              color: color,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooterActions(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '¿Listo para usarlo en tus partidas?',
            style: AppTypography.display(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Puedes consultar los pasos de activación o enviarnos una captura si notas algún detalle raro.',
            style: AppTypography.body(
              fontSize: 12,
              color: Colors.white60,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () {
              HapticFeedback.selectionClick();
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const AppGuideScreen()),
              );
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.hextechCyan,
              side: BorderSide(
                color: AppTheme.hextechCyan.withValues(alpha: 0.5),
              ),
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
              ),
            ),
            icon: const Icon(Icons.school_rounded, size: 18),
            label: Text(
              'Ver pasos para activar la burbuja',
              style: AppTypography.display(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: AppTheme.hextechCyan,
              ),
            ),
          ),
          if (onOpenBugReport != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () {
                HapticFeedback.selectionClick();
                onOpenBugReport!();
              },
              style: TextButton.styleFrom(
                foregroundColor: AppColors.hextechYellowLight,
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
              icon: const Icon(Icons.report_problem_outlined, size: 17),
              label: Text(
                'Si el sistema se equivocó, envía tus capturas',
                style: AppTypography.display(
                  fontSize: 12.2,
                  fontWeight: FontWeight.w700,
                  color: AppColors.hextechYellowLight,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
