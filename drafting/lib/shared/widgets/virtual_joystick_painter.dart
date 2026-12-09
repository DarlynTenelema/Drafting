import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

enum VirtualJoystickStyle {
  /// Anillo oscuro clásico con borde dorado y pulgar cian (Simulador de Esquivos).
  classic,

  /// Anillo translúcido fino con 4 marcas cardinales y pulgar oscuro (Arena Wombo Combo).
  wildRift,
}

/// Painter unificado de joystick virtual reutilizado entre el Simulador de Esquivos
/// y la Arena de Wombo Combos.
class VirtualJoystickPainter extends CustomPainter {
  final Offset? origin;
  final Offset knob;
  final double maxRadius;
  final VirtualJoystickStyle style;

  const VirtualJoystickPainter({
    required this.origin,
    required this.knob,
    required this.maxRadius,
    this.style = VirtualJoystickStyle.classic,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final bool active = origin != null;

    if (style == VirtualJoystickStyle.wildRift) {
      final Offset baseCenter = origin ?? Offset(88, math.max(96, size.height - 86));
      final Offset thumbCenter = active ? knob : baseCenter;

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

      final Paint tickPaint = Paint()
        ..color = AppColors.hextechGold.withValues(alpha: active ? 0.65 : 0.35)
        ..strokeWidth = 1.6;
      for (int i = 0; i < 4; i++) {
        final double a = i * math.pi / 2;
        final Offset p1 = baseCenter + Offset(math.cos(a), math.sin(a)) * (maxRadius - 5);
        final Offset p2 = baseCenter + Offset(math.cos(a), math.sin(a)) * (maxRadius + 2);
        canvas.drawLine(p1, p2, tickPaint);
      }

      canvas.drawCircle(
        thumbCenter,
        19,
        Paint()..color = AppColors.deepDarkBg.withValues(alpha: active ? 0.88 : 0.65),
      );
      canvas.drawCircle(
        thumbCenter,
        19,
        Paint()
          ..color = active
              ? AppColors.hextechCyan
              : AppColors.hextechGold.withValues(alpha: 0.7)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
      return;
    }

    // Estilo classic (Dodge Simulator)
    final Offset baseCenter = origin ?? Offset(110, size.height - 95);
    final Offset knobCenter = active ? knob : baseCenter;

    canvas.drawCircle(
      baseCenter,
      maxRadius,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      baseCenter,
      maxRadius,
      Paint()
        ..color = AppColors.hextechGold.withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    canvas.drawCircle(
      knobCenter,
      24,
      Paint()
        ..color = active
            ? AppColors.hextechCyan.withValues(alpha: 0.88)
            : Colors.white.withValues(alpha: 0.5),
    );
  }

  @override
  bool shouldRepaint(covariant VirtualJoystickPainter oldDelegate) =>
      oldDelegate.origin != origin ||
      oldDelegate.knob != knob ||
      oldDelegate.maxRadius != maxRadius ||
      oldDelegate.style != style;
}
