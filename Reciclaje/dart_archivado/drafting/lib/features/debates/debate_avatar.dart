import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

/// Avatar reutilizable para autores de debates.
/// Si el usuario no tiene foto, genera un gradiente determinístico con sus iniciales
/// para que cada perfil se vea natural y diferenciable en el feed.
class DebateAvatar extends StatelessWidget {
  final String name;
  final String photoUrl;
  final double size;

  const DebateAvatar({
    super.key,
    required this.name,
    required this.photoUrl,
    this.size = 40,
  });

  static const List<List<Color>> _palettes = [
    [Color(0xFF0EA5E9), Color(0xFF2563EB)],
    [Color(0xFFF97316), Color(0xFFDC2626)],
    [Color(0xFF10B981), Color(0xFF059669)],
    [Color(0xFF8B5CF6), Color(0xFF6D28D9)],
    [Color(0xFFEC4899), Color(0xFFBE185D)],
    [Color(0xFFF59E0B), Color(0xFFB45309)],
    [Color(0xFF14B8A6), Color(0xFF0F766E)],
    [Color(0xFF6366F1), Color(0xFF4338CA)],
  ];

  String _initials() {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'I';
    final parts = trimmed.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.length == 1) {
      return parts.first.substring(0, parts.first.length >= 2 ? 2 : 1).toUpperCase();
    }
    return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
  }

  List<Color> _palette() {
    var hash = 0;
    for (final code in name.codeUnits) {
      hash = (hash * 31 + code) & 0x7fffffff;
    }
    return _palettes[hash % _palettes.length];
  }

  @override
  Widget build(BuildContext context) {
    final colors = _palette();
    final hasUrl = photoUrl.trim().isNotEmpty &&
        (photoUrl.startsWith('http://') || photoUrl.startsWith('https://'));

    if (hasUrl) {
      return ClipOval(
        child: Image.network(
          photoUrl,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _buildInitials(colors),
        ),
      );
    }

    return _buildInitials(colors);
  }

  Widget _buildInitials(List<Color> colors) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: 1,
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        _initials(),
        style: TextStyle(
          color: AppTheme.textLight,
          fontSize: size * 0.36,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}
