import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../engine/wombo_arena_engine.dart';
import '../models/wombo_models.dart';

/// Renderizador 2D a 60 FPS para la Arena de Pruebas Wombo Combo.
/// Dibuja 9 estilos visuales vectoriales fieles a las habilidades de Wild Rift
/// (tornados, ganchos con cadena, tajos de espada, olas crecientes, lluvia de balas,
/// pilares de fuego, ondas de choque y rayos láser).
class WomboArenaPainter extends CustomPainter {
  final WomboArenaEngine engine;
  final Map<String, ui.Image> championImages;

  WomboArenaPainter({
    required this.engine,
    required this.championImages,
  }) : super(repaint: engine);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 10 || size.height <= 10) return;

    final double longerSide = math.max(size.width, size.height);
    final double scale = longerSide / 1950.0;
    final Offset screenCenter = Offset(size.width / 2, size.height / 2);

    final Offset cameraFocus = engine.activeSlot.position * 0.35;
    final Offset cameraOffset = screenCenter - (cameraFocus * scale);

    canvas.save();
    canvas.translate(cameraOffset.dx, cameraOffset.dy);
    canvas.scale(scale, scale);

    _drawArenaFloor(canvas);
    _drawArenaProps(canvas);
    _drawActiveAbilities(canvas);
    _drawPracticeDummy(canvas);
    _drawSquadSlots(canvas);
    _drawFloatingTexts(canvas);

    canvas.restore();
  }

  void _drawArenaFloor(Canvas canvas) {
    const Rect arenaRect = Rect.fromLTWH(
      -WomboArenaEngine.worldWidth / 2,
      -WomboArenaEngine.worldHeight / 2,
      WomboArenaEngine.worldWidth,
      WomboArenaEngine.worldHeight,
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(arenaRect, const Radius.circular(36)),
      Paint()..color = const Color(0xFF0E1726),
    );

    final Paint gridPaint = Paint()
      ..color = const Color(0xFF1E293B).withValues(alpha: 0.70)
      ..strokeWidth = 2.0;

    for (double x = -WomboArenaEngine.worldWidth / 2;
        x <= WomboArenaEngine.worldWidth / 2;
        x += 200) {
      canvas.drawLine(
        Offset(x, -WomboArenaEngine.worldHeight / 2),
        Offset(x, WomboArenaEngine.worldHeight / 2),
        gridPaint,
      );
    }
    for (double y = -WomboArenaEngine.worldHeight / 2;
        y <= WomboArenaEngine.worldHeight / 2;
        y += 200) {
      canvas.drawLine(
        Offset(-WomboArenaEngine.worldWidth / 2, y),
        Offset(WomboArenaEngine.worldWidth / 2, y),
        gridPaint,
      );
    }

    for (final double r in [220.0, 440.0]) {
      canvas.drawCircle(
        Offset.zero,
        r,
        Paint()
          ..color = const Color(0xFF00E5FF).withValues(alpha: 0.10)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.0,
      );
    }

    canvas.drawRRect(
      RRect.fromRectAndRadius(arenaRect, const Radius.circular(36)),
      Paint()
        ..color = const Color(0xFF00E5FF).withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.5,
    );
  }

  void _drawPracticeDummy(Canvas canvas) {
    final PracticeDummyState dummy = engine.dummy;
    final bool isKnockedUp =
        dummy.activeCcType == CcType.knockup && dummy.activeCcRemaining > 0;
    final double airLift = isKnockedUp
        ? math.sin((dummy.activeCcRemaining /
                    math.max(0.1, dummy.activeCcMaxDuration)) *
                math.pi) *
            24.0
        : 0.0;

    final Offset basePos = dummy.position;
    final Offset drawPos = basePos + Offset(0, -airLift);
    const double r = PracticeDummyState.hitboxRadius;

    canvas.drawOval(
      Rect.fromCenter(
        center: basePos + const Offset(0, 12),
        width: r * 1.9,
        height: r * 0.9,
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.45),
    );

    final Color ringColor = dummy.activeCcRemaining > 0
        ? dummy.activeCcType.color
        : (dummy.hitFlashTimer > 0
            ? const Color(0xFFEF4444)
            : const Color(0xFFC89B3C));

    canvas.drawCircle(
      drawPos,
      r + 8,
      Paint()
        ..color = ringColor.withValues(alpha: 0.22)
        ..style = PaintingStyle.fill,
    );

    canvas.drawCircle(drawPos, r, Paint()..color = const Color(0xFF1E293B));
    canvas.drawCircle(
      drawPos,
      r * 0.65,
      Paint()
        ..color = ringColor.withValues(alpha: 0.32)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.0,
    );
    canvas.drawCircle(drawPos, r * 0.25, Paint()..color = ringColor);
    canvas.drawCircle(
      drawPos,
      r,
      Paint()
        ..color = ringColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5,
    );

    const double barWidth = 148.0;
    const double barHeight = 14.0;
    final Offset barTopLeft = drawPos + const Offset(-barWidth / 2, -r - 30);

    if (dummy.activeCcRemaining > 0 && dummy.activeCcMaxDuration > 0) {
      final double ccRatio =
          (dummy.activeCcRemaining / dummy.activeCcMaxDuration).clamp(0.0, 1.0);
      _drawLabel(
        canvas,
        Offset(drawPos.dx, barTopLeft.dy - 14),
        '${dummy.activeCcType.displayName} (${dummy.activeCcRemaining.toStringAsFixed(1)}s)',
        color: dummy.activeCcType.color,
        fontSize: 15,
      );

      final RRect bg = RRect.fromRectAndRadius(
        Rect.fromLTWH(barTopLeft.dx, barTopLeft.dy, barWidth, barHeight),
        const Radius.circular(5),
      );
      canvas.drawRRect(bg, Paint()..color = const Color(0xFF090D16));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
              barTopLeft.dx, barTopLeft.dy, barWidth * ccRatio, barHeight),
          const Radius.circular(5),
        ),
        Paint()..color = dummy.activeCcType.color,
      );
      canvas.drawRRect(
        bg,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    } else {
      _drawLabel(
        canvas,
        Offset(drawPos.dx, barTopLeft.dy - 6),
        'MANIQUÍ DE PRÁCTICA',
        color: const Color(0xFFC89B3C),
        fontSize: 14,
      );
    }

    // Indicadores visuales de Marcas Cooperativas y de Campeón sobre el Maniquí
    if (dummy.isBrittle) {
      canvas.drawCircle(
        drawPos,
        r + 14,
        Paint()
          ..color = const Color(0xFFFB923C).withValues(alpha: 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5,
      );
      _drawLabel(
        canvas,
        drawPos + const Offset(0, r + 20),
        '⚒ QUEBRADIZO (+30% CC)',
        color: const Color(0xFFFB923C),
        fontSize: 12.5,
      );
    } else if (dummy.braumStacks > 0) {
      for (int k = 0; k < 4; k++) {
        final bool filled = k < dummy.braumStacks;
        final Offset pipPos = drawPos + Offset((k - 1.5) * 18.0, r + 20);
        canvas.drawCircle(
          pipPos,
          5.5,
          Paint()
            ..color = filled ? const Color(0xFF38BDF8) : Colors.white24
            ..style = PaintingStyle.fill,
        );
      }
    } else if (dummy.dariusStacks > 0) {
      for (int k = 0; k < dummy.dariusStacks; k++) {
        final Offset pipPos =
            drawPos + Offset((k - (dummy.dariusStacks - 1) / 2.0) * 15.0, r + 20);
        canvas.drawCircle(
          pipPos,
          5.0,
          Paint()..color = const Color(0xFFEF4444),
        );
      }
    }

    if (dummy.brandAblazeTimer > 0) {
      canvas.drawCircle(
        drawPos,
        r + 11,
        Paint()
          ..color = const Color(0xFFEF4444).withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.0,
      );
    }
    if (dummy.dianaMoonlightTimer > 0 || dummy.luxIlluminationTimer > 0) {
      canvas.drawCircle(
        drawPos + const Offset(0, -r - 48),
        9.0,
        Paint()..color = const Color(0xFFFDE047).withValues(alpha: 0.85),
      );
    }
    if (dummy.ezrealFluxTimer > 0) {
      canvas.drawCircle(
        drawPos,
        r + 16,
        Paint()
          ..color = const Color(0xFFFDE047).withValues(alpha: 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2,
      );
    }
  }

  /// Renderiza a 60 FPS todos los objetos físicos desplegados en la Arena (`ArenaProp`).
  void _drawArenaProps(Canvas canvas) {
    for (final ArenaProp p in engine.props) {
      switch (p.kind) {
        case ArenaPropKind.ornnPillar:
          // Pilar Volcánico de Ornn Q (obelisco de roca y magma)
          canvas.drawCircle(
            p.position,
            p.radius,
            Paint()..color = const Color(0xFF7C2D12).withValues(alpha: 0.55),
          );
          final Path rock = Path()
            ..moveTo(p.position.dx, p.position.dy - 46)
            ..lineTo(p.position.dx + 36, p.position.dy - 8)
            ..lineTo(p.position.dx + 26, p.position.dy + 34)
            ..lineTo(p.position.dx - 28, p.position.dy + 34)
            ..lineTo(p.position.dx - 38, p.position.dy - 10)
            ..close();
          canvas.drawPath(rock, Paint()..color = const Color(0xFF431407));
          canvas.drawPath(
            rock,
            Paint()
              ..color = const Color(0xFFFB923C)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 4.2,
          );
          _drawLabel(
            canvas,
            p.position + const Offset(0, -56),
            'PILAR Q',
            color: const Color(0xFFFB923C),
            fontSize: 11.5,
          );
          break;

        case ArenaPropKind.ornnRam:
          // Carnero Elemental de Ornn R1 / R2
          final double a = math.atan2(p.direction.dy, p.direction.dx);
          canvas.save();
          canvas.translate(p.position.dx, p.position.dy);
          canvas.rotate(a);
          canvas.drawCircle(
            Offset.zero,
            p.radius * 0.72,
            Paint()
              ..color = (p.triggered
                      ? const Color(0xFFFACC15)
                      : const Color(0xFFEF4444))
                  .withValues(alpha: 0.30),
          );
          final Path horns = Path()
            ..moveTo(46, 0)
            ..lineTo(-18, -48)
            ..lineTo(-34, -22)
            ..lineTo(-10, 0)
            ..lineTo(-34, 22)
            ..lineTo(-18, 48)
            ..close();
          canvas.drawPath(
            horns,
            Paint()
              ..color = p.triggered
                  ? const Color(0xFFFB923C)
                  : const Color(0xFFDC2626),
          );
          canvas.drawPath(
            horns,
            Paint()
              ..color = Colors.white
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.2,
          );
          canvas.restore();
          break;

        case ArenaPropKind.oriannaBall:
          final owner = engine.findSlotById(p.ownerSlotId);
          if (owner != null) {
            canvas.drawLine(
              owner.position,
              p.position,
              Paint()
                ..color = const Color(0xFFD8B4FE).withValues(alpha: 0.28)
                ..strokeWidth = 2.4,
            );
          }
          canvas.drawCircle(
            p.position,
            26,
            Paint()..color = const Color(0xFF9333EA),
          );
          canvas.drawCircle(
            p.position,
            12,
            Paint()..color = const Color(0xFFF0ABFC),
          );
          canvas.drawCircle(
            p.position,
            28,
            Paint()
              ..color = Colors.white
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.8,
          );
          break;

        case ArenaPropKind.xayahFeather:
          final owner = engine.findSlotById(p.ownerSlotId);
          final Offset dir = owner != null
              ? engine.normalizeVec(owner.position - p.position)
              : const Offset(-1, 0);
          final double ang = math.atan2(dir.dy, dir.dx);
          canvas.save();
          canvas.translate(p.position.dx, p.position.dy);
          canvas.rotate(ang);
          final Path feather = Path()
            ..moveTo(22, 0)
            ..lineTo(-14, -9)
            ..lineTo(-22, 0)
            ..lineTo(-14, 9)
            ..close();
          canvas.drawPath(feather, Paint()..color = const Color(0xFFF43F5E));
          canvas.drawPath(
            feather,
            Paint()
              ..color = Colors.white
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.8,
          );
          canvas.restore();
          break;

        case ArenaPropKind.katarinaDagger:
          canvas.drawCircle(
            p.position,
            82,
            Paint()
              ..color = const Color(0xFFF43F5E).withValues(alpha: 0.32)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.0,
          );
          canvas.drawCircle(
            p.position,
            16,
            Paint()..color = const Color(0xFFE11D48),
          );
          _drawLabel(
            canvas,
            p.position,
            '✦',
            color: Colors.white,
            fontSize: 18,
          );
          break;

        case ArenaPropKind.jarvanBanner:
          canvas.drawCircle(
            p.position,
            70,
            Paint()
              ..color = const Color(0xFFFACC15).withValues(alpha: 0.25)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.5,
          );
          canvas.drawLine(
            p.position + const Offset(0, 22),
            p.position + const Offset(0, -38),
            Paint()
              ..color = const Color(0xFFFDE047)
              ..strokeWidth = 5.0,
          );
          final Path flag = Path()
            ..moveTo(p.position.dx, p.position.dy - 38)
            ..lineTo(p.position.dx + 28, p.position.dy - 26)
            ..lineTo(p.position.dx, p.position.dy - 14)
            ..close();
          canvas.drawPath(flag, Paint()..color = const Color(0xFFDC2626));
          break;

        case ArenaPropKind.jarvanCrater:
        case ArenaPropKind.veigarCage:
          final Color c = p.kind == ArenaPropKind.veigarCage
              ? const Color(0xFF6366F1)
              : const Color(0xFFD97706);
          canvas.drawCircle(
            p.position,
            p.radius,
            Paint()
              ..color = c.withValues(alpha: 0.82)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 11.0,
          );
          canvas.drawCircle(
            p.position,
            p.radius,
            Paint()
              ..color = Colors.white.withValues(alpha: 0.55)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.4,
          );
          break;

        case ArenaPropKind.syndraSphere:
          canvas.drawCircle(
            p.position,
            24,
            Paint()..color = const Color(0xFF581C87),
          );
          canvas.drawCircle(
            p.position,
            24,
            Paint()
              ..color = const Color(0xFFD8B4FE)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.0,
          );
          break;

        case ArenaPropKind.ekkoClone:
        case ArenaPropKind.yoneAnchor:
        case ArenaPropKind.wukongClone:
          canvas.drawCircle(
            p.position,
            34,
            Paint()..color = p.color.withValues(alpha: 0.25),
          );
          canvas.drawCircle(
            p.position,
            34,
            Paint()
              ..color = p.color.withValues(alpha: 0.80)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.8,
          );
          break;

        case ArenaPropKind.ekkoSphere:
        case ArenaPropKind.luxSingularity:
        case ArenaPropKind.gragasBarrel:
        case ArenaPropKind.ziggsSatchel:
        case ArenaPropKind.lissandraClaw:
          canvas.drawCircle(
            p.position,
            p.radius,
            Paint()..color = p.color.withValues(alpha: 0.16),
          );
          canvas.drawCircle(
            p.position,
            p.radius,
            Paint()
              ..color = p.color.withValues(alpha: 0.78)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.2,
          );
          canvas.drawCircle(
            p.position,
            18,
            Paint()..color = p.color,
          );
          break;
      }
    }
  }

  void _drawSquadSlots(Canvas canvas) {
    for (int i = 0; i < engine.slots.length; i++) {
      final ArenaPlayerSlot slot = engine.slots[i];
      final bool isActive = i == engine.activeSlotIndex;
      const double r = WomboArenaEngine.playerHitboxRadius;

      if (slot.flashVfxTimer > 0 && slot.lastFlashOrigin != null) {
        final double alpha = (slot.flashVfxTimer / 0.40).clamp(0.0, 1.0);
        canvas.drawCircle(
          slot.lastFlashOrigin!,
          r * (1.4 - alpha * 0.3),
          Paint()
            ..color = const Color(0xFFFDE047).withValues(alpha: alpha * 0.65)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5.0,
        );
      }

      // Anillo de rango real de ataque básico (Melee ~175u vs Ranged ~540u)
      if (isActive) {
        canvas.drawCircle(
          slot.position,
          slot.champion.attackRange,
          Paint()
            ..color = (slot.champion.isMelee
                    ? const Color(0xFFF59E0B)
                    : const Color(0xFF38BDF8))
                .withValues(alpha: 0.20)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4,
        );
      }

      if (slot.empoweredTimer > 0) {
        canvas.drawCircle(
          slot.position,
          r + 12,
          Paint()
            ..color = const Color(0xFFFACC15).withValues(alpha: 0.35)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.5,
        );
      }

      final ui.Image? img = championImages[slot.champion.id];
      final Rect avatarRect = Rect.fromCircle(center: slot.position, radius: r * 0.9);
      canvas.save();
      canvas.clipPath(Path()..addOval(avatarRect));
      if (img != null) {
        paintImage(
          canvas: canvas,
          rect: avatarRect,
          image: img,
          fit: BoxFit.cover,
        );
      } else {
        canvas.drawCircle(
          slot.position,
          r * 0.9,
          Paint()..color = slot.champion.themeColor.withValues(alpha: 0.35),
        );
      }
      canvas.restore();

      canvas.drawCircle(
        slot.position,
        r,
        Paint()
          ..color = isActive ? const Color(0xFF00E5FF) : slot.champion.themeColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = isActive ? 5.0 : 3.0,
      );

      final String slotLabel = engine.isOnlineRoom
          ? (isActive
              ? '★ ${slot.playerName} (${slot.champion.name})'
              : '${slot.playerName} (${slot.champion.name})')
          : (isActive
              ? '★ ${slot.champion.name}'
              : '${i + 1}. ${slot.champion.name}');

      _drawLabel(
        canvas,
        slot.position + const Offset(0, -r - 16),
        slotLabel,
        color: isActive ? const Color(0xFF00E5FF) : Colors.white70,
        fontSize: isActive ? 15.5 : 13.5,
      );
    }
  }

  /// Dibuja cada habilidad usando su `resolvedVisualStyle` fiel a Wild Rift.
  void _drawActiveAbilities(Canvas canvas) {
    for (final ActiveCastAbility cast in engine.activeAbilities) {
      final WomboAbilityDef def = cast.ability;
      final AbilityVisualStyle style = def.resolvedVisualStyle;

      if (def.physicsKind == AbilityPhysicsKind.meleeSlash) {
        _drawMeleeSwordSlash(canvas, cast);
        continue;
      }

      if (def.physicsKind == AbilityPhysicsKind.sweetspotAttack) {
        _drawSweetspotGeometry(canvas, cast);
        continue;
      }

      if (def.physicsKind == AbilityPhysicsKind.boomerangProjectile) {
        _drawBoomerangOrb(canvas, cast);
        continue;
      }

      if (def.physicsKind == AbilityPhysicsKind.mobileSpinAura) {
        _drawSpinningAura(canvas, cast);
        continue;
      }

      if (def.physicsKind == AbilityPhysicsKind.selfBuff) {
        final double pulse =
            (1.0 - (cast.activeElapsed / math.max(0.1, def.lingerDuration)))
                .clamp(0.0, 1.0);
        canvas.drawCircle(
          cast.origin,
          def.radius * (1.0 - pulse * 0.35),
          Paint()
            ..color = def.primaryColor.withValues(alpha: 0.25 * pulse)
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          cast.origin,
          def.radius,
          Paint()
            ..color = def.primaryColor.withValues(alpha: 0.78 * pulse)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4.0,
        );
        continue;
      }

      switch (style) {
        case AbilityVisualStyle.tornado:
          _drawTornado(canvas, cast);
          break;
        case AbilityVisualStyle.hookChain:
          _drawHookChain(canvas, cast);
          break;
        case AbilityVisualStyle.crescentWave:
          _drawCrescentWave(canvas, cast);
          break;
        case AbilityVisualStyle.bulletBarrage:
          _drawBulletBarrage(canvas, cast);
          break;
        case AbilityVisualStyle.flamePillar:
          _drawFlamePillar(canvas, cast);
          break;
        case AbilityVisualStyle.swordSlash:
          _drawSwordAbility(canvas, cast);
          break;
        case AbilityVisualStyle.shockwaveRing:
          _drawShockwaveRing(canvas, cast);
          break;
        case AbilityVisualStyle.laserBeam:
          _drawLaserBeam(canvas, cast);
          break;
        case AbilityVisualStyle.standard:
          _drawStandardAbility(canvas, cast);
          break;
      }
    }
  }

  /// Tajo afilado de espada cuerpo a cuerpo (Melee Basic Attack).
  void _drawMeleeSwordSlash(Canvas canvas, ActiveCastAbility cast) {
    final WomboAbilityDef def = cast.ability;
    final double p =
        (cast.activeElapsed / math.max(0.08, def.lingerDuration)).clamp(0.0, 1.0);
    final double alpha = (1.0 - p).clamp(0.0, 1.0);
    final double baseAngle = math.atan2(cast.direction.dy, cast.direction.dx);
    final double halfSweep = def.coneAngleRad / 2.0;

    final Rect arcRect = Rect.fromCircle(center: cast.origin, radius: def.radius * 0.88);
    canvas.drawArc(
      arcRect,
      baseAngle - halfSweep,
      def.coneAngleRad * (0.4 + 0.6 * p),
      false,
      Paint()
        ..color = def.primaryColor.withValues(alpha: 0.85 * alpha)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 18.0 * alpha + 4.0,
    );
    canvas.drawArc(
      Rect.fromCircle(center: cast.origin, radius: def.radius * 0.94),
      baseAngle - halfSweep * 0.85,
      def.coneAngleRad * 0.85 * (0.4 + 0.6 * p),
      false,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.92 * alpha)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 6.0 * alpha,
    );
  }

  /// Espiral giratoria de viento (Yasuo Q3, Yone Q3).
  void _drawTornado(Canvas canvas, ActiveCastAbility cast) {
    if (cast.isCasting) return;
    final WomboAbilityDef def = cast.ability;
    final double spin = cast.activeElapsed * 14.0;
    final Offset pos = cast.currentPos;

    canvas.save();
    canvas.translate(pos.dx, pos.dy);
    canvas.rotate(spin);
    for (int i = 0; i < 3; i++) {
      final double r = def.radius * (0.45 + i * 0.28);
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: r),
        i * 2.0,
        math.pi * 1.35,
        false,
        Paint()
          ..color = (i == 2 ? Colors.white : def.primaryColor)
              .withValues(alpha: 0.85 - i * 0.15)
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 6.5 - i * 1.2,
      );
    }
    canvas.restore();
  }

  /// Gancho metálico con cadena desde el lanzador (Thresh Q, Blitz Q, Nautilus Q, Amumu Q, Leona E).
  void _drawHookChain(Canvas canvas, ActiveCastAbility cast) {
    final WomboAbilityDef def = cast.ability;
    final Offset head = cast.isCasting ? cast.origin : cast.currentPos;

    // Cadena conectando origen y cabeza del gancho
    canvas.drawLine(
      cast.origin,
      head,
      Paint()
        ..color = def.primaryColor.withValues(alpha: 0.82)
        ..strokeWidth = 7.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      cast.origin,
      head,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.55)
        ..strokeWidth = 2.5,
    );

    // Cabeza de gancho / garra orientada en dirección del disparo
    final double angle = math.atan2(cast.direction.dy, cast.direction.dx);
    canvas.save();
    canvas.translate(head.dx, head.dy);
    canvas.rotate(angle);
    final Path claw = Path()
      ..moveTo(22, 0)
      ..lineTo(-14, -20)
      ..lineTo(-6, 0)
      ..lineTo(-14, 20)
      ..close();
    canvas.drawPath(claw, Paint()..color = def.primaryColor);
    canvas.drawPath(
      claw,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6,
    );
    canvas.restore();
  }

  /// Media luna / ola expansiva (Ezreal R, Seraphine R, Nami R, Ornn R, Diana Q).
  void _drawCrescentWave(Canvas canvas, ActiveCastAbility cast) {
    final WomboAbilityDef def = cast.ability;
    if (cast.isCasting) {
      canvas.drawLine(
        cast.origin,
        cast.target,
        Paint()
          ..color = def.primaryColor.withValues(alpha: 0.25)
          ..strokeWidth = def.radius * 0.7,
      );
      return;
    }

    final double angle = math.atan2(cast.direction.dy, cast.direction.dx);
    canvas.save();
    canvas.translate(cast.currentPos.dx, cast.currentPos.dy);
    canvas.rotate(angle);
    final Path crescent = Path()
      ..addArc(
        Rect.fromCircle(center: Offset.zero, radius: def.radius),
        -math.pi / 2,
        math.pi,
      )
      ..arcTo(
        Rect.fromCircle(
          center: Offset(-def.radius * 0.34, 0),
          radius: def.radius * 0.84,
        ),
        math.pi / 2,
        -math.pi,
        false,
      )
      ..close();
    canvas.drawPath(crescent, Paint()..color = def.primaryColor.withValues(alpha: 0.85));
    canvas.drawPath(
      crescent,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5,
    );
    canvas.restore();
  }

  /// Ráfaga de balas / flechas trazadoras en cono (Miss Fortune R, Ashe W, Jhin R, Xayah R).
  void _drawBulletBarrage(Canvas canvas, ActiveCastAbility cast) {
    final WomboAbilityDef def = cast.ability;
    final double baseAngle = math.atan2(cast.direction.dy, cast.direction.dx);
    final double half = def.coneAngleRad / 2.0;
    final Rect coneRect = Rect.fromCircle(center: cast.origin, radius: def.range);

    final Path conePath = Path()
      ..moveTo(cast.origin.dx, cast.origin.dy)
      ..arcTo(coneRect, baseAngle - half, def.coneAngleRad, false)
      ..close();

    canvas.drawPath(
      conePath,
      Paint()..color = def.primaryColor.withValues(alpha: 0.16),
    );
    canvas.drawPath(
      conePath,
      Paint()
        ..color = def.primaryColor.withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0,
    );

    // Balas trazadoras animadas viajando dentro del cono
    const int rays = 7;
    final double phase = (cast.activeElapsed * 6.5) % 1.0;
    for (int i = 0; i < rays; i++) {
      final double frac = i / (rays - 1);
      final double a = baseAngle - half * 0.88 + frac * (def.coneAngleRad * 0.88);
      final Offset dir = Offset(math.cos(a), math.sin(a));
      final double startDist = ((phase + (i % 3) * 0.33) % 1.0) * (def.range * 0.82);
      final Offset p1 = cast.origin + dir * startDist;
      final Offset p2 = cast.origin + dir * math.min(def.range, startDist + 95);
      canvas.drawLine(
        p1,
        p2,
        Paint()
          ..color = const Color(0xFFFDE047)
          ..strokeWidth = 4.5
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  /// Pilar / Explosión ígnea con anillo de brasas (Brand W, Ziggs R, Leona R, Ignite, Rumble).
  void _drawFlamePillar(Canvas canvas, ActiveCastAbility cast) {
    final WomboAbilityDef def = cast.ability;
    if (def.physicsKind == AbilityPhysicsKind.coneChannel) {
      _drawBulletBarrage(canvas, cast);
      return;
    }
    if (def.physicsKind == AbilityPhysicsKind.laserBeam) {
      _drawLaserBeam(canvas, cast);
      return;
    }

    final Offset center = def.physicsKind == AbilityPhysicsKind.linearProjectile
        ? cast.currentPos
        : cast.target;
    final double p = cast.castProgress;

    if (def.outerRadius > 0) {
      canvas.drawCircle(
        center,
        def.outerRadius,
        Paint()..color = const Color(0xFFF97316).withValues(alpha: 0.14),
      );
      canvas.drawCircle(
        center,
        def.outerRadius,
        Paint()
          ..color = const Color(0xFFF97316).withValues(alpha: 0.78)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5,
      );
    }

    canvas.drawCircle(
      center,
      def.radius * p,
      Paint()..color = const Color(0xFFEF4444).withValues(alpha: 0.25 + 0.30 * p),
    );
    canvas.drawCircle(
      center,
      def.radius * 0.55 * p,
      Paint()..color = const Color(0xFFFDE047).withValues(alpha: 0.45 * p),
    );
    canvas.drawCircle(
      center,
      def.radius,
      Paint()
        ..color = cast.hasImpacted ? Colors.white : const Color(0xFFF97316)
        ..style = PaintingStyle.stroke
        ..strokeWidth = cast.hasImpacted ? 8.0 : 4.2,
    );
  }

  /// Habilidades de espada giratoria o barrido (Darius Q, Garen E, Yasuo R, Yone R, Katarina R, Sett W).
  void _drawSwordAbility(Canvas canvas, ActiveCastAbility cast) {
    final WomboAbilityDef def = cast.ability;
    final Offset center = def.physicsKind == AbilityPhysicsKind.dashImpact
        ? cast.target
        : (def.physicsKind == AbilityPhysicsKind.coneChannel ? cast.origin : cast.target);

    if (def.physicsKind == AbilityPhysicsKind.coneChannel) {
      _drawMeleeSwordSlash(canvas, cast);
      return;
    }

    final double spin = cast.elapsed * 16.0;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(spin);
    canvas.drawCircle(
      Offset.zero,
      def.radius,
      Paint()..color = def.primaryColor.withValues(alpha: 0.16),
    );
    for (int i = 0; i < 2; i++) {
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: def.radius * 0.92),
        i * math.pi,
        math.pi * 0.72,
        false,
        Paint()
          ..color = i == 0 ? def.primaryColor : Colors.white
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 9.0,
      );
    }
    canvas.restore();
  }

  /// Ondas de choque concéntricas (Malphite R, Orianna R, Amumu R, Morgana R, Kennen R, Veigar E).
  void _drawShockwaveRing(Canvas canvas, ActiveCastAbility cast) {
    final WomboAbilityDef def = cast.ability;
    final Offset center = cast.target;
    final double p = cast.isCasting
        ? cast.castProgress
        : (1.0 - (cast.activeElapsed / math.max(0.2, def.lingerDuration + 0.15)))
            .clamp(0.0, 1.0);

    if (def.physicsKind == AbilityPhysicsKind.dashImpact) {
      canvas.drawLine(
        cast.origin,
        cast.target,
        Paint()
          ..color = def.primaryColor.withValues(alpha: 0.35)
          ..strokeWidth = 10.0,
      );
    }

    canvas.drawCircle(
      center,
      def.radius,
      Paint()..color = def.primaryColor.withValues(alpha: 0.18),
    );
    canvas.drawCircle(
      center,
      def.radius * (0.4 + 0.6 * p),
      Paint()
        ..color = def.primaryColor.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6.0,
    );
    canvas.drawCircle(
      center,
      def.radius,
      Paint()
        ..color = cast.hasImpacted ? Colors.white : def.primaryColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = cast.hasImpacted ? 8.5 : 4.0,
    );
  }

  /// Rayo láser incandescente (Lux R, Jhin W, Caitlyn R, Varus Q, Braum R).
  void _drawLaserBeam(Canvas canvas, ActiveCastAbility cast) {
    final WomboAbilityDef def = cast.ability;
    final double angle = math.atan2(cast.direction.dy, cast.direction.dx);
    canvas.save();
    canvas.translate(cast.origin.dx, cast.origin.dy);
    canvas.rotate(angle);
    if (!cast.hasImpacted) {
      final Rect guideRect = Rect.fromLTWH(
        0,
        -def.radius,
        cast.actualFlightDistance,
        def.radius * 2,
      );
      canvas.drawRect(
        guideRect,
        Paint()..color = def.primaryColor.withValues(alpha: 0.16),
      );
      canvas.drawLine(
        Offset.zero,
        Offset(cast.actualFlightDistance, 0),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.45 + 0.55 * cast.castProgress)
          ..strokeWidth = 3.5 + 6.5 * cast.castProgress,
      );
    } else {
      canvas.drawRect(
        Rect.fromLTWH(0, -def.radius, cast.actualFlightDistance, def.radius * 2),
        Paint()..color = def.primaryColor.withValues(alpha: 0.85),
      );
      canvas.drawRect(
        Rect.fromLTWH(
          0,
          -def.radius * 0.42,
          cast.actualFlightDistance,
          def.radius * 0.84,
        ),
        Paint()..color = Colors.white,
      );
    }
    canvas.restore();
  }

  /// Estilo estándar estilizado (orbes, proyectiles con estela, zonas y dashes).
  void _drawStandardAbility(Canvas canvas, ActiveCastAbility cast) {
    final WomboAbilityDef def = cast.ability;
    switch (def.physicsKind) {
      case AbilityPhysicsKind.linearProjectile:
        if (cast.isCasting) return;
        final double angle = math.atan2(cast.direction.dy, cast.direction.dx);
        // Estela energética detrás del proyectil
        final Offset tail = cast.currentPos - cast.direction * (def.radius * 2.2);
        canvas.drawLine(
          tail,
          cast.currentPos,
          Paint()
            ..color = def.primaryColor.withValues(alpha: 0.45)
            ..strokeWidth = def.radius * 1.1
            ..strokeCap = StrokeCap.round,
        );
        canvas.save();
        canvas.translate(cast.currentPos.dx, cast.currentPos.dy);
        canvas.rotate(angle);
        final RRect capsule = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset.zero,
            width: def.radius * 2.1,
            height: def.radius * 1.4,
          ),
          Radius.circular(def.radius),
        );
        canvas.drawRRect(capsule, Paint()..color = def.primaryColor);
        canvas.drawRRect(
          capsule,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.6,
        );
        canvas.restore();
        break;

      case AbilityPhysicsKind.zoneProjectile:
        canvas.drawCircle(
          cast.target,
          def.radius,
          Paint()..color = def.primaryColor.withValues(alpha: 0.18),
        );
        canvas.drawCircle(
          cast.target,
          def.radius,
          Paint()
            ..color = cast.hasImpacted ? Colors.white : def.accentColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.5,
        );
        canvas.drawCircle(cast.currentPos, 22.0, Paint()..color = def.primaryColor);
        break;

      case AbilityPhysicsKind.dashImpact:
        canvas.drawLine(
          cast.origin,
          cast.target,
          Paint()
            ..color = def.primaryColor.withValues(alpha: 0.35)
            ..strokeWidth = 8.0,
        );
        canvas.drawCircle(
          cast.target,
          def.radius,
          Paint()..color = def.accentColor.withValues(alpha: 0.22),
        );
        canvas.drawCircle(
          cast.target,
          def.radius,
          Paint()
            ..color = cast.hasImpacted ? Colors.white : def.accentColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4.5,
        );
        break;

      case AbilityPhysicsKind.groundAoe:
      case AbilityPhysicsKind.laserBeam:
      case AbilityPhysicsKind.coneChannel:
      case AbilityPhysicsKind.selfBuff:
      case AbilityPhysicsKind.meleeSlash:
      case AbilityPhysicsKind.empoweredAutoBuff:
      case AbilityPhysicsKind.sweetspotAttack:
      case AbilityPhysicsKind.mobileSpinAura:
      case AbilityPhysicsKind.boomerangProjectile:
      case AbilityPhysicsKind.hookAndPull:
      case AbilityPhysicsKind.customKit:
        canvas.drawCircle(
          cast.target,
          def.radius * cast.castProgress,
          Paint()..color = def.primaryColor.withValues(alpha: 0.28),
        );
        canvas.drawCircle(
          cast.target,
          def.radius,
          Paint()
            ..color = cast.hasImpacted ? Colors.white : def.primaryColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4.0,
        );
        break;
    }
  }

  void _drawSweetspotGeometry(Canvas canvas, ActiveCastAbility cast) {
    final WomboAbilityDef def = cast.ability;
    switch (def.sweetspotKind) {
      case SweetspotKind.outerRing:
        // Anillo exterior letal + mango interior (Darius Q, Lillia Q)
        final double inner =
            def.innerRadius > 0 ? def.innerRadius : def.radius * 0.54;
        canvas.drawCircle(
          cast.origin,
          def.radius,
          Paint()..color = def.primaryColor.withValues(alpha: 0.24),
        );
        canvas.drawCircle(
          cast.origin,
          inner,
          Paint()..color = const Color(0xFF0E1726).withValues(alpha: 0.72),
        );
        canvas.drawCircle(
          cast.origin,
          inner,
          Paint()
            ..color = Colors.white38
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );
        canvas.drawCircle(
          cast.origin,
          def.radius,
          Paint()
            ..color = cast.hasImpacted ? Colors.white : def.primaryColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 6.0,
        );
        break;

      case SweetspotKind.centerLineCone:
        // Cono amplio + línea central de daño verdadero (Sett W)
        final double baseAngle = math.atan2(cast.direction.dy, cast.direction.dx);
        final double half = def.coneAngleRad / 2.0;
        final Path cone = Path()
          ..moveTo(cast.origin.dx, cast.origin.dy)
          ..arcTo(
            Rect.fromCircle(center: cast.origin, radius: def.range),
            baseAngle - half,
            def.coneAngleRad,
            false,
          )
          ..close();
        canvas.drawPath(
          cone,
          Paint()..color = def.primaryColor.withValues(alpha: 0.22),
        );
        canvas.drawPath(
          cone,
          Paint()
            ..color = def.primaryColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.0,
        );
        // Eje central brillante (Daño Verdadero)
        canvas.drawLine(
          cast.origin,
          cast.origin + cast.direction * def.range,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.88)
            ..strokeWidth = 36.0
            ..strokeCap = StrokeCap.round,
        );
        break;

      case SweetspotKind.tipBox:
        // Secuencia Q1 / Q2 / Q3 de Aatrox y Sion Q
        final double ang = math.atan2(cast.direction.dy, cast.direction.dx);
        if (cast.castStage == 2) {
          final Offset c = cast.origin + cast.direction * 185.0;
          canvas.drawCircle(
            c,
            185.0,
            Paint()..color = def.primaryColor.withValues(alpha: 0.22),
          );
          canvas.drawCircle(
            c,
            92.0,
            Paint()..color = const Color(0xFFFACC15).withValues(alpha: 0.45),
          );
          canvas.drawCircle(
            c,
            185.0,
            Paint()
              ..color = def.primaryColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = 4.5,
          );
        } else {
          canvas.save();
          canvas.translate(cast.origin.dx, cast.origin.dy);
          canvas.rotate(ang);
          final double len =
              cast.castStage == 1 ? def.range * 0.86 : def.range;
          final double halfW = cast.castStage == 1 ? 135.0 : 66.0;
          canvas.drawRect(
            Rect.fromLTWH(0, -halfW, len, halfW * 2),
            Paint()..color = def.primaryColor.withValues(alpha: 0.20),
          );
          canvas.drawRect(
            Rect.fromLTWH(len * 0.64, -halfW, len * 0.36, halfW * 2),
            Paint()..color = const Color(0xFFFACC15).withValues(alpha: 0.48),
          );
          canvas.drawRect(
            Rect.fromLTWH(0, -halfW, len, halfW * 2),
            Paint()
              ..color = def.primaryColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.5,
          );
          canvas.restore();
        }
        break;

      case SweetspotKind.none:
        _drawStandardAbility(canvas, cast);
        break;
    }
  }

  void _drawBoomerangOrb(Canvas canvas, ActiveCastAbility cast) {
    if (cast.isCasting) return;
    final WomboAbilityDef def = cast.ability;
    canvas.drawCircle(
      cast.currentPos,
      def.radius * 0.82,
      Paint()
        ..color = cast.returning ? const Color(0xFFF8FAFC) : def.primaryColor,
    );
    canvas.drawCircle(
      cast.currentPos,
      def.radius,
      Paint()
        ..color = def.primaryColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5,
    );
  }

  void _drawSpinningAura(Canvas canvas, ActiveCastAbility cast) {
    final WomboAbilityDef def = cast.ability;
    final double spin = cast.elapsed * 14.0;
    canvas.save();
    canvas.translate(cast.origin.dx, cast.origin.dy);
    canvas.rotate(spin);
    canvas.drawCircle(
      Offset.zero,
      def.radius,
      Paint()..color = def.primaryColor.withValues(alpha: 0.14),
    );
    for (int i = 0; i < 3; i++) {
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: def.radius * 0.94),
        i * (2 * math.pi / 3),
        math.pi * 0.48,
        false,
        Paint()
          ..color = i == 0 ? Colors.white : def.primaryColor
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 7.5,
      );
    }
    canvas.restore();
  }

  void _drawFloatingTexts(Canvas canvas) {
    for (final ArenaFloatingText ft in engine.floatingTexts) {
      final double alpha = (1.0 - (ft.elapsed / ft.duration)).clamp(0.0, 1.0);
      _drawLabel(
        canvas,
        ft.position,
        ft.text,
        color: ft.color.withValues(alpha: alpha),
        fontSize: ft.fontSize,
      );
    }
  }

  void _drawLabel(
    Canvas canvas,
    Offset centerPos,
    String text, {
    required Color color,
    double fontSize = 15.0,
  }) {
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w900,
          shadows: const [Shadow(color: Colors.black, blurRadius: 5)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, centerPos - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant WomboArenaPainter oldDelegate) =>
      oldDelegate.engine != engine || oldDelegate.championImages != championImages;
}
