import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'app_colors.dart';

export 'app_colors.dart';
export 'app_radii.dart';
export 'app_typography.dart';
export 'app_decorations.dart';

class AppTheme {
  // Base Colors (delegados a AppColors como fuente única de verdad)
  static const Color background = AppColors.background;
  static const Color surface = AppColors.surface;
  static const Color surfaceBorder = AppColors.surfaceBorder;
  static const Color primary = AppColors.primary;
  static const Color primaryDark = AppColors.primaryDark;
  static const Color textLight = AppColors.textLight;
  static const Color textMuted = AppColors.textMuted;
  static const Color accent = AppColors.accent;
  static const Color accentLight = AppColors.accentLight;
  static const Color accentDark = AppColors.accentDark;
  static const Color sky = AppColors.sky;

  // Hextech Design System Palette
  static const Color hextechCyan = AppColors.hextechCyan;
  static const Color hextechCyanAlt = AppColors.hextechCyanAlt;
  static const Color hextechBlue = AppColors.hextechBlue;
  static const Color hextechGold = AppColors.hextechGold;
  static const Color hextechGoldLight = AppColors.hextechGoldLight;
  static const Color hextechGoldDark = AppColors.hextechGoldDark;
  static const Color hextechYellow = AppColors.hextechYellow;
  static const Color hextechYellowLight = AppColors.hextechYellowLight;
  static const Color hextechEmerald = AppColors.hextechEmerald;
  static const Color hextechEmeraldLight = AppColors.hextechEmeraldLight;
  static const Color hextechGreen = AppColors.hextechGreen;
  static const Color hextechCrimson = AppColors.hextechCrimson;
  static const Color hextechCrimsonLight = AppColors.hextechCrimsonLight;
  static const Color hextechCrimsonDark = AppColors.hextechCrimsonDark;
  static const Color hextechRose = AppColors.hextechRose;
  static const Color hextechAmber = AppColors.hextechAmber;
  static const Color hextechAmberLight = AppColors.hextechAmberLight;
  static const Color hextechAmberDark = AppColors.hextechAmberDark;
  static const Color hextechOrange = AppColors.hextechOrange;
  static const Color hextechOrangeLight = AppColors.hextechOrangeLight;
  static const Color hextechOrangeSoft = AppColors.hextechOrangeSoft;
  static const Color hextechPurple = AppColors.hextechPurple;
  static const Color hextechPurpleBright = AppColors.hextechPurpleBright;
  static const Color hextechPurpleLight = AppColors.hextechPurpleLight;
  static const Color hextechPink = AppColors.hextechPink;
  static const Color hextechPinkSoft = AppColors.hextechPinkSoft;

  static const Color darkScaffold = AppColors.darkScaffold;
  static const Color deepDarkBg = AppColors.deepDarkBg;
  static const Color darkGradientBottom = AppColors.darkGradientBottom;
  static const Color cardDark = AppColors.cardDark;
  static const Color storeCardDark = AppColors.storeCardDark;
  static const Color hudDark = AppColors.hudDark;

  static const LinearGradient screenBackgroundGradient = AppColors.screenBackgroundGradient;

  static InputDecoration hextechInputDecoration({
    required String hintText,
    String? counterText,
    Color? fillColor,
    Widget? prefixIcon,
    String? suffixText,
    TextStyle? suffixStyle,
    double borderRadius = 12,
    EdgeInsetsGeometry contentPadding = const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
  }) {
    return InputDecoration(
      hintText: hintText,
      counterText: counterText,
      hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
      prefixIcon: prefixIcon,
      suffixText: suffixText,
      suffixStyle: suffixStyle,
      filled: true,
      fillColor: fillColor ?? Colors.white.withValues(alpha: 0.05),
      contentPadding: contentPadding,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(borderRadius),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(borderRadius),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
      ),
    );
  }

  static ThemeData get darkTheme {
    return ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: background,
      primaryColor: primary,
      colorScheme: const ColorScheme.dark(
        primary: primary,
        secondary: primaryDark,
        surface: surface,
      ),
      textTheme: GoogleFonts.interTextTheme(
        ThemeData.dark().textTheme.copyWith(
          displayLarge: const TextStyle(color: textLight, fontWeight: FontWeight.bold),
          displayMedium: const TextStyle(color: textLight, fontWeight: FontWeight.bold),
          bodyLarge: const TextStyle(color: textLight),
          bodyMedium: const TextStyle(color: textLight),
          bodySmall: const TextStyle(color: textMuted),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: textLight,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          elevation: 4,
          shadowColor: primary.withValues(alpha: 0.5),
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        iconTheme: IconThemeData(color: textLight),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: primary, width: 2),
        ),
        labelStyle: const TextStyle(color: textMuted),
        hintStyle: const TextStyle(color: textMuted),
      ),
    );
  }
}
