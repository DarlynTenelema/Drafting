part of '../../screens/dodge_simulator_screen.dart';

class _DodgeArenaPainter extends CustomPainter {
  final DodgeGameEngine engine;
  final String userName;
  final ui.Image? avatarImage;
  final Map<SimChampion, ui.Image> championImages;

  _DodgeArenaPainter({
    required this.engine,
    required this.userName,
    required this.avatarImage,
    required this.championImages,
  }) : super(repaint: engine);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 10 || size.height <= 10) return;

    // Conservamos exactamente la escala amplia y estética que aprobaste (2150u)
    final double longerSide = math.max(size.width, size.height);
    final double scale = longerSide / 2150.0;
    final Offset screenCenter = Offset(size.width / 2, size.height / 2);

    canvas.save();
    final Offset cameraOffset = screenCenter - (engine.playerPos * scale * 0.55);
    canvas.translate(cameraOffset.dx, cameraOffset.dy);
    canvas.scale(scale, scale);

    // 1. PINTAR SUELO TÁCTICO DE LA ARENA
    _drawArenaFloor(canvas);

    // 2. PINTAR EFECTO RESIDUAL DE FLASH
    if (engine.flashVfxTimer > 0 && engine.lastFlashOrigin != null) {
      final double alpha = (engine.flashVfxTimer / 0.45).clamp(0.0, 1.0);
      canvas.drawCircle(
        engine.lastFlashOrigin!,
        DodgeGameEngine.playerHitboxRadius * (1.5 - alpha * 0.4),
        Paint()
          ..color = AppColors.hextechYellowLight.withValues(alpha: alpha * 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6.0,
      );
    }

    // 3. PINTAR CAMPEONES PERSIGUIÉNDOTE Y SUS HABILIDADES
    for (final s in engine.skillshots) {
      if (s.walksInDuringApproach) {
        if (s.isApproaching || s.isCasting) {
          _drawChasingChampion(canvas, s);
        }
      } else {
        if (s.isApproaching || s.isCasting) {
          _drawLocationPinWithChampion(canvas, s);
        }
      }

      if (!s.isApproaching) {
        _drawActiveSkillshotGeometry(canvas, s);
      }
    }

    // 4. PINTAR JUGADOR
    _drawPlayer(canvas);

    // 5. PINTAR TEXTOS FLOTANTES
    for (final ft in engine.floatingTexts) {
      _drawFloatingText(canvas, ft);
    }

    canvas.restore();
  }

  /// Dibuja a Malphite o Cho'Gath acercándose activamente al jugador con su anillo de alcance fijo.
  void _drawChasingChampion(Canvas canvas, ActiveSkillshot s) {
    final Offset pos = s.casterPos;
    const double r = 45.0;
    final ui.Image? champImg = championImages[s.champion];

    // Anillo del alcance máximo fijo que se mueve con el campeón mientras te persigue
    if (s.isApproaching) {
      canvas.drawCircle(
        pos,
        s.maxCastRange,
        Paint()
          ..color = s.dangerColor.withValues(alpha: 0.16)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.8,
      );
      // Línea de persecución apuntando directo al jugador
      canvas.drawLine(
        pos,
        engine.playerPos,
        Paint()
          ..color = s.dangerColor.withValues(alpha: 0.30)
          ..strokeWidth = 3.0,
      );
    }

    final double ringScale = 1.50 - 0.50 * s.approachProgress;
    canvas.drawCircle(
      pos,
      r * ringScale,
      Paint()
        ..color = s.dangerColor.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5,
    );

    final Rect imgRect = Rect.fromCircle(center: pos, radius: r);
    canvas.save();
    canvas.clipPath(Path()..addOval(imgRect));
    if (champImg != null) {
      paintImage(
        canvas: canvas,
        rect: imgRect,
        image: champImg,
        fit: BoxFit.cover,
      );
    } else {
      canvas.drawCircle(pos, r, Paint()..color = AppColors.surface);
    }
    canvas.restore();

    canvas.drawCircle(
      pos,
      r,
      Paint()
        ..color = s.primaryColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.0,
    );

    final double remainingSec =
        math.max(0.0, s.approachDuration - s.elapsed);
    final String alertLabel = s.isApproaching
        ? '¡${s.championName} [${s.abilityKey}] (${remainingSec.toStringAsFixed(1)}s)!'
        : '¡${s.championName} [${s.abilityKey}]!';

    _drawAbilityTag(
      canvas,
      pos + const Offset(0, -r - 20),
      alertLabel,
      color: AppColors.hextechYellowLight,
    );
  }

  /// Dibuja el Pin Rojo 3D de Ubicación (compacto) que sigue al jugador a distancia de tiro
  void _drawLocationPinWithChampion(Canvas canvas, ActiveSkillshot s) {
    final Offset pinTipPos = s.casterPos;
    final Offset headCenter = pinTipPos + const Offset(0, -56);
    const double headRadius = 38.0;

    // Línea de puntería tenue durante los últimos instantes del aviso
    if (s.isApproaching && s.approachProgress > 0.5) {
      canvas.drawLine(
        pinTipPos,
        engine.playerPos,
        Paint()
          ..color = s.dangerColor.withValues(alpha: 0.22)
          ..strokeWidth = 2.5,
      );
    }

    final Path pinPath = Path()
      ..moveTo(pinTipPos.dx, pinTipPos.dy)
      ..quadraticBezierTo(
        headCenter.dx - headRadius * 1.05,
        headCenter.dy + headRadius * 0.55,
        headCenter.dx - headRadius,
        headCenter.dy,
      )
      ..arcToPoint(
        Offset(headCenter.dx + headRadius, headCenter.dy),
        radius: const Radius.circular(headRadius),
        clockwise: true,
      )
      ..quadraticBezierTo(
        headCenter.dx + headRadius * 1.05,
        headCenter.dy + headRadius * 0.55,
        pinTipPos.dx,
        pinTipPos.dy,
      )
      ..close();

    canvas.drawPath(
      pinPath.shift(const Offset(0, 5)),
      Paint()..color = Colors.black.withValues(alpha: 0.45),
    );
    canvas.drawPath(
      pinPath,
      Paint()..color = const Color(0xFFF45B5B),
    );
    canvas.drawPath(
      pinPath,
      Paint()
        ..color = const Color(0xFFFF9494)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0,
    );

    final Rect innerRect =
        Rect.fromCircle(center: headCenter, radius: headRadius * 0.74);
    final ui.Image? champImg = championImages[s.champion];

    canvas.save();
    canvas.clipPath(Path()..addOval(innerRect));
    if (champImg != null) {
      paintImage(
        canvas: canvas,
        rect: innerRect,
        image: champImg,
        fit: BoxFit.cover,
      );
    } else {
      canvas.drawCircle(
          headCenter, headRadius * 0.74, Paint()..color = AppColors.background);
    }
    canvas.restore();

    canvas.drawArc(
      Rect.fromCircle(center: headCenter, radius: headRadius * 0.82),
      -math.pi / 2,
      2 * math.pi * (s.isApproaching ? s.approachProgress : 1.0),
      false,
      Paint()
        ..color = AppColors.hextechYellowLight
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5,
    );

    final double rem = math.max(0.0, s.approachDuration - s.elapsed);
    final String pinText = s.isApproaching
        ? '${s.championName} [${s.abilityKey}] ${rem.toStringAsFixed(1)}s'
        : '¡${s.championName} [${s.abilityKey}]!';
    _drawAbilityTag(
      canvas,
      headCenter + const Offset(0, -headRadius - 18),
      pinText,
      color: const Color(0xFFFFB4B4),
    );
  }

  void _drawArenaFloor(Canvas canvas) {
    const Rect arenaRect = Rect.fromLTWH(
      -DodgeGameEngine.worldWidth / 2,
      -DodgeGameEngine.worldHeight / 2,
      DodgeGameEngine.worldWidth,
      DodgeGameEngine.worldHeight,
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(arenaRect, const Radius.circular(36)),
      Paint()..color = const Color(0xFF0E1726),
    );

    final Paint gridPaint = Paint()
      ..color = AppColors.surface.withValues(alpha: 0.75)
      ..strokeWidth = 2.0;

    for (double x = -DodgeGameEngine.worldWidth / 2;
        x <= DodgeGameEngine.worldWidth / 2;
        x += 200) {
      canvas.drawLine(
        Offset(x, -DodgeGameEngine.worldHeight / 2),
        Offset(x, DodgeGameEngine.worldHeight / 2),
        gridPaint,
      );
    }
    for (double y = -DodgeGameEngine.worldHeight / 2;
        y <= DodgeGameEngine.worldHeight / 2;
        y += 200) {
      canvas.drawLine(
        Offset(-DodgeGameEngine.worldWidth / 2, y),
        Offset(DodgeGameEngine.worldWidth / 2, y),
        gridPaint,
      );
    }

    canvas.drawCircle(
      Offset.zero,
      360,
      Paint()
        ..color = AppColors.hextechCyan.withValues(alpha: 0.10)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.5,
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(arenaRect, const Radius.circular(36)),
      Paint()
        ..color = AppColors.hextechCyan.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6.0,
    );
  }

  void _drawActiveSkillshotGeometry(Canvas canvas, ActiveSkillshot s) {
    switch (s.type) {
      case SkillshotType.chogathQ:
        final double progress = s.castProgress;
        canvas.drawCircle(
          s.target,
          s.radius * progress,
          Paint()
            ..color = s.dangerColor.withValues(alpha: 0.18 + 0.25 * progress)
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          s.target,
          s.radius,
          Paint()
            ..color = s.hasImpacted ? Colors.white : s.dangerColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = s.hasImpacted ? 8.0 : 4.5,
        );
        _drawAbilityTag(canvas, s.target, "Cho'Gath Q");
        break;

      case SkillshotType.ziggsR:
        final double progress = s.castProgress;
        canvas.drawCircle(
          s.target,
          s.outerRadius,
          Paint()
            ..color = s.primaryColor.withValues(alpha: 0.14 + 0.12 * progress)
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          s.target,
          s.outerRadius,
          Paint()
            ..color = s.primaryColor.withValues(alpha: 0.85)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.5,
        );
        canvas.drawCircle(
          s.target,
          s.radius * progress,
          Paint()
            ..color = s.dangerColor.withValues(alpha: 0.28 + 0.32 * progress)
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          s.target,
          s.radius,
          Paint()
            ..color = s.hasImpacted ? Colors.white : s.dangerColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = s.hasImpacted ? 10.0 : 4.5,
        );
        _drawAbilityTag(canvas, s.target, 'Ziggs R');
        break;

      case SkillshotType.luxR:
        final double angle = math.atan2(s.direction.dy, s.direction.dx);
        canvas.save();
        canvas.translate(s.origin.dx, s.origin.dy);
        canvas.rotate(angle);

        if (!s.hasImpacted) {
          final double progress = s.castProgress;
          final Rect hitboxRect = Rect.fromLTWH(
            0,
            -s.radius,
            s.actualFlightDistance,
            s.radius * 2,
          );
          canvas.drawRect(
            hitboxRect,
            Paint()..color = s.dangerColor.withValues(alpha: 0.16),
          );
          canvas.drawRect(
            hitboxRect,
            Paint()
              ..color = s.dangerColor.withValues(alpha: 0.55)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.2,
          );
          canvas.drawLine(
            Offset.zero,
            Offset(s.actualFlightDistance, 0),
            Paint()
              ..color = Colors.white.withValues(alpha: 0.5 + 0.5 * progress)
              ..strokeWidth = 3.5 + 6.5 * progress,
          );
        } else {
          final Rect beamRect = Rect.fromLTWH(
            0,
            -s.radius,
            s.actualFlightDistance,
            s.radius * 2,
          );
          canvas.drawRect(
            beamRect,
            Paint()..color = s.primaryColor.withValues(alpha: 0.82),
          );
          canvas.drawRect(
            Rect.fromLTWH(
              0,
              -s.radius * 0.45,
              s.actualFlightDistance,
              s.radius * 0.9,
            ),
            Paint()..color = Colors.white,
          );
        }
        canvas.restore();
        break;

      case SkillshotType.luxE:
        canvas.drawCircle(
          s.target,
          s.radius,
          Paint()
            ..color = s.dangerColor.withValues(alpha: 0.16)
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          s.target,
          s.radius,
          Paint()
            ..color = s.hasImpacted ? Colors.white : s.dangerColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = s.hasImpacted ? 8.0 : 4.0,
        );
        canvas.drawCircle(
          s.currentPos,
          28.0,
          Paint()..color = s.primaryColor,
        );
        break;

      case SkillshotType.luxQ:
      case SkillshotType.ezrealQ:
        if (!s.isCasting) {
          final double angle = math.atan2(s.direction.dy, s.direction.dx);
          canvas.save();
          canvas.translate(s.currentPos.dx, s.currentPos.dy);
          canvas.rotate(angle);

          final RRect capsule = RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset.zero,
              width: s.radius * 2.3,
              height: s.radius * 1.9,
            ),
            Radius.circular(s.radius),
          );
          canvas.drawRRect(capsule, Paint()..color = s.primaryColor);
          canvas.drawRRect(
            capsule,
            Paint()
              ..color = Colors.white
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.0,
          );
          canvas.restore();
        }
        break;

      case SkillshotType.ezrealR:
        final double angle = math.atan2(s.direction.dy, s.direction.dx);
        if (!s.isCasting) {
          canvas.save();
          canvas.translate(s.currentPos.dx, s.currentPos.dy);
          canvas.rotate(angle);

          final Path crescent = Path()
            ..addArc(
              Rect.fromCircle(center: Offset.zero, radius: s.radius),
              -math.pi / 2,
              math.pi,
            )
            ..arcTo(
              Rect.fromCircle(
                  center: const Offset(-32, 0), radius: s.radius * 0.82),
              math.pi / 2,
              -math.pi,
              false,
            )
            ..close();

          canvas.drawPath(crescent, Paint()..color = s.primaryColor);
          canvas.drawPath(
            crescent,
            Paint()
              ..color = Colors.white
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.5,
          );
          canvas.restore();
        }
        break;

      case SkillshotType.malphiteR:
        canvas.drawCircle(
          s.target,
          s.radius,
          Paint()
            ..color = s.dangerColor.withValues(alpha: 0.28)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4.0,
        );
        final ui.Image? malphImg = championImages[SimChampion.malphite];
        final Rect mRect = Rect.fromCircle(center: s.currentPos, radius: 50);
        canvas.save();
        canvas.clipPath(Path()..addOval(mRect));
        if (malphImg != null) {
          paintImage(canvas: canvas, rect: mRect, image: malphImg, fit: BoxFit.cover);
        } else {
          canvas.drawCircle(s.currentPos, 50, Paint()..color = s.primaryColor);
        }
        canvas.restore();
        canvas.drawCircle(
          s.currentPos,
          s.radius,
          Paint()
            ..color = s.dangerColor.withValues(alpha: 0.6)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5.5,
        );
        break;
    }
  }

  void _drawPlayer(Canvas canvas) {
    final Offset pos = engine.playerPos;
    const double r = DodgeGameEngine.playerHitboxRadius; // 44u compacto

    final Color ringColor = engine.hitFlashTimer > 0
        ? AppColors.hextechCrimson
        : (engine.sprintTimer > 0
            ? AppColors.accent
            : AppColors.hextechCyan);

    canvas.drawCircle(
      pos,
      r,
      Paint()
        ..color = ringColor.withValues(alpha: 0.22)
        ..style = PaintingStyle.fill,
    );

    final Rect avatarRect = Rect.fromCircle(center: pos, radius: r * 0.86);
    canvas.save();
    canvas.clipPath(Path()..addOval(avatarRect));
    if (avatarImage != null) {
      paintImage(
        canvas: canvas,
        rect: avatarRect,
        image: avatarImage!,
        fit: BoxFit.cover,
      );
    } else {
      canvas.drawCircle(pos, r * 0.86, Paint()..color = AppColors.surface);
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: userName.isNotEmpty ? userName[0].toUpperCase() : 'D',
          style: const TextStyle(
            color: AppColors.hextechCyan,
            fontSize: 32,
            fontWeight: FontWeight.w900,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, pos - Offset(tp.width / 2, tp.height / 2));
    }
    canvas.restore();

    canvas.drawCircle(
      pos,
      r,
      Paint()
        ..color = ringColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.0,
    );

    const double barWidth = 115.0;
    const double barHeight = 13.0;
    final Offset barTopLeft = pos + const Offset(-barWidth / 2, -r - 26);

    final TextPainter namePainter = TextPainter(
      text: TextSpan(
        text: engine.knockupTimer > 0 ? '¡INMOVILIZADO!' : userName,
        style: TextStyle(
          color: engine.knockupTimer > 0 ? AppColors.hextechYellowLight : Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.w800,
          shadows: const [Shadow(color: Colors.black, blurRadius: 4)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    namePainter.paint(
      canvas,
      Offset(pos.dx - namePainter.width / 2, barTopLeft.dy - 20),
    );

    final RRect barBg = RRect.fromRectAndRadius(
      Rect.fromLTWH(barTopLeft.dx, barTopLeft.dy, barWidth, barHeight),
      const Radius.circular(4),
    );
    canvas.drawRRect(barBg, Paint()..color = AppColors.deepDarkBg);

    final double hpRatio = (engine.currentHp / engine.maxHp).clamp(0.0, 1.0);
    final Color hpColor = hpRatio > 0.5
        ? AppColors.hextechGreen
        : (hpRatio > 0.25 ? AppColors.hextechAmber : AppColors.hextechCrimson);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(barTopLeft.dx, barTopLeft.dy, barWidth * hpRatio, barHeight),
        const Radius.circular(4),
      ),
      Paint()..color = hpColor,
    );

    canvas.drawRRect(
      barBg,
      Paint()
        ..color = AppColors.hextechGold
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
  }

  void _drawAbilityTag(
    Canvas canvas,
    Offset pos,
    String label, {
    Color color = Colors.white,
  }) {
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: color,
          fontSize: 15.5,
          fontWeight: FontWeight.w900,
          shadows: const [Shadow(color: Colors.black, blurRadius: 6)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, pos - Offset(tp.width / 2, tp.height / 2));
  }

  void _drawFloatingText(Canvas canvas, FloatingCombatText ft) {
    final double alpha = (1.0 - (ft.elapsed / ft.duration)).clamp(0.0, 1.0);
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: ft.text,
        style: TextStyle(
          color: ft.color.withValues(alpha: alpha),
          fontSize: 20,
          fontWeight: FontWeight.w900,
          shadows: [
            Shadow(
              color: Colors.black.withValues(alpha: alpha),
              blurRadius: 6,
            ),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, ft.position - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _DodgeArenaPainter oldDelegate) => true;
}
