import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';

/// Servicio ligero para resolver las rutas locales (y remotas OTA) de íconos de Objetos, Runas,
/// Campeones nuevos y Tiers de Wild Rift (`assets/icons/` + caché OTA).
class WrIconService {
  WrIconService._();
  static final WrIconService instance = WrIconService._();

  static const String _otaManifestPrefsKey = 'wr_icon_manifest_ota_json';

  bool _loaded = false;
  final Map<String, String> _items = {};
  final Map<String, String> _runes = {};
  final Map<String, String> _remoteChampions = {};

  static const Map<String, String> _accentMap = {
    'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a',
    'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
    'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
    'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o',
    'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
    'ñ': 'n', 'ç': 'c',
  };

  static final RegExp _nonAlnumSpaceRe = RegExp(r'[^a-z0-9 ]+');
  static final RegExp _multiSpaceRe = RegExp(r'\s+');
  Future<void>? _loadFuture;

  static String normalizeKey(String raw) {
    final buf = StringBuffer();
    for (final ch in raw.toLowerCase().trim().split('')) {
      buf.write(_accentMap[ch] ?? ch);
    }
    return buf
        .toString()
        .replaceAll(_nonAlnumSpaceRe, ' ')
        .replaceAll(_multiSpaceRe, ' ')
        .trim();
  }

  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loadFuture ??= _loadInternal();
  }

  Future<void> _loadInternal() async {
    try {
      final raw = await rootBundle.loadString('assets/icons/icon_manifest.json');
      final obj = jsonDecode(raw) as Map<String, dynamic>;
      final itemsMap = obj['items'] as Map<String, dynamic>? ?? {};
      for (final e in itemsMap.entries) {
        final key = normalizeKey(e.key);
        if (key.isNotEmpty) {
          _items[key] = 'assets/${e.value}';
        }
      }
      final runesMap = obj['runes'] as Map<String, dynamic>? ?? {};
      for (final e in runesMap.entries) {
        final key = normalizeKey(e.key);
        if (key.isNotEmpty) {
          _runes[key] = 'assets/${e.value}';
        }
      }
    } catch (_) {
      // Fallback silencioso a texto si faltara el manifiesto
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final otaRaw = prefs.getString(_otaManifestPrefsKey);
      if (otaRaw != null && otaRaw.isNotEmpty) {
        applyOtaManifestJson(otaRaw);
      }
    } catch (_) {}
    _loaded = true;
  }

  /// Aplica un manifiesto de íconos OTA (nuevos objetos/runas/campeones descargados por parche).
  void applyOtaManifestJson(String rawJson) {
    try {
      final obj = jsonDecode(rawJson) as Map<String, dynamic>;
      String toFullUrl(String path) {
        final trimmed = path.trim();
        if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
          return trimmed;
        }
        return AppConfig.apiUri(trimmed).toString();
      }

      final itemsMap = obj['items'] as Map<String, dynamic>? ?? {};
      for (final e in itemsMap.entries) {
        final key = normalizeKey(e.key);
        if (key.isNotEmpty && !_items.containsKey(key)) {
          _items[key] = toFullUrl(e.value.toString());
        }
      }
      final runesMap = obj['runes'] as Map<String, dynamic>? ?? {};
      for (final e in runesMap.entries) {
        final key = normalizeKey(e.key);
        if (key.isNotEmpty && !_runes.containsKey(key)) {
          _runes[key] = toFullUrl(e.value.toString());
        }
      }
      final champsMap = obj['champions'] as Map<String, dynamic>? ?? {};
      for (final e in champsMap.entries) {
        final key = normalizeKey(e.key);
        if (key.isNotEmpty) {
          _remoteChampions[key] = toFullUrl(e.value.toString());
        }
      }
    } catch (_) {}
  }

  Future<void> saveOtaManifestJson(String rawJson) async {
    applyOtaManifestJson(rawJson);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_otaManifestPrefsKey, rawJson);
    } catch (_) {}
  }

  /// Devuelve URL remota OTA de un campeón nuevo si no existe todavía en `assets/champions/`.
  String? championRemoteUrl(String champName) {
    final key = normalizeKey(champName);
    if (key.isEmpty) return null;
    return _remoteChampions[key];
  }

  /// Renderiza un ícono ya sea desde `assets/` (offline) o desde URL remota OTA (`https://...`).
  static Widget buildIconWidget(
    String? source, {
    required Widget fallback,
    BoxFit fit = BoxFit.cover,
  }) {
    if (source == null || source.isEmpty) return fallback;
    if (source.startsWith('http://') || source.startsWith('https://')) {
      return Image.network(
        source,
        fit: fit,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    return Image.asset(
      source,
      fit: fit,
      errorBuilder: (_, _, _) => fallback,
    );
  }

  String? _find(Map<String, String> map, String rawName) {
    final key = normalizeKey(rawName);
    if (key.isEmpty) return null;
    if (map.containsKey(key)) return map[key];
    // Alias bidireccionales entre nombres de LoL PC / wr_vectors.json y claves reales de icon_manifest.json
    const aliases = {
      'botas blindadas': 'grebas de metal',
      'cota de espinas': 'malla de espinas',
      'placa del hombre muerto': 'coraza del muerto',
      'corazon helado': 'corazon de hielo',
      'recordatorio mortal': 'recordatorio letal',
      'tridente oceanico': 'tridente de oceanida',
      'velo de la banshee': 'velo del hada de la muerte',
      'rostro espiritual': 'rookern kaenico',
      'creador de grietas': 'creagrietas',
      'fuerza de la trinidad': 'fuerza de trinidad',
      'ultimo suspiro': 'ultimas palabras',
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

  /// Extrae texto después del primer ':' (evita romper nombres como "Leyenda: Presteza").
  static String _afterFirstColon(String raw) {
    final idx = raw.indexOf(':');
    if (idx < 0) return raw.trim();
    return raw.substring(idx + 1).trim();
  }

  /// Extrae el nombre de la rama antes del primer ':' (ej. "Precisión", "Valor", "Dominación", "Inspiración").
  static String _beforeFirstColon(String raw) {
    final idx = raw.indexOf(':');
    if (idx < 0) return '';
    return raw.substring(0, idx).trim();
  }

  /// Parsea una página completa de runas de Wild Rift (1 Clave + 3 Primarias + 1 Secundaria)
  /// conservando la rama de cada bloque para colorear y etiquetar correctamente en la UI.
  static ParsedRunePage parseRunePage(String fullRunes) {
    final parts = fullRunes.split('|').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) {
      return const ParsedRunePage(
        keystone: '',
        primaryTree: '',
        primaryRunes: [],
        secondaryTree: '',
        secondaryRune: '',
      );
    }

    final keystone = _afterFirstColon(parts[0]);
    var primaryTree = '';
    final primaryRunes = <String>[];
    if (parts.length >= 2) {
      primaryTree = _beforeFirstColon(parts[1]);
      final primBody = _afterFirstColon(parts[1]);
      for (final p in primBody.split(',')) {
        final t = p.trim();
        if (t.isNotEmpty) primaryRunes.add(t);
      }
    }

    var secondaryTree = '';
    var secondaryRune = '';
    if (parts.length >= 3) {
      secondaryTree = _beforeFirstColon(parts[2]);
      secondaryRune = _afterFirstColon(parts[2]);
    }

    return ParsedRunePage(
      keystone: keystone,
      primaryTree: primaryTree,
      primaryRunes: primaryRunes,
      secondaryTree: secondaryTree,
      secondaryRune: secondaryRune,
    );
  }

  /// Separa la cadena de runas de `wr_vectors.json` en los 5 nombres individuales
  /// (1 Runa Clave + 3 Rama Principal + 1 Rama Secundaria).
  static List<String> parseRuneNames(String fullRunes) {
    final page = parseRunePage(fullRunes);
    return page.allRunes;
  }
}

/// Estructura parseada de una página completa de 5 runas de Wild Rift.
class ParsedRunePage {
  final String keystone;
  final String primaryTree;
  final List<String> primaryRunes;
  final String secondaryTree;
  final String secondaryRune;

  const ParsedRunePage({
    required this.keystone,
    required this.primaryTree,
    required this.primaryRunes,
    required this.secondaryTree,
    required this.secondaryRune,
  });

  List<String> get allRunes {
    final out = <String>[];
    if (keystone.isNotEmpty) out.add(keystone);
    out.addAll(primaryRunes);
    if (secondaryRune.isNotEmpty) out.add(secondaryRune);
    return out.toSet().take(5).toList();
  }
}
