import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../engine/wombo_arena_engine.dart';
import '../models/wombo_models.dart';
import '../multiplayer/wombo_room_client.dart';
import '../painters/wombo_arena_painter.dart';

/// Arena de Pruebas Wombo Combo con interfaz y ergonomía estándar de Wild Rift:
/// - Arco radial de habilidades (Q, W, E, R) rodeando el botón grande de Ataque Básico.
/// - Flash + Ignite a la izquierda de Q.
/// - Botones mini satélite para `0s CD` y Reiniciar Maniquí.
/// - Joystick estilo Wild Rift en la esquina inferior izquierda.
class WomboArenaScreen extends StatefulWidget {
  final String userName;
  final List<WomboChampionDef> initialSquad;
  final String? roomCode;
  final Map<String, ui.Image>? preloadedImages;

  const WomboArenaScreen({
    super.key,
    required this.userName,
    required this.initialSquad,
    this.roomCode,
    this.preloadedImages,
  });

  @override
  State<WomboArenaScreen> createState() => _WomboArenaScreenState();
}

class _WomboArenaScreenState extends State<WomboArenaScreen>
    with SingleTickerProviderStateMixin {
  late final WomboArenaEngine _engine;
  late final Ticker _ticker;
  Duration _lastElapsed = Duration.zero;

  final Map<String, ui.Image> _championImages = {};

  Offset? _joystickOrigin;
  Offset _joystickKnob = Offset.zero;
  static const double _joystickMaxRadius = 52.0;
  final ValueNotifier<int> _joystickTick = ValueNotifier<int>(0);
  bool _showBreakdownModal = false;

  WomboRoomClient? _roomClient;
  WomboConnectionStatus _connStatus = WomboConnectionStatus.disconnected;
  String? _connError;
  double _netMoveAccum = 0.0;
  Offset _lastSentPos = Offset.zero;

  bool get _isOnline => widget.roomCode != null && widget.roomCode!.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (widget.preloadedImages != null) {
      _championImages.addAll(widget.preloadedImages!);
    }

    _engine = WomboArenaEngine(
      initialSquad: widget.initialSquad,
      localUserName: widget.userName,
    );

    _loadMissingSquadImages();
    _applyLandscapeOrientation();

    if (_isOnline) {
      _initOnlineRoom();
    }

    _ticker = createTicker((Duration elapsed) {
      final double dt =
          (elapsed - _lastElapsed).inMicroseconds / Duration.microsecondsPerSecond;
      _lastElapsed = elapsed;
      if (dt > 0) {
        _engine.update(dt);
        if (_isOnline && _connStatus == WomboConnectionStatus.connected) {
          _netMoveAccum += dt;
          if (_netMoveAccum >= 0.055) {
            _netMoveAccum = 0.0;
            final slot = _engine.activeSlot;
            if ((slot.position - _lastSentPos).distance > 2.5) {
              _lastSentPos = slot.position;
              _roomClient?.sendMove(
                slot.position.dx,
                slot.position.dy,
                slot.facingDir.dx,
                slot.facingDir.dy,
              );
            }
          }
        }
      }
    });
    _ticker.start();
  }

  void _initOnlineRoom() {
    _engine.isOnlineRoom = true;
    _roomClient = WomboRoomClient(
      onStatusChanged: (status, err) {
        if (!mounted) return;
        setState(() {
          _connStatus = status;
          _connError = err;
        });
      },
      onRoomState: (selfSlotId, players, zeroCd, roomLocked) {
        _engine.syncRemoteRoomPlayers(selfSlotId, players, zeroCd, roomLocked);
        _loadMissingSquadImages();
      },
      onRemoteMove: (slotId, x, y, fx, fy) {
        _engine.applyRemoteMove(slotId, Offset(x, y), Offset(fx, fy));
      },
      onRemoteCast: (slotId, abilityIndex, x, y, fx, fy) {
        _engine.applyRemoteCast(
          slotId,
          abilityIndex: abilityIndex,
          castOrigin: (x != null && y != null) ? Offset(x, y) : null,
          castDir: (fx != null && fy != null) ? Offset(fx, fy) : null,
        );
      },
      onRemoteFlash: (slotId, x, y) {
        _engine.applyRemoteFlash(slotId, Offset(x, y));
      },
      onRemoteResetDummy: () {
        _engine.resetDummyAndStats();
      },
      onRemoteZeroCooldown: (enabled) {
        _engine.applyRemoteZeroCooldown(enabled);
      },
    );

    final String initialChampId = widget.initialSquad.isNotEmpty
        ? widget.initialSquad.first.id
        : 'malphite';

    _roomClient!.connect(
      code: widget.roomCode!,
      playerName: widget.userName,
      championId: initialChampId,
    );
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

  Future<void> _loadMissingSquadImages() async {
    for (final slot in _engine.slots) {
      final String id = slot.champion.id;
      if (_championImages.containsKey(id)) continue;
      try {
        final ByteData data = await rootBundle.load(slot.champion.assetPath);
        final ui.Codec codec = await ui.instantiateImageCodec(
          data.buffer.asUint8List(),
          targetWidth: 112,
          targetHeight: 112,
        );
        final ui.FrameInfo frame = await codec.getNextFrame();
        if (mounted) {
          setState(() {
            _championImages[id] = frame.image;
          });
        } else {
          frame.image.dispose();
        }
      } catch (e) {
        debugPrint('No se pudo cargar ${slot.champion.assetPath}: $e');
      }
    }
  }

  Future<void> _copyRoomInvite() async {
    final code = widget.roomCode?.trim().toUpperCase();
    if (code == null || code.isEmpty) return;
    HapticFeedback.selectionClick();
    await Clipboard.setData(
      ClipboardData(
        text: '¡Únete a mi sala de Wombo Combo en Drafting! Código: $code',
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Código $code copiado. ¡Compártelo con tus amigos!'),
        duration: const Duration(seconds: 2),
        backgroundColor: const Color(0xFF0F172A),
      ),
    );
  }

  Future<void> _handleExit() async {
    _joystickOrigin = null;
    _joystickKnob = Offset.zero;
    _engine.setJoystick(Offset.zero);
    await _roomClient?.disconnect();
    await _restorePortraitOrientation();
    if (mounted) {
      Navigator.of(context).maybePop();
    }
  }

  @override
  void dispose() {
    _roomClient?.disconnect();
    _ticker.dispose();
    _joystickTick.dispose();
    _engine.dispose();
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

  void _triggerCast(int abilityIndex) {
    final slot = _engine.activeSlot;
    final Offset castOrigin = slot.position;
    final bool fired = _engine.castAbility(abilityIndex: abilityIndex);
    if (fired && _isOnline) {
      _roomClient?.sendCast(
        abilityIndex: abilityIndex,
        x: castOrigin.dx,
        y: castOrigin.dy,
        fx: slot.facingDir.dx,
        fy: slot.facingDir.dy,
      );
    }
  }

  void _triggerBasicAttack() {
    final slot = _engine.activeSlot;
    final Offset castOrigin = slot.position;
    final bool fired = _engine.castBasicAttack();
    if (fired && _isOnline) {
      _roomClient?.sendCast(
        abilityIndex: 4,
        x: castOrigin.dx,
        y: castOrigin.dy,
        fx: slot.facingDir.dx,
        fy: slot.facingDir.dy,
      );
    }
  }

  void _triggerIgnite() {
    final slot = _engine.activeSlot;
    final Offset castOrigin = slot.position;
    final bool fired = _engine.castIgnite();
    if (fired && _isOnline) {
      _roomClient?.sendCast(
        abilityIndex: 5,
        x: castOrigin.dx,
        y: castOrigin.dy,
        fx: slot.facingDir.dx,
        fy: slot.facingDir.dy,
      );
    }
  }

  void _triggerFlash() {
    final bool flashed = _engine.castFlash();
    if (flashed && _isOnline) {
      final pos = _engine.activeSlot.position;
      _lastSentPos = pos;
      _roomClient?.sendFlash(pos.dx, pos.dy);
    }
  }

  void _triggerToggleZeroCd() {
    _engine.toggleZeroCooldown();
    if (_isOnline) {
      _roomClient?.sendToggleZeroCooldown(_engine.zeroCooldownMode);
    }
  }

  void _triggerResetDummy() {
    _engine.resetDummyAndStats();
    if (_isOnline) {
      _roomClient?.sendResetDummy();
    }
  }

  void _triggerToggleRoomLock() {
    if (!_isOnline || !_engine.isLocalHost) return;
    HapticFeedback.selectionClick();
    final bool nextLocked = !_engine.isRoomLocked;
    _roomClient?.sendToggleLock(nextLocked);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          nextLocked
              ? 'Sala cerrada: nadie más podrá unirse.'
              : 'Sala abierta: tus amigos pueden entrar con el código.',
        ),
        duration: const Duration(seconds: 2),
        backgroundColor: const Color(0xFF0F172A),
      ),
    );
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
              // 1. LIENZO DE LA ARENA (60 FPS)
              RepaintBoundary(
                child: CustomPaint(
                  size: arenaSize,
                  painter: WomboArenaPainter(
                    engine: _engine,
                    championImages: _championImages,
                  ),
                  child: const SizedBox.expand(),
                ),
              ),

              // 2. ZONA TÁCTIL DEL JOYSTICK ESTILO WILD RIFT (Mitad izquierda)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: constraints.maxWidth * 0.44,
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
                    builder: (context, _) => CustomPaint(
                      painter: _WildRiftJoystickPainter(
                        origin: _joystickOrigin,
                        knob: _joystickKnob,
                        maxRadius: _joystickMaxRadius,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),

              // 3. HUD SUPERIOR MINIMALISTA ESTILO WILD RIFT
              Positioned(
                top: 8,
                left: 12,
                right: 12,
                child: SafeArea(
                  bottom: false,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Esquina superior izquierda: Botón Salir + Sala Online o Selector 1-5
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildWildRiftIconChip(
                            icon: Icons.arrow_back_ios_new_rounded,
                            tooltip: 'Salir',
                            onTap: _handleExit,
                          ),
                          const SizedBox(width: 8),
                          if (_isOnline)
                            AnimatedBuilder(
                              animation: _engine.hudNotifier,
                              builder: (context, _) {
                                final bool ok =
                                    _connStatus == WomboConnectionStatus.connected;
                                return Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _buildTopPill(
                                      icon: ok
                                          ? Icons.copy_rounded
                                          : Icons.wifi_tethering_rounded,
                                      label: ok
                                          ? 'SALA ${widget.roomCode!.toUpperCase()} (${_engine.slots.length}/5)'
                                          : (_connError ?? 'Conectando...'),
                                      borderColor: const Color(0xFFC89B3C),
                                      onTap: _copyRoomInvite,
                                    ),
                                    if (ok && _engine.isLocalHost) ...[
                                      const SizedBox(width: 6),
                                      _buildWildRiftIconChip(
                                        icon: _engine.isRoomLocked
                                            ? Icons.lock_rounded
                                            : Icons.lock_open_rounded,
                                        tooltip: _engine.isRoomLocked
                                            ? 'Sala cerrada (toca para abrir)'
                                            : 'Sala abierta (toca para cerrar)',
                                        onTap: _triggerToggleRoomLock,
                                      ),
                                    ],
                                  ],
                                );
                              },
                            )
                          else
                            AnimatedBuilder(
                              animation: _engine.hudNotifier,
                              builder: (context, _) => _buildLocalSquadSwitcher(),
                            ),
                        ],
                      ),

                      // Esquina superior derecha: Marcador compacto estilo Wild Rift (DAÑO / DPS / CC)
                      AnimatedBuilder(
                        animation: _engine.hudNotifier,
                        builder: (context, _) {
                          final dummy = _engine.dummy;
                          final bool hasLive = dummy.inCombat || dummy.totalDamage > 0;
                          final double shownDmg =
                              hasLive ? dummy.totalDamage : dummy.lastComboDamage;
                          final double shownDps =
                              hasLive ? dummy.currentDps : dummy.lastComboDps;
                          final double shownCc = hasLive
                              ? dummy.effectiveCcSeconds
                              : dummy.lastComboEffectiveCc;
                          final double shownOverlap = hasLive
                              ? dummy.overlappedCcSeconds
                              : dummy.lastComboOverlappedCc;

                          return InkWell(
                            onTap: () => setState(() => _showBreakdownModal = true),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF090D16).withValues(alpha: 0.78),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: const Color(0xFFC89B3C).withValues(alpha: 0.55),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildMetric(
                                    'DAÑO',
                                    '${shownDmg.round()}',
                                    const Color(0xFFF43F5E),
                                  ),
                                  _buildDivider(),
                                  _buildMetric(
                                    'DPS',
                                    '${shownDps.round()}/s',
                                    const Color(0xFFFACC15),
                                  ),
                                  _buildDivider(),
                                  _buildMetric(
                                    'CC REAL',
                                    '${shownCc.toStringAsFixed(2)}s',
                                    const Color(0xFF10B981),
                                  ),
                                  _buildDivider(),
                                  _buildMetric(
                                    'SOLAPADO',
                                    '${shownOverlap.toStringAsFixed(2)}s',
                                    shownOverlap > 0.25
                                        ? const Color(0xFFEF4444)
                                        : const Color(0xFF7DD3FC),
                                  ),
                                  const SizedBox(width: 6),
                                  const Icon(
                                    Icons.bar_chart_rounded,
                                    color: Color(0xFFC89B3C),
                                    size: 16,
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),

              // 4. BOTÓN DE PASIVA / ESTADO (Abajo-centro-izquierda, estilo botón Recall de Wild Rift)
              Positioned(
                left: 185,
                bottom: 20,
                child: SafeArea(
                  top: false,
                  child: AnimatedBuilder(
                    animation: _engine.hudNotifier,
                    builder: (context, _) {
                      final slot = _engine.activeSlot;
                      final passive = slot.champion.passive;
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF090D16).withValues(alpha: 0.80),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: const Color(0xFFC89B3C).withValues(alpha: 0.65),
                            width: 1.4,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFF0EA5E9).withValues(alpha: 0.22),
                                border: Border.all(
                                  color: const Color(0xFF38BDF8),
                                  width: 1.5,
                                ),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                'P',
                                style: GoogleFonts.outfit(
                                  color: const Color(0xFF7DD3FC),
                                  fontWeight: FontWeight.w900,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            const SizedBox(width: 7),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  passive.name,
                                  style: GoogleFonts.outfit(
                                    color: Colors.white,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  passive.kind == PassiveKind.threeHitBurst
                                      ? 'Cargas: ${slot.passiveStacks}/3'
                                      : 'Activaciones: ${slot.passiveProcs}',
                                  style: GoogleFonts.outfit(
                                    color: const Color(0xFFFACC15),
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),

              // 5. BOTONERA RADIAL ESTÁNDAR DE WILD RIFT (Esquina inferior derecha)
              Positioned(
                right: 10,
                bottom: 8,
                child: SafeArea(
                  top: false,
                  child: AnimatedBuilder(
                    animation: _engine.hudNotifier,
                    builder: (context, _) => _buildWildRiftControlCluster(),
                  ),
                ),
              ),

              // 6. MODAL DE DESGLOSE DE ESTADÍSTICAS DEL COMBO
              if (_showBreakdownModal) _buildBreakdownOverlay(),
            ],
          );
        },
      ),
    );
  }

  /// Clúster ergonómico exacto de Wild Rift:
  /// - Botón gigante de Ataque Básico (Espada) en la esquina inferior derecha.
  /// - Q, W, E, R formando un arco perfecto alrededor del botón de Espada.
  /// - Flash (amarillo) e Ignite (naranja) a la izquierda de Q.
  /// - 2 botones mini satélite (`0s CD` arriba-derecha y `Reiniciar` abajo-izquierda del AA).
  Widget _buildWildRiftControlCluster() {
    final slot = _engine.activeSlot;
    final abilities = slot.champion.abilities;

    const double clusterW = 310;
    const double clusterH = 232;

    // Centro del botón grande de Ataque Básico (Espada)
    const Offset aaCenter = Offset(clusterW - 50, clusterH - 50);
    const double arcRadius = 104.0;

    // Ángulos en grados (sistema pantalla: 180°=izquierda, 90°=arriba)
    Offset polarPos(double deg, double radius) {
      final double rad = deg * math.pi / 180.0;
      return Offset(
        aaCenter.dx + math.cos(rad) * radius,
        aaCenter.dy - math.sin(rad) * radius,
      );
    }

    final Offset qPos = polarPos(186, arcRadius);
    final Offset wPos = polarPos(152, arcRadius);
    final Offset ePos = polarPos(118, arcRadius);
    final Offset rPos = polarPos(84, arcRadius + 4);

    // Hechizos de Invocador (abajo a la izquierda de Q, como en la captura de Wild Rift)
    final Offset ignitePos = Offset(qPos.dx - 58, qPos.dy + 2);
    final Offset flashPos = Offset(ignitePos.dx - 54, qPos.dy + 2);

    // Mini satélites estilo torre/súbdito alrededor de la Espada
    final Offset zeroCdPos = polarPos(52, 62);
    final Offset resetPos = polarPos(214, 62);

    Widget placeCentered(Offset center, double size, Widget child) {
      return Positioned(
        left: center.dx - size / 2,
        top: center.dy - size / 2,
        width: size,
        height: size,
        child: child,
      );
    }

    return SizedBox(
      width: clusterW,
      height: clusterH,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 1. Hechizo: FLASH (Destello amarillo)
          placeCentered(
            flashPos,
            46,
            _buildWildRiftCircleButton(
              size: 46,
              cooldown: slot.flashCooldown,
              borderColor: const Color(0xFFFACC15),
              fillColor: const Color(0xFF2B220B),
              icon: Icons.flash_on_rounded,
              iconColor: const Color(0xFFFDE047),
              onTap: _triggerFlash,
            ),
          ),

          // 2. Hechizo: PRENDER (Ignite naranja/rojo)
          placeCentered(
            ignitePos,
            46,
            _buildWildRiftCircleButton(
              size: 46,
              cooldown: slot.igniteCooldown,
              borderColor: const Color(0xFFF97316),
              fillColor: const Color(0xFF2C120B),
              icon: Icons.local_fire_department_rounded,
              iconColor: const Color(0xFFFB923C),
              onTap: _triggerIgnite,
            ),
          ),

          // 3. Habilidad Q (abajo-izquierda del arco)
          placeCentered(
            qPos,
            54,
            _buildWildRiftAbilityButton(
              size: 54,
              abilityIdx: 0,
              def: abilities[0],
              cooldown: slot.abilityCooldowns[0],
              onTap: () => _triggerCast(0),
            ),
          ),

          // 4. Habilidad W (diagonal inferior)
          placeCentered(
            wPos,
            54,
            _buildWildRiftAbilityButton(
              size: 54,
              abilityIdx: 1,
              def: abilities[1],
              cooldown: slot.abilityCooldowns[1],
              onTap: () => _triggerCast(1),
            ),
          ),

          // 5. Habilidad E (diagonal superior)
          placeCentered(
            ePos,
            54,
            _buildWildRiftAbilityButton(
              size: 54,
              abilityIdx: 2,
              def: abilities[2],
              cooldown: slot.abilityCooldowns[2],
              onTap: () => _triggerCast(2),
            ),
          ),

          // 6. Habilidad R (Definitiva arriba del botón de Espada)
          placeCentered(
            rPos,
            60,
            _buildWildRiftAbilityButton(
              size: 60,
              abilityIdx: 3,
              def: abilities[3],
              cooldown: slot.abilityCooldowns[3],
              isUltimate: true,
              onTap: () => _triggerCast(3),
            ),
          ),

          // 7. Mini satélite superior: Toggle `0s CD` (en la posición del ícono de Torre)
          placeCentered(
            zeroCdPos,
            34,
            _buildWildRiftCircleButton(
              size: 34,
              cooldown: 0,
              borderColor: _engine.zeroCooldownMode
                  ? const Color(0xFF10B981)
                  : const Color(0xFFC89B3C),
              fillColor: _engine.zeroCooldownMode
                  ? const Color(0xFF064E3B)
                  : const Color(0xFF0F172A),
              icon: Icons.bolt_rounded,
              iconColor: _engine.zeroCooldownMode
                  ? const Color(0xFF34D399)
                  : const Color(0xFF7DD3FC),
              onTap: _triggerToggleZeroCd,
            ),
          ),

          // 8. Mini satélite inferior: Reiniciar Maniquí (en la posición del ícono de Súbdito)
          placeCentered(
            resetPos,
            34,
            _buildWildRiftCircleButton(
              size: 34,
              cooldown: 0,
              borderColor: const Color(0xFFC89B3C),
              fillColor: const Color(0xFF0F172A),
              icon: Icons.refresh_rounded,
              iconColor: const Color(0xFF7DD3FC),
              onTap: _triggerResetDummy,
            ),
          ),

          // 9. BOTÓN GIGANTE DE ATAQUE BÁSICO (Espada estilo Wild Rift)
          placeCentered(
            aaCenter,
            78,
            _buildBasicAttackSwordButton(
              size: 78,
              cooldown: slot.basicAttackCooldown,
              onTap: _triggerBasicAttack,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBasicAttackSwordButton({
    required double size,
    required double cooldown,
    required VoidCallback onTap,
  }) {
    final slot = _engine.activeSlot;
    final bool ready = cooldown <= 0 || _engine.zeroCooldownMode;
    final bool empowered =
        slot.empoweredAutoCharges > 0 && slot.empoweredAutoTimer > 0;
    final Color ring = empowered
        ? const Color(0xFFFACC15)
        : (ready ? const Color(0xFFC89B3C) : Colors.white24);

    return GestureDetector(
      onTapDown: (_) => onTap(),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: empowered
                ? const [Color(0xFF451A03), Color(0xFF090D16)]
                : const [Color(0xFF1E293B), Color(0xFF090D16)],
          ),
          border: Border.all(
            color: ring,
            width: empowered ? 3.6 : 3.0,
          ),
          boxShadow: [
            BoxShadow(
              color: (empowered
                      ? const Color(0xFFFACC15)
                      : const Color(0xFF38BDF8))
                  .withValues(alpha: empowered ? 0.50 : (ready ? 0.28 : 0.05)),
              blurRadius: empowered ? 18 : 14,
              spreadRadius: 1,
            ),
          ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              margin: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: (empowered
                          ? const Color(0xFFFDE047)
                          : const Color(0xFF7DD3FC))
                      .withValues(alpha: 0.55),
                  width: 1.4,
                ),
              ),
              alignment: Alignment.center,
              child: Transform.rotate(
                angle: -math.pi / 4,
                child: Icon(
                  Icons.colorize_rounded,
                  color: empowered
                      ? const Color(0xFFFDE047)
                      : (ready ? const Color(0xFF7DD3FC) : Colors.white30),
                  size: 36,
                ),
              ),
            ),
            if (empowered)
              Positioned(
                bottom: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFACC15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'x${slot.empoweredAutoCharges}',
                    style: GoogleFonts.outfit(
                      color: const Color(0xFF090D16),
                      fontWeight: FontWeight.w900,
                      fontSize: 10,
                      height: 1.1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildWildRiftAbilityButton({
    required double size,
    required int abilityIdx,
    required WomboAbilityDef def,
    required double cooldown,
    required VoidCallback onTap,
    bool isUltimate = false,
  }) {
    final slot = _engine.activeSlot;
    final bool hasRecast =
        slot.recastStages[abilityIdx] > 0 && slot.recastTimers[abilityIdx] > 0;
    final bool isReady = hasRecast || cooldown <= 0 || _engine.zeroCooldownMode;
    final String shownKey = slot.buttonLabelFor(abilityIdx, def.keyLabel);
    final Color ringColor = hasRecast
        ? const Color(0xFF00E5FF)
        : (isReady
            ? (isUltimate ? const Color(0xFFC89B3C) : def.primaryColor)
            : Colors.white24);

    return GestureDetector(
      onTapDown: (_) => onTap(),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              (hasRecast ? const Color(0xFF00E5FF) : def.primaryColor)
                  .withValues(alpha: isReady ? 0.32 : 0.08),
              const Color(0xFF090D16),
            ],
          ),
          border: Border.all(
            color: ringColor,
            width: hasRecast ? 3.2 : (isUltimate ? 3.0 : 2.3),
          ),
          boxShadow: isReady
              ? [
                  BoxShadow(
                    color: ringColor.withValues(alpha: hasRecast ? 0.55 : 0.35),
                    blurRadius: hasRecast ? 14 : 10,
                  ),
                ]
              : null,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (isReady)
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    shownKey,
                    style: GoogleFonts.outfit(
                      color: hasRecast ? const Color(0xFF7DD3FC) : Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: shownKey.length >= 4
                          ? 12.5
                          : (isUltimate ? 19 : 16.5),
                      height: 1.0,
                    ),
                  ),
                  if (hasRecast)
                    Text(
                      '${slot.recastTimers[abilityIdx].toStringAsFixed(1)}s',
                      style: GoogleFonts.outfit(
                        color: const Color(0xFFFACC15),
                        fontWeight: FontWeight.w800,
                        fontSize: 8.5,
                        height: 1.1,
                      ),
                    )
                  else if (def.ccType.isHardCc)
                    Text(
                      '${def.ccDuration}s',
                      style: GoogleFonts.outfit(
                        color: def.ccType.color,
                        fontWeight: FontWeight.w800,
                        fontSize: 9,
                        height: 1.1,
                      ),
                    ),
                ],
              )
            else
              Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black.withValues(alpha: 0.65),
                ),
                alignment: Alignment.center,
                child: Text(
                  cooldown.toStringAsFixed(1),
                  style: GoogleFonts.outfit(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 14,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildWildRiftCircleButton({
    required double size,
    required double cooldown,
    required Color borderColor,
    required Color fillColor,
    required IconData icon,
    required Color iconColor,
    required VoidCallback onTap,
  }) {
    final bool isReady = cooldown <= 0 || _engine.zeroCooldownMode;
    return GestureDetector(
      onTapDown: (_) => onTap(),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: fillColor.withValues(alpha: 0.92),
          border: Border.all(
            color: isReady ? borderColor : Colors.white24,
            width: 2.0,
          ),
        ),
        alignment: Alignment.center,
        child: isReady
            ? Icon(icon, color: iconColor, size: size * 0.52)
            : Text(
                cooldown.toStringAsFixed(0),
                style: GoogleFonts.outfit(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 13,
                ),
              ),
      ),
    );
  }

  Widget _buildLocalSquadSwitcher() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF090D16).withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFC89B3C).withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(_engine.slots.length, (index) {
          final slot = _engine.slots[index];
          final bool selected = index == _engine.activeSlotIndex;
          final bool ultReady =
              slot.ultimateCooldown <= 0 || _engine.zeroCooldownMode;

          return GestureDetector(
            onTap: () => _engine.selectSlot(index),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              margin: const EdgeInsets.symmetric(horizontal: 2.5),
              padding: const EdgeInsets.all(1.8),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? const Color(0xFF00E5FF)
                      : slot.champion.themeColor.withValues(alpha: 0.55),
                  width: selected ? 2.4 : 1.2,
                ),
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  ClipOval(
                    child: Image.asset(
                      slot.champion.assetPath,
                      width: selected ? 34 : 28,
                      height: selected ? 34 : 28,
                      cacheWidth: 96,
                      cacheHeight: 96,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        width: selected ? 34 : 28,
                        height: selected ? 34 : 28,
                        color: slot.champion.themeColor,
                      ),
                    ),
                  ),
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: ultReady
                            ? const Color(0xFF10B981)
                            : const Color(0xFF475569),
                        border: Border.all(
                          color: const Color(0xFF090D16),
                          width: 1.4,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildWildRiftIconChip({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF090D16).withValues(alpha: 0.78),
            border: Border.all(
              color: const Color(0xFFC89B3C).withValues(alpha: 0.6),
            ),
          ),
          alignment: Alignment.center,
          child: Icon(icon, color: const Color(0xFFFACC15), size: 15),
        ),
      ),
    );
  }

  Widget _buildTopPill({
    required IconData icon,
    required String label,
    required Color borderColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF090D16).withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: borderColor.withValues(alpha: 0.65)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: borderColor, size: 14),
            const SizedBox(width: 5),
            Text(
              label,
              style: GoogleFonts.outfit(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 11.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDivider() {
    return Container(
      width: 1,
      height: 20,
      margin: const EdgeInsets.symmetric(horizontal: 8),
      color: Colors.white12,
    );
  }

  Widget _buildMetric(String label, String value, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.outfit(
            color: Colors.white54,
            fontSize: 8,
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(
          value,
          style: GoogleFonts.outfit(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w900,
          ),
        ),
      ],
    );
  }

  Widget _buildBreakdownOverlay() {
    final dummy = _engine.dummy;
    return Container(
      color: Colors.black.withValues(alpha: 0.72),
      alignment: Alignment.center,
      child: Container(
        width: 460,
        margin: const EdgeInsets.all(14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFC89B3C).withValues(alpha: 0.55)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'ESTADÍSTICAS DEL COMBO',
                  style: GoogleFonts.outfit(
                    color: const Color(0xFFFACC15),
                    fontWeight: FontWeight.w900,
                    fontSize: 15,
                  ),
                ),
                IconButton(
                  onPressed: () => setState(() => _showBreakdownModal = false),
                  icon: const Icon(Icons.close_rounded, color: Colors.white70),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Eficiencia de encadenamiento de CC: ${dummy.ccEfficiencyPercent}%',
              style: GoogleFonts.inter(color: Colors.white70, fontSize: 12),
            ),
            const SizedBox(height: 10),
            ..._engine.slots.map((slot) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    ClipOval(
                      child: Image.asset(
                        slot.champion.assetPath,
                        width: 28,
                        height: 28,
                        cacheWidth: 64,
                        cacheHeight: 64,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _isOnline
                            ? '${slot.playerName} (${slot.champion.name})'
                            : slot.champion.name,
                        style: GoogleFonts.outfit(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    Text(
                      '${slot.totalDamageDealt.round()} DMG',
                      style: GoogleFonts.outfit(
                        color: const Color(0xFFF43F5E),
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${slot.totalCcApplied.toStringAsFixed(1)}s CC',
                      style: GoogleFonts.outfit(
                        color: const Color(0xFF10B981),
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${slot.passiveProcs}P',
                      style: GoogleFonts.outfit(
                        color: const Color(0xFF00E5FF),
                        fontWeight: FontWeight.w800,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

/// Joystick estilo Wild Rift: anillo fino translúcido siempre visible en reposo
/// en la esquina inferior izquierda y flotante al arrastrar el pulgar.
class _WildRiftJoystickPainter extends CustomPainter {
  final Offset? origin;
  final Offset knob;
  final double maxRadius;

  _WildRiftJoystickPainter({
    required this.origin,
    required this.knob,
    required this.maxRadius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bool active = origin != null;
    final Offset baseCenter =
        origin ?? Offset(88, math.max(96, size.height - 86));
    final Offset thumbCenter = active ? knob : baseCenter;

    // Anillo exterior fino estilo Wild Rift
    canvas.drawCircle(
      baseCenter,
      maxRadius,
      Paint()
        ..color = Colors.white.withValues(alpha: active ? 0.08 : 0.03)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      baseCenter,
      maxRadius,
      Paint()
        ..color = const Color(0xFFE2E8F0).withValues(alpha: active ? 0.48 : 0.25)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    // 4 marcas cardinales sutiles
    final Paint tickPaint = Paint()
      ..color = const Color(0xFFC89B3C).withValues(alpha: active ? 0.65 : 0.35)
      ..strokeWidth = 1.6;
    for (int i = 0; i < 4; i++) {
      final double a = i * math.pi / 2;
      final Offset p1 = baseCenter + Offset(math.cos(a), math.sin(a)) * (maxRadius - 5);
      final Offset p2 = baseCenter + Offset(math.cos(a), math.sin(a)) * (maxRadius + 2);
      canvas.drawLine(p1, p2, tickPaint);
    }

    // Pulgar oscuro con borde dorado fino (como en la captura de Wild Rift)
    canvas.drawCircle(
      thumbCenter,
      19,
      Paint()..color = const Color(0xFF090D16).withValues(alpha: active ? 0.88 : 0.65),
    );
    canvas.drawCircle(
      thumbCenter,
      19,
      Paint()
        ..color = active
            ? const Color(0xFF00E5FF)
            : const Color(0xFFC89B3C).withValues(alpha: 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant _WildRiftJoystickPainter oldDelegate) =>
      oldDelegate.origin != origin || oldDelegate.knob != knob;
}
