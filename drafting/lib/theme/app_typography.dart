import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'app_colors.dart';

/// Sistema tipográfico centralizado de Drafting.
/// Permite cambiar la fuente principal (Outfit / Inter) o pesos globales desde un solo archivo.
class AppTypography {
  AppTypography._();

  /// Fuente display / títulos (actualmente Outfit).
  static TextStyle display({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
    FontStyle? fontStyle,
    List<Shadow>? shadows,
    TextDecoration? decoration,
    Color? decorationColor,
    double? decorationThickness,
  }) {
    return GoogleFonts.outfit(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      height: height,
      fontStyle: fontStyle,
      shadows: shadows,
      decoration: decoration,
      decorationColor: decorationColor,
      decorationThickness: decorationThickness,
    );
  }

  /// Fuente de cuerpo / lectura (actualmente Inter).
  static TextStyle body({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? letterSpacing,
    double? height,
    FontStyle? fontStyle,
    List<Shadow>? shadows,
    TextDecoration? decoration,
    Color? decorationColor,
    double? decorationThickness,
  }) {
    return GoogleFonts.inter(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      height: height,
      fontStyle: fontStyle,
      shadows: shadows,
      decoration: decoration,
      decorationColor: decorationColor,
      decorationThickness: decorationThickness,
    );
  }

  // Presets semánticos frecuentes
  static TextStyle screenTitle({Color color = Colors.white}) => display(
        fontSize: 20,
        fontWeight: FontWeight.bold,
        color: color,
      );

  static TextStyle sectionTitle({Color color = Colors.white}) => display(
        fontSize: 16,
        fontWeight: FontWeight.bold,
        color: color,
      );

  static TextStyle cardTitle({Color color = Colors.white}) => display(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: color,
      );

  static TextStyle bodyMedium({Color color = AppColors.textLight, double? height}) => body(
        fontSize: 14,
        color: color,
        height: height,
      );

  static TextStyle bodySmall({Color color = AppColors.textMuted, double? height}) => body(
        fontSize: 12,
        color: color,
        height: height,
      );

  static TextStyle badge({Color color = Colors.white}) => display(
        fontSize: 11,
        fontWeight: FontWeight.w800,
        color: color,
        letterSpacing: 0.5,
      );
}
