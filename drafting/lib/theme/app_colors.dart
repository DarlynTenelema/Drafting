import 'package:flutter/material.dart';

/// Fuente única de verdad para toda la paleta de colores de Drafting.
/// Modificar un color aquí actualiza automáticamente todas las pantallas que lo usan.
class AppColors {
  AppColors._();

  // Base & Surfaces
  static const Color background = Color(0xFF0F172A); // Slate 900
  static const Color surface = Color(0xFF1E293B); // Slate 800
  static const Color surfaceBorder = Color(0xFF334155); // Slate 700
  static const Color darkScaffold = Color(0xFF0B0E14);
  static const Color deepDarkBg = Color(0xFF090D16);
  static const Color darkGradientBottom = Color(0xFF080B11);
  static const Color cardDark = Color(0xFF131B2E);
  static const Color storeCardDark = Color(0xFF111827);
  static const Color hudDark = Color(0xFF0B1220);

  // Primary & Text
  static const Color primary = Color(0xFF3B82F6); // Blue 500
  static const Color primaryDark = Color(0xFF2563EB); // Blue 600
  static const Color textLight = Color(0xFFF8FAFC); // Slate 50
  static const Color textMuted = Color(0xFF94A3B8); // Slate 400
  static const Color accent = Color(0xFF38BDF8); // Sky 400
  static const Color accentLight = Color(0xFF7DD3FC); // Sky 300
  static const Color accentDark = Color(0xFF0284C7); // Sky 600
  static const Color sky = Color(0xFF0EA5E9); // Sky 500

  // Hextech Semantic Palette
  static const Color hextechCyan = Color(0xFF00E5FF);
  static const Color hextechCyanAlt = Color(0xFF00B4FF);
  static const Color hextechBlue = Color(0xFF0052D4);

  static const Color hextechGold = Color(0xFFC89B3C);
  static const Color hextechGoldLight = Color(0xFFF0E6D2);
  static const Color hextechGoldDark = Color(0xFF785A28);

  static const Color hextechYellow = Color(0xFFFACC15); // Yellow 400
  static const Color hextechYellowLight = Color(0xFFFDE047); // Yellow 300

  static const Color hextechAmber = Color(0xFFF59E0B); // Amber 500
  static const Color hextechAmberLight = Color(0xFFFBBF24); // Amber 400
  static const Color hextechAmberDark = Color(0xFFD97706); // Amber 600

  static const Color hextechOrange = Color(0xFFF97316); // Orange 500
  static const Color hextechOrangeLight = Color(0xFFFB923C); // Orange 400
  static const Color hextechOrangeSoft = Color(0xFFFDBA74); // Orange 300

  static const Color hextechEmerald = Color(0xFF10B981); // Emerald 500
  static const Color hextechEmeraldLight = Color(0xFF6EE7B7); // Emerald 300
  static const Color hextechGreen = Color(0xFF22C55E); // Green 500

  static const Color hextechCrimson = Color(0xFFEF4444); // Red 500
  static const Color hextechCrimsonLight = Color(0xFFFCA5A5); // Red 300
  static const Color hextechCrimsonDark = Color(0xFFDC2626); // Red 600
  static const Color hextechRose = Color(0xFFF43F5E); // Rose 500

  static const Color hextechPurple = Color(0xFF8B5CF6); // Violet 500
  static const Color hextechPurpleBright = Color(0xFFA855F7); // Purple 500
  static const Color hextechPurpleLight = Color(0xFFC084FC); // Purple 400

  static const Color hextechPink = Color(0xFFFF0050);
  static const Color hextechPinkSoft = Color(0xFFEC4899); // Pink 500

  // Social Brand Colors
  static const Color brandTwitch = Color(0xFF9146FF);
  static const Color brandKick = Color(0xFF53FC18);
  static const Color brandYoutube = Color(0xFFFF0000);
  static const Color brandFacebook = Color(0xFF1877F2);
  static const Color brandTiktok = Color(0xFFFF0050);
  static const Color brandInstagram = Color(0xFFE1306C);
  static const Color brandDiscord = Color(0xFF5865F2);

  // Common Gradients
  static const LinearGradient screenBackgroundGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      background,
      darkGradientBottom,
    ],
  );
}
