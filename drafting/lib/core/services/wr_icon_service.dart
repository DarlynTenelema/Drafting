import 'dart:convert';
import 'package:flutter/services.dart';

/// Servicio ligero para resolver las rutas locales de íconos de Objetos, Runas y Tiers
/// recortados de Wild Rift (`assets/icons/`).
class WrIconService {
  WrIconService._();
  static final WrIconService instance = WrIconService._();

  bool _loaded = false;
  final Map<String, String> _items = {};
  final Map<String, String> _runes = {};

  static const Map<String, String> _accentMap = {
    'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a',
    'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
    'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
    'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o',
    'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
    'ñ': 'n', 'ç': 'c',
  };

  static String normalizeKey(String raw) {
    final buf = StringBuffer();
    for (final ch in raw.toLowerCase().trim().split('')) {
      buf.write(_accentMap[ch] ?? ch);
    }
    return buf
        .toString()
        .replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    try {
      final raw = await rootBundle.loadString('assets/icons/icon_manifest.json');
      final obj = jsonDecode(raw) as Map<String, dynamic>;
      final itemsMap = obj['items'] as Map<String, dynamic>? ?? {};
      for (final e in itemsMap.entries) {
        _items[e.key] = 'assets/${e.value}';
      }
      final runesMap = obj['runes'] as Map<String, dynamic>? ?? {};
      for (final e in runesMap.entries) {
        _runes[e.key] = 'assets/${e.value}';
      }
    } catch (_) {
      // Fallback silencioso a texto si faltara el manifiesto
    }
    _loaded = true;
  }

  String? _find(Map<String, String> map, String rawName) {
    final key = normalizeKey(rawName);
    if (key.isEmpty) return null;
    if (map.containsKey(key)) return map[key];
    // Alias frecuentes entre wr_vectors.json y wr_items.json
    const aliases = {
      'recordatorio letal': 'recordatorio mortal',
      'malla de espinas': 'cota de espinas',
      'tridente de oceanida': 'tridente oceanico',
      'filo del infinito': 'filo infinito',
      'reloj de zhonya': 'reloj de arena de zhonya',
      'sombrero de rabadon': 'sombrero mortal de rabadon',
    };
    final aliased = aliases[key];
    if (aliased != null && map.containsKey(aliased)) return map[aliased];

    for (final e in map.entries) {
      if (e.key.length >= 5 && (key.contains(e.key) || e.key.contains(key))) {
        return e.value;
      }
    }
    return null;
  }

  String? itemAssetPath(String itemName) => _find(_items, itemName);

  String? runeAssetPath(String runeName) => _find(_runes, runeName);

  String tierAssetPath(String tier) {
    switch (tier.toUpperCase()) {
      case 'S+':
        return 'assets/icons/tiers/tier_s_plus.png';
      case 'S':
        return 'assets/icons/tiers/tier_s.png';
      case 'A+':
        return 'assets/icons/tiers/tier_a_plus.png';
      case 'A':
        return 'assets/icons/tiers/tier_a.png';
      case 'B':
        return 'assets/icons/tiers/tier_b.png';
      case 'C':
        return 'assets/icons/tiers/tier_c.png';
      default:
        return 'assets/icons/tiers/tier_d.png';
    }
  }

  /// Separa la cadena de runas de `wr_vectors.json` en los 5 nombres individuales.
  static List<String> parseRuneNames(String fullRunes) {
    final out = <String>[];
    final parts = fullRunes.split('|').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) return out;
    final ks = parts[0].contains(':') ? parts[0].split(':').last.trim() : parts[0];
    if (ks.isNotEmpty) out.add(ks);
    if (parts.length >= 2) {
      final prim = parts[1].contains(':') ? parts[1].split(':').last : parts[1];
      for (final p in prim.split(',')) {
        final t = p.trim();
        if (t.isNotEmpty) out.add(t);
      }
    }
    if (parts.length >= 3) {
      final sec = parts[2].contains(':') ? parts[2].split(':').last.trim() : parts[2];
      if (sec.isNotEmpty) out.add(sec);
    }
    return out.toSet().take(5).toList();
  }
}
