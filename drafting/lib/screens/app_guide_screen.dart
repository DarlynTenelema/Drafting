import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../core/services/language_service.dart';
import '../core/services/native_service.dart';
import '../theme/app_theme.dart';

class _GuideStepItem {
  final int number;
  final String title;
  final String body;
  final String? tip;
  final IconData icon;

  const _GuideStepItem({
    required this.number,
    required this.title,
    required this.body,
    this.tip,
    required this.icon,
  });

  String get speechText =>
      tip != null && tip!.isNotEmpty ? 'Paso $number. $title. $body $tip' : 'Paso $number. $title. $body';
}

/// Pantalla de Guía completa paso a paso para:
/// 1) Sistema de Consultas de Draft (IA 100% Local en Wild Rift)
/// 2) Sistema de Llamadas de Voz (Gemini 2.5 Flash + LiveKit)
///
/// Incluye narración 100% local con `NativeService.speakLocalText` para que el
/// usuario pueda escuchar toda la guía o paso por paso sin tener que leer.
class AppGuideScreen extends StatefulWidget {
  final int initialTabIndex;

  const AppGuideScreen({
    super.key,
    this.initialTabIndex = 0,
  });

  @override
  State<AppGuideScreen> createState() => _AppGuideScreenState();
}

class _AppGuideScreenState extends State<AppGuideScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  StreamSubscription<Map<dynamic, dynamic>>? _ttsEventSub;

  bool _isSpeaking = false;
  int? _activeStepIndex;
  int _activeTabWhenSpeaking = 0;
  double _speechRate = 1.05;
  int _narrationSession = 0;

  static const List<_GuideStepItem> _queriesSteps = [
    _GuideStepItem(
      number: 1,
      title: 'Descarga la IA local',
      body: 'Toca la tarjeta de IA local en Inicio y espera al 100% (se pondrá verde). Solo se hace una vez.',
      tip: 'Usa Wi-Fi para descargar más rápido.',
      icon: Icons.download_for_offline_rounded,
    ),
    _GuideStepItem(
      number: 2,
      title: 'Elige tu OTP (opcional)',
      body: 'Toca "Campeón OTP" en Inicio si quieres que la IA priorice tu main cuando sea viable.',
      icon: Icons.star_rounded,
    ),
    _GuideStepItem(
      number: 3,
      title: 'Activa la burbuja',
      body: 'Pulsa el botón grande del centro y acepta los permisos de superposición y captura de pantalla.',
      icon: Icons.bolt_rounded,
    ),
    _GuideStepItem(
      number: 4,
      title: 'Abre el Draft de Wild Rift',
      body: 'Entra a tu partida en horizontal y mueve la burbuja a un borde para que no estorbe.',
      icon: Icons.sports_esports_rounded,
    ),
    _GuideStepItem(
      number: 5,
      title: 'Toca la burbuja en tu turno',
      body: 'Recibirás Plan A, B y C con runas al instante, y la voz te los leerá automáticamente.',
      tip: 'Si te quitan el pick, toca Reconsultar.',
      icon: Icons.auto_awesome_rounded,
    ),
    _GuideStepItem(
      number: 6,
      title: 'Limpia al entrar a partida',
      body: 'Arrastra la burbuja a la (X) roja al terminar el Draft. Para sacarla de nuevo, baja notificaciones y toca "Llamar Burbuja".',
      icon: Icons.cleaning_services_rounded,
    ),
  ];

  static const List<_GuideStepItem> _voiceSteps = [
    _GuideStepItem(
      number: 1,
      title: 'Pon tu nombre exacto de Wild Rift',
      body: 'Toca "Mi Nombre WR" en Inicio, escribe tu nickname tal cual aparece en el juego (mayúsculas y símbolos) y guarda.',
      icon: Icons.badge_rounded,
    ),
    _GuideStepItem(
      number: 2,
      title: 'Activa micrófono y burbuja',
      body: 'Acepta el permiso de micrófono y pulsa el botón grande del centro en Inicio.',
      icon: Icons.mic_rounded,
    ),
    _GuideStepItem(
      number: 3,
      title: 'Toca Llamada en el Draft',
      body: 'En selección de campeones (en horizontal), pulsa el botón verde de llamada en la burbuja.',
      tip: 'No tapes la columna de nombres de la izquierda.',
      icon: Icons.record_voice_over_rounded,
    ),
    _GuideStepItem(
      number: 4,
      title: 'Acepta a tus aliados',
      body: 'Cuando otro aliado de tu partida haga lo mismo, verás su tarjeta con color. Pulsa "Conectar" (ambos deben aceptar).',
      icon: Icons.style_rounded,
    ),
    _GuideStepItem(
      number: 5,
      title: 'Habla sin estorbos',
      body: 'Puedes mutear, sacar a alguien con su (X) o arrastrar las tarjetas a la (X) para ocultarlas sin colgar.',
      tip: 'Sin baneos: empiezas en 80 pts (Azul) y recuperas +2/día.',
      icon: Icons.headset_mic_rounded,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 1),
    );
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) {
        _stopNarration();
      }
    });

    _ttsEventSub = NativeService.onEvent.listen((event) {
      if (!mounted) return;
      final status = event['status']?.toString() ?? '';
      final uttId = event['utteranceId']?.toString() ?? '';
      if (!uttId.startsWith('guide_s$_narrationSession')) return;

      if (status == 'GUIDE_TTS_START') {
        if (!_isSpeaking) {
          setState(() => _isSpeaking = true);
        }
      } else if (status == 'GUIDE_TTS_DONE') {
        if (_activeStepIndex != null) {
          final steps = _stepsForTab(_activeTabWhenSpeaking);
          final next = _activeStepIndex! + 1;
          if (next < steps.length) {
            _speakStepAt(next);
            return;
          }
        }
        setState(() {
          _isSpeaking = false;
          _activeStepIndex = null;
        });
      } else if (status == 'GUIDE_TTS_ERROR') {
        setState(() {
          _isSpeaking = false;
          _activeStepIndex = null;
        });
      }
    });
  }

  @override
  void dispose() {
    _ttsEventSub?.cancel();
    NativeService.stopLocalSpeech();
    _tabController.dispose();
    super.dispose();
  }

  List<_GuideStepItem> _stepsForTab(int index) =>
      index == 0 ? _queriesSteps : _voiceSteps;

  Future<void> _stopNarration() async {
    _narrationSession++;
    await NativeService.stopLocalSpeech();
    if (!mounted) return;
    setState(() {
      _isSpeaking = false;
      _activeStepIndex = null;
    });
  }

  Future<void> _toggleReadAllCurrentTab() async {
    HapticFeedback.selectionClick();
    if (_isSpeaking) {
      await _stopNarration();
      return;
    }
    _activeTabWhenSpeaking = _tabController.index;
    await _speakStepAt(0);
  }

  Future<void> _speakStepAt(int index) async {
    final tabIdx = _activeTabWhenSpeaking;
    final steps = _stepsForTab(tabIdx);
    if (index < 0 || index >= steps.length) return;

    _narrationSession++;
    final session = _narrationSession;

    if (mounted) {
      setState(() {
        _isSpeaking = true;
        _activeStepIndex = index;
      });
    }

    final langCode = LanguageService.instance.currentLanguage.toLowerCase();
    final safeLang = langCode.length >= 2 ? langCode.substring(0, 2) : 'es';

    final ok = await NativeService.speakLocalText(
      text: steps[index].speechText,
      language: safeLang,
      speechRate: _speechRate,
      utteranceId: 'guide_s${session}_step_$index',
    );

    if (!ok && mounted) {
      setState(() {
        _isSpeaking = false;
        _activeStepIndex = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo iniciar la voz local en este dispositivo.'),
          backgroundColor: AppTheme.hextechCrimson,
        ),
      );
    }
  }

  void _cycleSpeechRate() {
    HapticFeedback.selectionClick();
    setState(() {
      if (_speechRate < 1.0) {
        _speechRate = 1.05;
      } else if (_speechRate < 1.2) {
        _speechRate = 1.25;
      } else {
        _speechRate = 0.90;
      }
    });
    if (_isSpeaking && _activeStepIndex != null) {
      _speakStepAt(_activeStepIndex!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isQueriesTab = _tabController.index == 0;
    final Color accentColor =
        isQueriesTab ? AppTheme.hextechCyan : AppTheme.hextechEmerald;

    return Scaffold(
      backgroundColor: AppTheme.deepDarkBg,
      appBar: AppBar(
        backgroundColor: AppTheme.background,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Guía Rápida — Drafting',
              style: GoogleFonts.outfit(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            Text(
              'Pasos directos + voz local',
              style: GoogleFonts.inter(
                fontSize: 11,
                color: Colors.white60,
              ),
            ),
          ],
        ),
        bottom: TabBar(
          controller: _tabController,
          onTap: (_) => setState(() {}),
          indicatorColor: accentColor,
          indicatorWeight: 3,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white54,
          labelStyle: GoogleFonts.outfit(
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
          ),
          tabs: const [
            Tab(
              icon: Icon(Icons.auto_awesome_rounded, size: 18),
              text: 'Consultas (IA Local)',
            ),
            Tab(
              icon: Icon(Icons.headset_mic_rounded, size: 18),
              text: 'Llamadas de Voz',
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          _buildLocalVoicePlayerBar(accentColor),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildStepList(
                  steps: _queriesSteps,
                  tabIndex: 0,
                  accent: AppTheme.hextechCyan,
                  headerTitle: 'Consultas (IA Local)',
                  headerSubtitle:
                      '6 pasos rápidos para usar el asistente en Wild Rift.',
                ),
                _buildStepList(
                  steps: _voiceSteps,
                  tabIndex: 1,
                  accent: AppTheme.hextechEmerald,
                  headerTitle: 'Llamadas de Voz',
                  headerSubtitle:
                      '5 pasos rápidos para hablar con tu equipo en el Draft.',
                  extraLegend: _buildReputationColorsLegend(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocalVoicePlayerBar(Color accentColor) {
    final speedLabel = '${_speechRate.toStringAsFixed(2).replaceAll('.00', '')}x';
    final bool playingThisTab =
        _isSpeaking && _activeTabWhenSpeaking == _tabController.index;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            accentColor.withValues(alpha: 0.16),
            AppTheme.cardDark,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: accentColor.withValues(alpha: playingThisTab ? 0.75 : 0.35),
          width: playingThisTab ? 1.5 : 1.0,
        ),
      ),
      child: Row(
        children: [
          InkWell(
            onTap: _toggleReadAllCurrentTab,
            borderRadius: BorderRadius.circular(24),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: playingThisTab
                    ? AppTheme.hextechCrimson
                    : accentColor,
                boxShadow: [
                  BoxShadow(
                    color: (playingThisTab ? AppTheme.hextechCrimson : accentColor)
                        .withValues(alpha: 0.35),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: Icon(
                playingThisTab
                    ? Icons.stop_rounded
                    : Icons.volume_up_rounded,
                color: playingThisTab ? Colors.white : AppTheme.deepDarkBg,
                size: 24,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  playingThisTab && _activeStepIndex != null
                      ? 'Escuchando paso ${_activeStepIndex! + 1} de ${_stepsForTab(_tabController.index).length}...'
                      : 'Escuchar toda la guía',
                  style: GoogleFonts.outfit(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  playingThisTab
                      ? 'Toca Stop para detener'
                      : 'Un solo toque para oír todos los pasos de corrido.',
                  style: GoogleFonts.inter(
                    fontSize: 11.2,
                    color: Colors.white70,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            onTap: _cycleSpeechRate,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white12),
              ),
              child: Text(
                speedLabel,
                style: GoogleFonts.outfit(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: accentColor,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStepList({
    required List<_GuideStepItem> steps,
    required int tabIndex,
    required Color accent,
    required String headerTitle,
    required String headerSubtitle,
    Widget? extraLegend,
  }) {
    final bool isPlayingThisTab =
        _isSpeaking && _activeTabWhenSpeaking == tabIndex;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 30),
      child: Column(
        children: [
          // Una sola tarjeta unificada con todos los pasos de corrido
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            decoration: BoxDecoration(
              color: AppTheme.cardDark,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isPlayingThisTab
                    ? accent.withValues(alpha: 0.75)
                    : accent.withValues(alpha: 0.28),
                width: isPlayingThisTab ? 1.5 : 1.1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headerTitle,
                  style: GoogleFonts.outfit(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  headerSubtitle,
                  style: GoogleFonts.inter(
                    fontSize: 12.2,
                    color: Colors.white60,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 14),
                const Divider(color: Colors.white12, height: 1),
                const SizedBox(height: 10),
                ...List.generate(steps.length, (stepIdx) {
                  final step = steps[stepIdx];
                  final bool isLast = stepIdx == steps.length - 1;
                  final bool isCurrentlySpoken =
                      isPlayingThisTab && _activeStepIndex == stepIdx;

                  return Column(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: isCurrentlySpoken
                              ? accent.withValues(alpha: 0.14)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(14),
                          border: isCurrentlySpoken
                              ? Border.all(color: accent.withValues(alpha: 0.6))
                              : null,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: isCurrentlySpoken
                                    ? accent
                                    : accent.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(
                                  color: accent.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Center(
                                child: Text(
                                  '${step.number}',
                                  style: GoogleFonts.outfit(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w900,
                                    color: isCurrentlySpoken
                                        ? AppTheme.deepDarkBg
                                        : accent,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(step.icon, color: accent, size: 17),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          step.title,
                                          style: GoogleFonts.outfit(
                                            fontSize: 14.2,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                            height: 1.2,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    step.body,
                                    style: GoogleFonts.inter(
                                      fontSize: 12.8,
                                      color: Colors.white.withValues(alpha: 0.86),
                                      height: 1.42,
                                    ),
                                  ),
                                  if (step.tip != null && step.tip!.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Padding(
                                          padding: EdgeInsets.only(top: 1),
                                          child: Icon(
                                            Icons.lightbulb_outline_rounded,
                                            color: AppTheme.hextechGold,
                                            size: 14,
                                          ),
                                        ),
                                        const SizedBox(width: 5),
                                        Expanded(
                                          child: Text(
                                            step.tip!,
                                            style: GoogleFonts.inter(
                                              fontSize: 11.5,
                                              color: const Color(0xFFFDE68A),
                                              height: 1.32,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!isLast)
                        const Divider(
                          color: Colors.white10,
                          height: 10,
                          indent: 41,
                        ),
                    ],
                  );
                }),
              ],
            ),
          ),
          if (extraLegend != null) ...[
            const SizedBox(height: 12),
            extraLegend,
          ],
        ],
      ),
    );
  }

  Widget _buildReputationColorsLegend() {
    const items = [
      ('Verde (81–100)', 'Muy confiable', Color(0xFF10B981)),
      ('Azul (61–80)', 'Estándar (inicio 80)', Color(0xFF38BDF8)),
      ('Amarillo (41–60)', 'Precaución', Color(0xFFFACC15)),
      ('Naranja (21–40)', 'Conflictivo', Color(0xFFF97316)),
      ('Rojo (0–20)', 'Tú eliges si conectar', Color(0xFFEF4444)),
    ];

    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Colores de Tarjetas en Llamadas',
            style: GoogleFonts.outfit(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 10),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Row(
                children: [
                  Container(
                    width: 11,
                    height: 11,
                    decoration: BoxDecoration(
                      color: item.$3,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Text(
                    '${item.$1}: ',
                    style: GoogleFonts.outfit(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: item.$3,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      item.$2,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
