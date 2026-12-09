import 'package:flutter/material.dart';
import 'app_colors.dart';
import 'app_radii.dart';

/// Decoraciones visuales reutilizables (tarjetas Hextech, paneles glass, badges, modales).
/// Centraliza bordes, sombras y fondos para mantener consistencia en todas las pantallas.
class AppDecorations {
  AppDecorations._();

  /// Tarjeta oscura estándar con borde sutil o neón opcional.
  static BoxDecoration hextechCard({
    Color color = AppColors.surface,
    Color? borderColor,
    double borderWidth = 1.0,
    double radius = AppRadii.xxl,
    Color? glowColor,
    double glowAlpha = 0.16,
    double glowBlur = 16,
    Gradient? gradient,
  }) {
    return BoxDecoration(
      color: gradient == null ? color : null,
      gradient: gradient,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: borderColor ?? Colors.white.withValues(alpha: 0.08),
        width: borderWidth,
      ),
      boxShadow: glowColor != null
          ? [
              BoxShadow(
                color: glowColor.withValues(alpha: glowAlpha),
                blurRadius: glowBlur,
                offset: const Offset(0, 4),
              ),
            ]
          : null,
    );
  }

  /// Panel translúcido sutil (ej. contenedores de información o chips).
  static BoxDecoration glassPanel({
    Color tint = Colors.white,
    double fillAlpha = 0.05,
    Color? borderColor,
    double borderAlpha = 0.1,
    double radius = AppRadii.lg,
  }) {
    return BoxDecoration(
      color: tint.withValues(alpha: fillAlpha),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: borderColor ?? Colors.white.withValues(alpha: borderAlpha),
      ),
    );
  }

  /// Badge/etiqueta con tinte de acento y borde a juego.
  static BoxDecoration accentBadge({
    required Color color,
    double fillAlpha = 0.15,
    double borderAlpha = 0.4,
    double radius = AppRadii.sm,
  }) {
    return BoxDecoration(
      color: color.withValues(alpha: fillAlpha),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: color.withValues(alpha: borderAlpha)),
    );
  }

  /// Decoración estándar de los Bottom Sheets Hextech.
  static BoxDecoration bottomSheet({
    Color backgroundColor = AppColors.background,
    Color borderColor = AppColors.hextechCyan,
    double borderAlpha = 0.35,
    double radius = AppRadii.sheetTop,
    bool showGlow = true,
  }) {
    return BoxDecoration(
      color: backgroundColor,
      borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
      border: Border.all(
        color: borderColor.withValues(alpha: borderAlpha),
        width: 1.2,
      ),
      boxShadow: showGlow
          ? [
              BoxShadow(
                color: borderColor.withValues(alpha: 0.18),
                blurRadius: 24,
                offset: const Offset(0, -4),
              ),
            ]
          : null,
    );
  }

  /// Decoración estándar de los diálogos Hextech.
  static BoxDecoration dialog({
    Color backgroundColor = AppColors.surface,
    Color borderColor = AppColors.hextechCyan,
    double borderAlpha = 0.3,
    double radius = AppRadii.modal,
  }) {
    return BoxDecoration(
      color: backgroundColor,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: borderColor.withValues(alpha: borderAlpha),
        width: 1.2,
      ),
      boxShadow: [
        BoxShadow(
          color: borderColor.withValues(alpha: 0.14),
          blurRadius: 24,
          offset: const Offset(0, 8),
        ),
      ],
    );
  }
}
