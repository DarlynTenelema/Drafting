import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_theme.dart';

import '../core/constants/storage_keys.dart';
import '../core/models/dodge_models.dart';
import '../shared/widgets/virtual_joystick_painter.dart';
export '../core/models/dodge_models.dart';

part '../features/dodge_simulator/dodge_game_engine.dart';
part '../features/dodge_simulator/dodge_arena_painter.dart';

class DodgeSimulatorScreen extends StatefulWidget {
  final String userName;
  final String? userPhotoUrl;
  final VoidCallback? onExit;
  final bool isActive;

  const DodgeSimulatorScreen({
    super.key,
    required this.userName,
    this.userPhotoUrl,
    this.onExit,
    this.isActive = true,
  });

  @override
  State<DodgeSimulatorScreen> createState() => _DodgeSimulatorScreenState();
}

class _DodgeSimulatorScreenState extends State<DodgeSimulatorScreen>
    with SingleTickerProviderStateMixin {
  late final DodgeGameEngine _engine;
  late final Ticker _ticker;
  Duration _lastElapsed = Duration.zero;

  ui.Image? _avatarImage;
  final Map<SimChampion, ui.Image> _championImages = {};

  Offset? _joystickOrigin;
  Offset _joystickKnob = Offset.zero;
  static const double _joystickMaxRadius = 56.0;
  final ValueNotifier<int> _joystickTick = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _engine = DodgeGameEngine();
    _engine.loadRecords();

    _loadAllChampionAssets();
    _loadUserAvatarImage();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.isActive) {
        _applyLandscapeOrientation();
      }
    });

    _ticker = createTicker((Duration elapsed) {
      if (!widget.isActive) {
        _lastElapsed = elapsed;
        return;
      }
      final double dt =
          (elapsed - _lastElapsed).inMicroseconds / Duration.microsecondsPerSecond;
      _lastElapsed = elapsed;
      if (dt > 0) {
        _engine.update(dt);
      }
    });
    _ticker.start();
  }

  @override
  void didUpdateWidget(covariant DodgeSimulatorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      _lastElapsed = Duration.zero;
      _applyLandscapeOrientation();
    } else if (oldWidget.isActive && !widget.isActive) {
      _joystickOrigin = null;
      _joystickKnob = Offset.zero;
      _engine.setJoystick(Offset.zero);
      _joystickTick.value++;
      _restorePortraitOrientation();
    }
  }

  Future<void> _applyLandscapeOrientation() async {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  Future<void> _restorePortraitOrientation() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
  }

  Future<void> _handleExit() async {
    _joystickOrigin = null;
    _joystickKnob = Offset.zero;
    _engine.setJoystick(Offset.zero);
    _joystickTick.value++;

    await _restorePortraitOrientation();
    if (!mounted) return;
    if (widget.onExit != null) {
      widget.onExit!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _loadAllChampionAssets() async {
    for (final champ in SimChampion.values) {
      try {
        final ByteData data = await rootBundle.load(champ.assetPath);
        final ui.Codec codec = await ui.instantiateImageCodec(
          data.buffer.asUint8List(),
          targetWidth: 128,
          targetHeight: 128,
        );
        final ui.FrameInfo frame = await codec.getNextFrame();
        if (mounted) {
          setState(() {
            _championImages[champ] = frame.image;
          });
        }
      } catch (e) {
        debugPrint('No se pudo cargar ícono ${champ.assetPath}: $e');
      }
    }
  }

  Future<void> _loadUserAvatarImage() async {
    final url = widget.userPhotoUrl;
    if (url == null || url.isEmpty) return;
    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        final codec = await ui.instantiateImageCodec(
          response.bodyBytes,
          targetWidth: 128,
          targetHeight: 128,
        );
        final frame = await codec.getNextFrame();
        if (mounted) {
          setState(() {
            _avatarImage = frame.image;
          });
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _ticker.dispose();
    _joystickTick.dispose();
    _engine.dispose();
    _avatarImage?.dispose();
    for (final img in _championImages.values) {
      img.dispose();
    }
    _restorePortraitOrientation();
    super.dispose();
  }

  void _onJoystickPanStart(DragStartDetails details) {
    _joystickOrigin = details.localPosition;
    _joystickKnob = details.localPosition;
    _engine.setJoystick(Offset.zero);
    _joystickTick.value++;
  }

  void _onJoystickPanUpdate(DragUpdateDetails details) {
    if (_joystickOrigin == null) return;
    final Offset delta = details.localPosition - _joystickOrigin!;
    final double dist = delta.distance;
    if (dist <= _joystickMaxRadius) {
      _joystickKnob = details.localPosition;
      _engine.setJoystick(delta / _joystickMaxRadius);
    } else {
      final Offset dir = delta / dist;
      final Offset clamped = dir * _joystickMaxRadius;
      // Base flotante dinámica: sigue suavemente al pulgar para cambiar de dirección al instante
      _joystickOrigin = details.localPosition - clamped;
      _joystickKnob = details.localPosition;
      _engine.setJoystick(dir);
    }
    _joystickTick.value++;
  }

  void _onJoystickPanEnd(DragEndDetails details) {
    _joystickOrigin = null;
    _joystickKnob = Offset.zero;
    _engine.setJoystick(Offset.zero);
    _joystickTick.value++;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B131E),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final Size arenaSize = Size(constraints.maxWidth, constraints.maxHeight);
          return Stack(
            fit: StackFit.expand,
            children: [
              // 1. LIENZO DEL JUEGO (Conserva el tamaño estético y amplio de cámara 2150)
              RepaintBoundary(
                child: CustomPaint(
                  size: arenaSize,
                  painter: _DodgeArenaPainter(
                    engine: _engine,
                    userName: widget.userName,
                    avatarImage: _avatarImage,
                    championImages: _championImages,
                  ),
                  child: const SizedBox.expand(),
                ),
              ),

              // 2. ZONA TÁCTIL DEL JOYSTICK (Mitad izquierda de la pantalla)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: constraints.maxWidth * 0.55,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: _onJoystickPanStart,
                  onPanUpdate: _onJoystickPanUpdate,
                  onPanEnd: _onJoystickPanEnd,
                  onPanCancel: () {
                    _joystickOrigin = null;
                    _joystickKnob = Offset.zero;
                    _engine.setJoystick(Offset.zero);
                    _joystickTick.value++;
                  },
                  child: AnimatedBuilder(
                    animation: _joystickTick,
                    builder: (context, _) {
                      return CustomPaint(
                        painter: VirtualJoystickPainter(
                          origin: _joystickOrigin,
                          knob: _joystickKnob,
                          maxRadius: _joystickMaxRadius,
                        ),
                        child: const SizedBox.expand(),
                      );
                    },
                  ),
                ),
              ),

              // 3. HUD SUPERIOR ADAPTABLE
              Positioned(
                top: 8,
                left: 12,
                right: 12,
                child: SafeArea(
                  bottom: false,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          InkWell(
                            onTap: _handleExit,
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: AppColors.background.withValues(alpha: 0.9),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: Colors.white24),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.arrow_back_ios_new_rounded,
                                      color: Colors.white, size: 13),
                                  const SizedBox(width: 4),
                                  Text(
                                    'Salir',
                                    style: AppTypography.display(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          _buildDifficultySelector(),
                          InkWell(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              _engine.togglePause();
                            },
                            borderRadius: BorderRadius.circular(12),
                            child: AnimatedBuilder(
                              animation: _engine.hudNotifier,
                              builder: (context, _) {
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: _engine.isPaused
                                        ? AppColors.hextechCyan.withValues(alpha: 0.25)
                                        : AppColors.background.withValues(alpha: 0.9),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: _engine.isPaused
                                          ? AppColors.hextechCyan
                                          : Colors.white24,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _engine.isPaused
                                            ? Icons.play_arrow_rounded
                                            : Icons.tune_rounded,
                                        color: AppColors.hextechCyan,
                                        size: 15,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        'Campeones (${_engine.enabledChampions.length}/5)',
                                        style: AppTypography.display(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),

                      AnimatedBuilder(
                        animation: _engine.hudNotifier,
                        builder: (context, _) {
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: AppColors.background.withValues(alpha: 0.9),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: AppColors.hextechCyan.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _buildHudMetric(
                                  icon: Icons.timer_outlined,
                                  color: AppColors.hextechCyan,
                                  label: 'TIEMPO',
                                  value: '${_engine.survivalTime.toStringAsFixed(1)}s',
                                ),
                                const SizedBox(width: 10),
                                _buildHudMetric(
                                  icon: Icons.shield_rounded,
                                  color: AppColors.hextechEmerald,
                                  label: 'ESQUIVES',
                                  value: '${_engine.dodgedCount}',
                                ),
                                const SizedBox(width: 10),
                                _buildHudMetric(
                                  icon: Icons.local_fire_department_rounded,
                                  color: AppColors.hextechAmber,
                                  label: 'RACHA',
                                  value: 'x${_engine.currentStreak}',
                                ),
                                const SizedBox(width: 10),
                                _buildHudMetric(
                                  icon: Icons.bolt_rounded,
                                  color: AppColors.hextechPurpleBright,
                                  label: 'REFLEJO',
                                  value: _engine.averageReactionMs > 0
                                      ? '${_engine.averageReactionMs} ms'
                                      : '-- ms',
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),

              // 4. BOTONES DE FLASH (10s / 5 Esquives) Y SPRINT
              Positioned(
                right: 24,
                bottom: 20,
                child: SafeArea(
                  top: false,
                  child: AnimatedBuilder(
                    animation: _engine.hudNotifier,
                    builder: (context, _) {
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildSummonerSpellButton(
                            label: 'Sprint',
                            icon: Icons.directions_run_rounded,
                            color: AppColors.accent,
                            cooldown: _engine.sprintCooldown,
                            maxCooldown: DodgeGameEngine.sprintMaxCooldown,
                            onTap: _engine.castSprint,
                            size: 54,
                          ),
                          const SizedBox(width: 16),
                          _buildSummonerSpellButton(
                            label: 'FLASH (10s)',
                            icon: Icons.flash_on_rounded,
                            color: AppColors.hextechYellow,
                            cooldown: _engine.flashCooldown,
                            maxCooldown: DodgeGameEngine.flashMaxCooldown,
                            onTap: _engine.castFlash,
                            size: 70,
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),

              // 5. MODAL DE PAUSA Y CONFIGURACIÓN
              AnimatedBuilder(
                animation: _engine.hudNotifier,
                builder: (context, _) {
                  if (!_engine.isPaused || _engine.isGameOver) {
                    return const SizedBox.shrink();
                  }
                  return _buildPauseAndSettingsOverlay();
                },
              ),

              // 6. MODAL DE FIN DE PARTIDA
              AnimatedBuilder(
                animation: _engine.hudNotifier,
                builder: (context, _) {
                  if (!_engine.isGameOver) return const SizedBox.shrink();
                  return _buildGameOverOverlay();
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildDifficultySelector() {
    return AnimatedBuilder(
      animation: _engine.hudNotifier,
      builder: (context, _) {
        return Container(
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(
            color: AppColors.background.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildDiffChip(
                diff: DodgeDifficulty.easy,
                label: 'Fácil',
                activeColor: AppColors.hextechEmerald,
              ),
              _buildDiffChip(
                diff: DodgeDifficulty.medium,
                label: 'Medio',
                activeColor: AppColors.hextechAmber,
              ),
              _buildDiffChip(
                diff: DodgeDifficulty.hard,
                label: 'Difícil',
                activeColor: AppColors.hextechCrimson,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDiffChip({
    required DodgeDifficulty diff,
    required String label,
    required Color activeColor,
  }) {
    final bool selected = _engine.difficulty == diff;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        _engine.resetGame(newDifficulty: diff);
      },
      borderRadius: BorderRadius.circular(9),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? activeColor.withValues(alpha: 0.22) : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected ? activeColor : Colors.transparent,
            width: 1.2,
          ),
        ),
        child: Text(
          label,
          style: AppTypography.display(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            color: selected ? Colors.white : Colors.white54,
          ),
        ),
      ),
    );
  }

  Widget _buildHudMetric({
    required IconData icon,
    required Color color,
    required String label,
    required String value,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: color, size: 14),
        const SizedBox(width: 4),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: AppTypography.display(
                fontSize: 8,
                fontWeight: FontWeight.w700,
                color: Colors.white54,
              ),
            ),
            Text(
              value,
              style: AppTypography.display(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSummonerSpellButton({
    required String label,
    required IconData icon,
    required Color color,
    required double cooldown,
    required double maxCooldown,
    required VoidCallback onTap,
    double size = 58,
  }) {
    final bool isReady = cooldown <= 0;
    return GestureDetector(
      onTapDown: (_) => onTap(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.background,
              border: Border.all(
                color: isReady ? color : Colors.white24,
                width: 2.8,
              ),
              boxShadow: isReady
                  ? [
                      BoxShadow(
                        color: color.withValues(alpha: 0.5),
                        blurRadius: 16,
                        spreadRadius: 2,
                      ),
                    ]
                  : null,
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(
                  icon,
                  color: isReady ? color : Colors.white24,
                  size: size * 0.48,
                ),
                if (!isReady)
                  Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black.withValues(alpha: 0.68),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      cooldown.toStringAsFixed(1),
                      style: AppTypography.display(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 15,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: AppTypography.display(
              color: isReady ? Colors.white : Colors.white38,
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPauseAndSettingsOverlay() {
    return Container(
      color: Colors.black.withValues(alpha: 0.72),
      alignment: Alignment.center,
      child: SingleChildScrollView(
        child: Container(
          width: 460,
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
                color: AppColors.hextechCyan.withValues(alpha: 0.45), width: 1.5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.tune_rounded, color: AppColors.hextechCyan, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        'CONFIGURAR ENTRENAMIENTO 2D',
                        style: AppTypography.display(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    onPressed: _engine.togglePause,
                    icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Selecciona los campeones enemigos que deseas esquivar:',
                style: AppTypography.body(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _buildChampFilterChip(
                    champ: SimChampion.malphite,
                    label: 'Malphite (Te persigue + R)',
                    color: AppColors.hextechAmberDark,
                  ),
                  _buildChampFilterChip(
                    champ: SimChampion.chogath,
                    label: "Cho'Gath (Te persigue + Q)",
                    color: AppColors.hextechPurpleBright,
                  ),
                  _buildChampFilterChip(
                    champ: SimChampion.ziggs,
                    label: 'Ziggs (Pin + Mega Bomba)',
                    color: AppColors.hextechOrange,
                  ),
                  _buildChampFilterChip(
                    champ: SimChampion.lux,
                    label: 'Lux (Pin + Q, E, R)',
                    color: AppColors.hextechRose,
                  ),
                  _buildChampFilterChip(
                    champ: SimChampion.ezreal,
                    label: 'Ezreal (Pin + Q, R)',
                    color: AppColors.accent,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _engine.immortalPracticeMode = !_engine.immortalPracticeMode;
                  });
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: _engine.immortalPracticeMode
                        ? AppColors.hextechEmerald.withValues(alpha: 0.15)
                        : Colors.white.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _engine.immortalPracticeMode
                          ? AppColors.hextechEmerald
                          : Colors.white12,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _engine.immortalPracticeMode
                            ? Icons.verified_user_rounded
                            : Icons.shield_outlined,
                        color: _engine.immortalPracticeMode
                            ? AppColors.hextechEmerald
                            : Colors.white54,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Modo Práctica Infinita (Inmortal)',
                          style: AppTypography.display(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Switch(
                        value: _engine.immortalPracticeMode,
                        activeThumbColor: AppColors.hextechEmerald,
                        onChanged: (val) {
                          setState(() {
                            _engine.immortalPracticeMode = val;
                          });
                        },
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _engine.resetGame(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white24),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: Text(
                        'Reiniciar',
                        style: AppTypography.display(
                            fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _engine.togglePause,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.hextechCyan,
                        foregroundColor: AppColors.deepDarkBg,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: Text(
                        'Continuar',
                        style: AppTypography.display(
                            fontWeight: FontWeight.w900, fontSize: 13),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChampFilterChip({
    required SimChampion champ,
    required String label,
    required Color color,
  }) {
    final bool active = _engine.enabledChampions.contains(champ);
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        _engine.toggleChampionFilter(champ);
      },
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? color.withValues(alpha: 0.22)
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? color : Colors.white12,
            width: 1.3,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              active ? Icons.check_circle_rounded : Icons.circle_outlined,
              color: active ? color : Colors.white38,
              size: 14,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: AppTypography.display(
                color: active ? Colors.white : Colors.white54,
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGameOverOverlay() {
    return Container(
      color: Colors.black.withValues(alpha: 0.76),
      alignment: Alignment.center,
      child: SingleChildScrollView(
        child: Container(
          width: 440,
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
                color: AppColors.hextechCyan.withValues(alpha: 0.45), width: 1.5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'ENTRENAMIENTO FINALIZADO',
                    style: AppTypography.display(
                      color: AppColors.hextechCyan,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  if (_engine.achievedNewRecord) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppColors.hextechYellow.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.hextechYellow),
                      ),
                      child: Text(
                        '¡NUEVO RÉCORD!',
                        style: AppTypography.display(
                          color: AppColors.hextechYellow,
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _buildSummaryStat(
                    'Tiempo',
                    '${_engine.survivalTime.toStringAsFixed(1)}s',
                    'Récord: ${_engine.recordSurvivalTime.toStringAsFixed(1)}s',
                  ),
                  _buildSummaryStat(
                    'Esquives',
                    '${_engine.dodgedCount}',
                    'Récord: ${_engine.recordDodgedCount}',
                  ),
                  _buildSummaryStat(
                    'Mejor Racha',
                    'x${_engine.bestStreak}',
                    'Récord: x${_engine.recordBestStreak}',
                  ),
                  _buildSummaryStat(
                    'Reflejo Prom.',
                    _engine.averageReactionMs > 0
                        ? '${_engine.averageReactionMs} ms'
                        : 'N/A',
                    _engine.recordBestReactionMs > 0
                        ? 'Mejor: ${_engine.recordBestReactionMs} ms'
                        : 'Mejor: --',
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _handleExit,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white70,
                        side: const BorderSide(color: Colors.white24),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Text(
                        'Volver a Drafting',
                        style: AppTypography.display(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _engine.resetGame(),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.hextechEmerald,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      icon: const Icon(Icons.replay_rounded, size: 18),
                      label: Text(
                        'Jugar de Nuevo',
                        style: AppTypography.display(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryStat(String label, String value, String subRecord) {
    return Column(
      children: [
        Text(
          value,
          style: AppTypography.display(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: AppTypography.body(
            color: Colors.white70,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subRecord,
          style: AppTypography.display(
            color: AppColors.hextechCyan,
            fontSize: 10,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

/// Renderizador 2D que conserva el campo amplio (zoom 2150) y las figuras compactas,
/// mostrando a los campeones persiguiendo activamente al jugador antes de lanzar.
