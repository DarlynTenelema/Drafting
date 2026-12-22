import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import 'v4_knowledge_sync_service.dart';
import 'wr_icon_service.dart';

/// Opción concreta de runas + objetos core para un rol/estilo de juego.
class WrBuildOption {
  final String label;
  final String runes;
  final List<String> items;

  const WrBuildOption({
    required this.label,
    required this.runes,
    required this.items,
  });
}

/// Información táctica completa de un campeón de Wild Rift (100% offline, < 1 ms).
class WrChampionData {
  final String name;
  final List<String> roles;
  final List<int> vec;
  final Set<String> tags;
  final String runes;
  final List<String> items;
  /// Curva de poder [Temprano, Medio, Tardío]: 1=Rojo (Débil), 2=Amarillo (Medio), 3=Verde (Fuerte).
  final List<int> powerCurve;
  /// Opciones de runas y objetos agrupadas por rol ('Baron', 'Jungle', 'Mid', 'Dragon', 'Support').
  final Map<String, List<WrBuildOption>> roleBuilds;
  /// Metadatos tácticos V4 (`champions/index.json`).
  final String archetype;
  final String rangeType;
  final int dragonBaronDps;
  final int turretShred;

  const WrChampionData({
    required this.name,
    required this.roles,
    required this.vec,
    required this.tags,
    required this.runes,
    required this.items,
    this.powerCurve = const [2, 2, 2],
    this.roleBuilds = const {},
    this.archetype = '',
    this.rangeType = 'melee',
    this.dragonBaronDps = 2,
    this.turretShred = 2,
  });

  /// Devuelve las opciones de build/runas para un rol concreto (con fallback seguro).
  List<WrBuildOption> optionsForRole(String? role) {
    if (role != null && roleBuilds.containsKey(role) && roleBuilds[role]!.isNotEmpty) {
      return roleBuilds[role]!;
    }
    if (roles.isNotEmpty) {
      final first = roleBuilds[roles.first];
      if (first != null && first.isNotEmpty) return first;
    }
    return [
      WrBuildOption(label: 'Estándar', runes: runes, items: items),
    ];
  }

  // Índices del vector de 16 dimensiones
  static const int ad = 0;
  static const int ap = 1;
  static const int tank = 2;
  static const int cc = 3;
  static const int engage = 4;
  static const int peel = 5;
  static const int mobility = 6;
  static const int burst = 7;
  static const int antiTank = 8;
  static const int blindSafe = 9;
  static const int pokeRange = 10;
  static const int earlyLane = 11;
  static const int lateScaling = 12;
  static const int sustainHeal = 13;
  static const int shieldHeavy = 14;
  static const int antiDashZone = 15;

  String get damageTypeLabel {
    final adVal = vec[ad];
    final apVal = vec[ap];
    if (adVal >= 2 && apVal >= 2) return 'Daño Híbrido (Físico + Mágico)';
    if (apVal > adVal) return 'Daño Mágico (AP)';
    if (adVal > apVal) return 'Daño Físico (AD)';
    return 'Utilidad / Tanque';
  }

  /// Etiquetas claras en español sencillo (sin jerga difícil para jugadores nuevos).
  List<String> get plainStrengths {
    final result = <String>[];
    if (vec[tank] >= 3) result.add('Muy resistente (Tanque)');
    if (vec[cc] >= 3) result.add('Mucho aturdimiento / control');
    if (vec[engage] >= 3) result.add('Bueno para iniciar peleas');
    if (vec[peel] >= 3) result.add('Protege muy bien a tus aliados');
    if (vec[mobility] >= 3) result.add('Muy ágil / difícil de atrapar');
    if (vec[burst] >= 3) result.add('Elimina rápido a enemigos frágiles');
    if (vec[antiTank] >= 3) result.add('Derrite tanques enemigos');
    if (vec[pokeRange] >= 3) result.add('Desgasta a larga distancia');
    if (vec[earlyLane] >= 3) result.add('Muy fuerte al inicio de la partida');
    if (vec[lateScaling] >= 3) result.add('Se vuelve imparable en partida larga');
    if (vec[sustainHeal] >= 3) result.add('Se cura mucho en pelea');
    if (vec[shieldHeavy] >= 3) result.add('Aporta muchos escudos');
    if (vec[antiDashZone] >= 3) result.add('Frena enemigos que saltan mucho');
    if (vec[blindSafe] >= 3) result.add('Seguro para elegir primero');
    if (result.isEmpty) result.add('Campeón equilibrado');
    return result.take(4).toList();
  }

  /// Runas separadas en lista limpia para mostrar visualmente.
  List<String> get runeParts =>
      runes.split('|').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
}

/// Ficha enriquecida de un campeón para la pantalla de Builds, Runas, Counters y Combos.
class WrChampionProfile {
  final WrChampionData data;
  final String selectedRole;
  final List<WrBuildOption> buildOptions;
  final List<String> strongAgainst;
  final List<String> weakAgainst;
  final List<String> bestCombos;
  final String antiHealItem;
  final String antiShieldItem;

  const WrChampionProfile({
    required this.data,
    required this.selectedRole,
    required this.buildOptions,
    required this.strongAgainst,
    required this.weakAgainst,
    required this.bestCombos,
    required this.antiHealItem,
    required this.antiShieldItem,
  });
}

/// Recomendación individual de pick en el Draft Manual.
class ManualPickRecommendation {
  final String name;
  final double score;
  final String runes;
  final List<String> items;
  final List<String> reasons;
  final List<String> comboAllies;
  final bool isFromPool;

  const ManualPickRecommendation({
    required this.name,
    required this.score,
    required this.runes,
    required this.items,
    required this.reasons,
    required this.comboAllies,
    this.isFromPool = false,
  });
}

/// Resultado instantáneo del Analizador de Draft Manual (0 permisos, < 1 ms).
class ManualDraftResult {
  final String role;
  final List<String> allies;
  final List<String> enemies;
  final List<ManualPickRecommendation> top3;
  final ManualPickRecommendation? otpEvaluation;
  final bool needAntiHeal;
  final bool needAntiShield;
  final String simpleGamePlan;
  final int allyAdvantagePct;
  final double latencyMs;

  const ManualDraftResult({
    required this.role,
    required this.allies,
    required this.enemies,
    required this.top3,
    required this.otpEvaluation,
    required this.needAntiHeal,
    required this.needAntiShield,
    required this.simpleGamePlan,
    required this.allyAdvantagePct,
    required this.latencyMs,
  });

  /// Genera un resumen limpio y atractivo listo para compartir en WhatsApp o grupos de Facebook.
  String buildShareText() {
    final buf = StringBuffer();
    buf.writeln('⚡ ANÁLISIS DE DRAFT · WILD RIFT (Drafting)');
    buf.writeln('🎯 Línea: ${WrMathEngineService.laneDisplayName(role)}');
    if (allies.isNotEmpty) buf.writeln('🔵 Aliados: ${allies.join(', ')}');
    if (enemies.isNotEmpty) buf.writeln('🔴 Enemigos: ${enemies.join(', ')}');
    buf.writeln('');
    if (top3.isNotEmpty) {
      final best = top3.first;
      buf.writeln('🏆 Mejor Pick: ${best.name}');
      if (best.reasons.isNotEmpty) {
        buf.writeln('• Por qué: ${best.reasons.first}');
      }
      buf.writeln('• Runas: ${best.runes}');
      buf.writeln('• Build: ${best.items.join(' → ')}');
      if (top3.length > 1) {
        final alts = top3.skip(1).map((e) => e.name).join(' / ');
        buf.writeln('• Alternativas: $alts');
      }
    }
    if (needAntiHeal) {
      buf.writeln('⚠️ Alerta: El equipo enemigo se cura mucho (compra Cortacuras).');
    }
    if (needAntiShield) {
      buf.writeln('⚠️ Alerta: El equipo enemigo tiene muchos escudos (compra Antiescudos).');
    }
    buf.writeln('');
    buf.writeln('💡 Plan: $simpleGamePlan');
    buf.writeln('📱 Hecho con Drafting (Play Store · 100% Seguro)');
    return buf.toString();
  }
}

/// Motor Matemático de Wild Rift en Dart puro (portado de `DraftMathEngine.kt`).
/// Corre en < 1 ms, 0 MB de modelos LLM, 0 permisos y 100% offline.
class WrMathEngineService {
  WrMathEngineService._();
  static final WrMathEngineService instance = WrMathEngineService._();

  bool _loaded = false;
  bool _v4Loaded = false;
  bool _otaSyncInFlight = false;
  bool _v4ListenerAttached = false;
  String _patchVersion = '';
  Map<String, dynamic> _v4PatchMeta = const {};
  Map<String, dynamic> _v4WorldObjectives = const {};
  final Map<String, Map<String, dynamic>> _v4ItemsByNorm = {};
  final Map<String, Map<String, dynamic>> _v4RunesByNorm = {};
  final Map<String, Map<String, dynamic>> _v4SpellsByNorm = {};
  final List<Map<String, dynamic>> _v4NewItems = [];
  final List<Map<String, dynamic>> _v4NewRunes = [];
  final ValueNotifier<int> otaRevision = ValueNotifier<int>(0);

  static const String _otaVectorsKey = 'wr_vectors_ota_json';
  static const String _otaShaKey = 'wr_vectors_ota_sha256';
  static const String _otaLastCheckMsKey = 'wr_vectors_ota_last_check_ms';
  static const Duration _otaCheckInterval = Duration(hours: 6);

  String get patchVersion => _patchVersion;
  final Map<String, List<String>> _lanes = {};
  final Map<String, WrChampionData> _champions = {};
  final Map<String, String> _lookup = {};
  List<List<double>> _wCnt = [];
  List<List<double>> _wSyn = [];
  final Map<String, Set<String>> _hardCounters = {};
  final Map<String, Set<String>> _duos = {};
  final Map<String, String> _situationalItems = {
    'anti_heal_ad': 'Recordatorio letal',
    'anti_heal_ap': 'Morellonomicón',
    'anti_heal_tank': 'Malla de espinas',
    'anti_shield_ad': 'Colmillo de serpiente',
    'anti_shield_ap': 'Tridente de oceánida',
  };

  static const List<String> orderedLanes = [
    'Baron',
    'Jungle',
    'Mid',
    'Dragon',
    'Support',
  ];

  static String laneDisplayName(String lane) {
    switch (lane) {
      case 'Baron':
        return 'Barón (Top)';
      case 'Jungle':
        return 'Jungla';
      case 'Mid':
        return 'Mid';
      case 'Dragon':
        return 'Dragón (ADC)';
      case 'Support':
        return 'Soporte';
      default:
        return lane;
    }
  }

  static String laneShortName(String lane) {
    switch (lane) {
      case 'Baron':
        return 'Barón';
      case 'Jungle':
        return 'Jungla';
      case 'Mid':
        return 'Mid';
      case 'Dragon':
        return 'ADC';
      case 'Support':
        return 'Soporte';
      default:
        return lane;
    }
  }

  static String _norm(String text) {
    var s = text.toLowerCase().trim();
    const accents = {
      'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a',
      'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
      'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
      'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o',
      'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
      'ñ': 'n', 'ç': 'c',
    };
    accents.forEach((k, v) => s = s.replaceAll(k, v));
    return s.replaceAll("'", '').replaceAll('.', '').replaceAll(' ', '');
  }

  Future<void>? _loadFuture;

  Future<void> ensureLoaded() {
    if (_loaded) {
      unawaited(V4KnowledgeSyncService.instance.syncIfDue());
      if (!_v4Loaded) {
        unawaited(syncOtaInBackground());
      }
      return Future.value();
    }
    return _loadFuture ??= _loadInternal();
  }

  Future<void> _loadInternal() async {
    if (!_v4ListenerAttached) {
      _v4ListenerAttached = true;
      V4KnowledgeSyncService.instance.syncRevision.addListener(_onV4OtaSynced);
    }

    // 1. Fuente primaria: Árbol V4.1 (filesDir/v4_knowledge/ OTA -> fallback assets/v4/)
    final loadedV4 = await _loadFromV4Tree();
    _v4Loaded = loadedV4;

    // 2. Fallback legado: wr_vectors.json (solo si V4.1 no estuviera disponible)
    if (!loadedV4) {
      bool loadedFromOta = false;
      try {
        final prefs = await SharedPreferences.getInstance();
        final cachedOta = prefs.getString(_otaVectorsKey);
        if (cachedOta != null && cachedOta.length > 5000) {
          loadedFromOta = _parseAndApplyVectors(cachedOta);
        }
      } catch (_) {
        loadedFromOta = false;
      }
      if (!loadedFromOta) {
        final raw = await rootBundle.loadString('assets/data/wr_vectors.json');
        _parseAndApplyVectors(raw);
      }
    }

    _loaded = true;
    unawaited(V4KnowledgeSyncService.instance.syncIfDue());
    if (!_v4Loaded) {
      unawaited(syncOtaInBackground());
    }
  }

  void _onV4OtaSynced() {
    unawaited(_reloadFromV4AndNotify());
  }

  Future<void> _reloadFromV4AndNotify() async {
    final ok = await _loadFromV4Tree();
    if (ok) {
      otaRevision.value++;
    }
  }

  Future<Map<String, dynamic>?> _readV4Json(String relPath) async {
    final otaDoc = await V4KnowledgeSyncService.instance.readLocalJson(relPath);
    if (otaDoc != null) return otaDoc;
    try {
      final raw = await rootBundle.loadString('assets/v4/$relPath');
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _loadFromV4Tree() async {
    try {
      final champsDoc = await _readV4Json('champions/index.json');
      final synDoc = await _readV4Json('core/synergies_counters.json');
      if (champsDoc == null || synDoc == null) return false;

      final champsMap = champsDoc['champions'] as Map<String, dynamic>? ?? {};
      if (champsMap.length < 100) return false;

      // Cargar builds OTP por línea (baron, jungle, mid, dragon, support)
      final otpByLane = <String, Map<String, dynamic>>{};
      for (final lane in orderedLanes) {
        final doc = await _readV4Json('champions/otp_builds/${lane.toLowerCase()}.json');
        otpByLane[lane] = (doc?['champions'] as Map<String, dynamic>?) ?? const {};
      }

      _v4PatchMeta = (await _readV4Json('world/patch_meta.json')) ?? const {};
      _v4WorldObjectives = (await _readV4Json('world/objectives_monsters.json')) ?? const {};

      // Cargar catálogos vivos V4 (objetos, botas Nv. 3, runas clave/menores, hechizos)
      // para filtrar ítems retirados en Libro y enriquecer el contexto de Aureon Chat.
      _v4ItemsByNorm.clear();
      _v4RunesByNorm.clear();
      _v4SpellsByNorm.clear();
      _v4NewItems.clear();
      _v4NewRunes.clear();

      bool isNewFlag(Map<String, dynamic> m) {
        if (m['is_new'] == true) return true;
        final ps = m['patch_status'];
        return ps is Map && ps['is_new'] == true;
      }

      final taxonomyDoc = await _readV4Json('core/taxonomy.json');
      final itemBranches = (taxonomyDoc?['item_branches'] as Map<String, dynamic>?) ?? const {};
      for (final entry in itemBranches.entries) {
        final rel = entry.value.toString();
        if (rel.isEmpty) continue;
        final doc = await _readV4Json(rel);
        final list = (doc?['upgraded_items'] ?? doc?['tier3_boots']) as List<dynamic>? ?? const [];
        for (final rawItem in list) {
          if (rawItem is! Map<String, dynamic>) continue;
          final name = (rawItem['name'] ?? '').toString().trim();
          final nk = _norm(name);
          if (nk.isEmpty) continue;
          _v4ItemsByNorm[nk] = rawItem;
          if (isNewFlag(rawItem)) _v4NewItems.add(rawItem);
        }
      }

      final ksDoc = await _readV4Json('catalog/runes/keystones.json');
      for (final rawKs in (ksDoc?['keystones'] as List<dynamic>? ?? const [])) {
        if (rawKs is! Map<String, dynamic>) continue;
        final name = (rawKs['name'] ?? '').toString().trim();
        final nk = _norm(name);
        if (nk.isEmpty) continue;
        _v4RunesByNorm[nk] = rawKs;
        if (isNewFlag(rawKs)) _v4NewRunes.add(rawKs);
      }

      final minorDoc = await _readV4Json('catalog/runes/minor_trees.json');
      final trees = (minorDoc?['trees'] as Map<String, dynamic>?) ?? const {};
      trees.forEach((treeName, slotsVal) {
        if (slotsVal is! Map<String, dynamic>) return;
        slotsVal.forEach((slotName, arrVal) {
          if (arrVal is! List) return;
          for (final rawR in arrVal) {
            if (rawR is! Map<String, dynamic>) continue;
            final name = (rawR['name'] ?? '').toString().trim();
            final nk = _norm(name);
            if (nk.isEmpty) continue;
            final enriched = Map<String, dynamic>.from(rawR)..['tree'] = treeName..['slot'] = slotName;
            _v4RunesByNorm[nk] = enriched;
            if (isNewFlag(rawR)) _v4NewRunes.add(enriched);
          }
        });
      });

      final spellsDoc = await _readV4Json('catalog/spells.json');
      for (final rawSp in (spellsDoc?['spells'] as List<dynamic>? ?? const [])) {
        if (rawSp is! Map<String, dynamic>) continue;
        final name = (rawSp['name'] ?? '').toString().trim();
        final nk = _norm(name);
        if (nk.isNotEmpty) _v4SpellsByNorm[nk] = rawSp;
      }

      List<String> filterActiveItems(List<String> rawList) {
        if (_v4ItemsByNorm.isEmpty) return rawList;
        final filtered = rawList.where((it) => _v4ItemsByNorm.containsKey(_norm(it))).toList();
        return filtered.isNotEmpty ? filtered : rawList;
      }

      _patchVersion = (champsDoc['patch'] ?? '7.3h').toString();
      _wCnt = (synDoc['w_cnt'] as List<dynamic>? ?? [])
          .map((row) => (row as List<dynamic>).map((v) => (v as num).toDouble()).toList())
          .toList();
      _wSyn = (synDoc['w_syn'] as List<dynamic>? ?? [])
          .map((row) => (row as List<dynamic>).map((v) => (v as num).toDouble()).toList())
          .toList();

      _hardCounters.clear();
      final hcMap = synDoc['hard_counters'] as Map<String, dynamic>? ?? {};
      hcMap.forEach((k, v) {
        _hardCounters[k] = (v as List<dynamic>).map((e) => e.toString()).toSet();
      });

      _duos.clear();
      final duosMap = synDoc['duos'] as Map<String, dynamic>? ?? {};
      duosMap.forEach((k, v) {
        _duos[k] = (v as List<dynamic>).map((e) => e.toString()).toSet();
      });

      _lanes.clear();
      final lanesMap = synDoc['lanes'] as Map<String, dynamic>? ?? {};
      lanesMap.forEach((k, v) {
        _lanes[k] = (v as List<dynamic>).map((e) => e.toString()).toList();
      });

      _champions.clear();
      _lookup.clear();
      champsMap.forEach((champName, value) {
        final c = value as Map<String, dynamic>;
        final roles = (c['roles'] as List<dynamic>? ?? []).map((e) => e.toString()).toList();
        final vec = (c['vec'] as List<dynamic>? ?? []).map((e) => (e as num).toInt()).toList();
        final tags = (c['tags'] as List<dynamic>? ?? []).map((e) => e.toString()).toSet();
        final pcRaw = (c['power_curve'] as List<dynamic>? ?? [2, 2, 2])
            .map((e) => (e as num).toInt())
            .toList();
        final powerCurve = pcRaw.length == 3 ? pcRaw : const [2, 2, 2];
        final defaultRunes = (c['default_runes'] ?? '').toString();
        final defaultItems = filterActiveItems(
          (c['default_items'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
        );

        final roleBuilds = <String, List<WrBuildOption>>{};
        for (final lane in roles) {
          final laneEntry = otpByLane[lane]?[champName] as Map<String, dynamic>?;
          final buildsRaw = laneEntry?['builds'] as List<dynamic>? ?? const [];
          final opts = <WrBuildOption>[];
          for (final b in buildsRaw) {
            if (b is! Map<String, dynamic>) continue;
            final label = (b['label'] ?? 'Estándar').toString();
            final r = (b['runes'] ?? defaultRunes).toString();
            final items = filterActiveItems(
              ((b['core_items'] ?? b['items']) as List<dynamic>? ?? defaultItems)
                  .map((e) => e.toString())
                  .toList(),
            );
            if (r.isNotEmpty || items.isNotEmpty) {
              opts.add(WrBuildOption(label: label, runes: r, items: items));
            }
          }
          if (opts.isNotEmpty) {
            roleBuilds[lane] = opts;
          }
          // Garantizar que cualquier campeón nuevo aparezca en sus líneas de Libro/Laboratorio
          final laneList = _lanes.putIfAbsent(lane, () => <String>[]);
          if (!laneList.contains(champName)) {
            laneList.add(champName);
          }
        }

        final archetype = (c['archetype'] ?? '').toString().trim().toLowerCase();
        final rangeType = (c['range_type'] ?? 'melee').toString().trim().toLowerCase();
        final objProf = c['objective_profile'] as Map<String, dynamic>?;
        final dragonBaronDps = (objProf?['dragon_baron_dps'] as num?)?.toInt() ?? 2;
        final turretShred = (objProf?['turret_shred'] as num?)?.toInt() ?? 2;

        _champions[champName] = WrChampionData(
          name: champName,
          roles: roles,
          vec: vec.length == 16 ? vec : List<int>.filled(16, 0),
          tags: tags,
          runes: defaultRunes,
          items: defaultItems,
          powerCurve: powerCurve,
          roleBuilds: roleBuilds,
          archetype: archetype,
          rangeType: rangeType,
          dragonBaronDps: dragonBaronDps,
          turretShred: turretShred,
        );
        _lookup[_norm(champName)] = champName;
        for (final alias in (c['aliases'] as List<dynamic>? ?? const [])) {
          final normAlias = _norm(alias.toString());
          if (normAlias.isNotEmpty) {
            _lookup[normAlias] = champName;
          }
        }
      });

      return _champions.isNotEmpty;
    } catch (e) {
      debugPrint('[WrMathEngineService] Fallback desde V4: $e');
      return false;
    }
  }

  /// Extrae hasta `maxCount` campeones mencionados en un mensaje usando el catálogo vivo V4.
  List<String> extractMentionedChampions(String userMessage, {int maxCount = 3}) {
    if (!_loaded || _champions.isEmpty) return const [];
    final normMsg = _norm(userMessage);
    if (normMsg.isEmpty) return const [];
    final matched = <String>[];
    for (final name in _champions.keys) {
      if (matched.length >= maxCount) break;
      final nk = _norm(name);
      if (nk.length >= 3 && normMsg.contains(nk)) {
        matched.add(name);
      }
    }
    return matched;
  }

  /// Detecta si la pregunta del usuario en Chat apunta a una amenaza específica para V4ReasoningEngine.
  String? detectFocusThreatFromMessage(String userMessage) {
    final lower = userMessage.toLowerCase();
    if (lower.contains('tanque') || lower.contains('tank') || lower.contains('armadura')) return 'heavy_tank';
    if (lower.contains('cura') || lower.contains('heal') || lower.contains('sustain')) return 'heavy_heal';
    if (lower.contains('escudo') || lower.contains('shield')) return 'heavy_shield';
    if (lower.contains('mago') || lower.contains('ap ') || lower.contains('magico') || lower.contains('mágico')) return 'heavy_ap';
    if (lower.contains('ad ') || lower.contains('fisico') || lower.contains('físico')) return 'heavy_ad';
    if (lower.contains('cc') || lower.contains('stun') || lower.contains('aturd')) return 'heavy_cc';
    if (lower.contains('burst') || lower.contains('asesino') || lower.contains('one shot')) return 'heavy_burst';
    return null;
  }

  /// Construye un bloque compacto de hechos verificados V4.1 (campeones vivos, objetos, runas,
  /// novedades del parche, Dragones/Nashor/Torres/Meta) para inyectar a Aureon Coach.
  String buildV4ContextSummaryForCoach(
    String userMessage, {
    String? focusChampion,
    Map<String, dynamic>? v4ReasoningResult,
  }) {
    if (!_loaded || _champions.isEmpty) return '';
    final normMsg = _norm(userMessage);
    final matched = <String>[];
    if (focusChampion != null && _champions.containsKey(focusChampion)) {
      matched.add(focusChampion);
    }
    for (final name in extractMentionedChampions(userMessage, maxCount: 3)) {
      if (!matched.contains(name) && matched.length < 3) {
        matched.add(name);
      }
    }

    // Detectar objetos, runas o hechizos concretos mencionados en la pregunta
    final matchedItems = <Map<String, dynamic>>[];
    for (final entry in _v4ItemsByNorm.entries) {
      if (matchedItems.length >= 3) break;
      if (entry.key.length >= 5 && normMsg.contains(entry.key)) {
        matchedItems.add(entry.value);
      }
    }
    final matchedRunes = <Map<String, dynamic>>[];
    for (final entry in _v4RunesByNorm.entries) {
      if (matchedRunes.length >= 3) break;
      if (entry.key.length >= 5 && normMsg.contains(entry.key)) {
        matchedRunes.add(entry.value);
      }
    }
    final matchedSpells = <Map<String, dynamic>>[];
    for (final entry in _v4SpellsByNorm.entries) {
      if (matchedSpells.length >= 2) break;
      if (entry.key.length >= 5 && normMsg.contains(entry.key)) {
        matchedSpells.add(entry.value);
      }
    }

    final lowerMsg = userMessage.toLowerCase();
    final asksWorld = lowerMsg.contains('dragon') ||
        lowerMsg.contains('dragón') ||
        lowerMsg.contains('baron') ||
        lowerMsg.contains('barón') ||
        lowerMsg.contains('nashor') ||
        lowerMsg.contains('heraldo') ||
        lowerMsg.contains('torre') ||
        lowerMsg.contains('placa') ||
        lowerMsg.contains('objetivo') ||
        lowerMsg.contains('meta') ||
        lowerMsg.contains('parche');
    final asksPatchNews = lowerMsg.contains('nuevo') ||
        lowerMsg.contains('nueva') ||
        lowerMsg.contains('nuevos') ||
        lowerMsg.contains('nuevas') ||
        lowerMsg.contains('cambio') ||
        lowerMsg.contains('parche') ||
        lowerMsg.contains('runa') ||
        lowerMsg.contains('objeto') ||
        lowerMsg.contains('item');

    if (matched.isEmpty &&
        matchedItems.isEmpty &&
        matchedRunes.isEmpty &&
        matchedSpells.isEmpty &&
        !asksWorld &&
        !(asksPatchNews && (_v4NewItems.isNotEmpty || _v4NewRunes.isNotEmpty)) &&
        v4ReasoningResult == null) {
      return '';
    }

    final buf = StringBuffer();
    buf.writeln('[CONOCIMIENTO_V4_OFICIAL · Parche $_patchVersion · ${_champions.length} campeones activos]');

    if (v4ReasoningResult != null) {
      final champ = (v4ReasoningResult['champion'] ?? '').toString();
      final role = (v4ReasoningResult['role'] ?? '').toString();
      final boots = (v4ReasoningResult['bootsTier3'] ?? '').toString();
      final spells = (v4ReasoningResult['spells'] as List?)?.join(' + ') ?? '';
      final runes = (v4ReasoningResult['runes'] ?? '').toString();
      final runeSwaps = (v4ReasoningResult['runeSwaps'] as List?)?.join(', ') ?? '';
      final items = ((v4ReasoningResult['items'] as List?) ?? const [])
          .whereType<Map>()
          .map((m) {
            final n = (m['name'] ?? '').toString();
            final isNew = m['isNewDiscovery'] == true ? ' [NUEVO]' : '';
            return '$n$isNew';
          })
          .join(', ');
      buf.writeln('- Análisis V4 en vivo ($champ · $role):');
      if (runes.isNotEmpty) buf.writeln('  Runas V4 verificadas: $runes');
      if (runeSwaps.isNotEmpty) buf.writeln('  Ajustes de runa V4: $runeSwaps');
      if (items.isNotEmpty) buf.writeln('  Build V4 (5 objetos vivos): $items');
      if (boots.isNotEmpty) buf.writeln('  Bota Nivel 3: $boots | Hechizos: $spells');
    }

    for (final name in matched) {
      final c = _champions[name]!;
      final prof = getChampionProfile(name);
      buf.writeln('- $name (${c.roles.join("/")}) | ${c.damageTypeLabel}');
      if (v4ReasoningResult == null || v4ReasoningResult['champion'] != name) {
        buf.writeln('  Runas: ${c.runes}');
        buf.writeln('  Objetos core: ${c.items.join(", ")}');
      }
      if (prof != null) {
        if (prof.strongAgainst.isNotEmpty) {
          buf.writeln('  Fuerte contra: ${prof.strongAgainst.take(4).join(", ")}');
        }
        if (prof.weakAgainst.isNotEmpty) {
          buf.writeln('  Counters rivales: ${prof.weakAgainst.take(4).join(", ")}');
        }
        if (prof.bestCombos.isNotEmpty) {
          buf.writeln('  Mejores aliados: ${prof.bestCombos.take(4).join(", ")}');
        }
      }
    }

    for (final it in matchedItems) {
      final name = (it['name'] ?? '').toString();
      final eff = (it['effect'] ?? it['passive'] ?? '').toString();
      final tags = (it['tags'] as List?)?.take(4).join(', ') ?? '';
      buf.writeln('- Objeto vigente V4 [$name]: tags=($tags)${eff.isNotEmpty ? ' | $eff' : ''}');
    }
    for (final r in matchedRunes) {
      final name = (r['name'] ?? '').toString();
      final tree = (r['tree'] ?? 'Runa Clave').toString();
      final eff = (r['effect'] ?? '').toString();
      buf.writeln('- Runa vigente V4 [$name · $tree]: $eff');
    }
    for (final sp in matchedSpells) {
      final name = (sp['name'] ?? '').toString();
      final eff = (sp['effect'] ?? '').toString();
      buf.writeln('- Hechizo vigente V4 [$name]: $eff');
    }

    if (asksPatchNews && (_v4NewItems.isNotEmpty || _v4NewRunes.isNotEmpty)) {
      if (_v4NewRunes.isNotEmpty) {
        final list = _v4NewRunes.take(4).map((r) => '${r['name']} (${r['effect'] ?? ''})').join(' ; ');
        buf.writeln('- Runas NUEVAS en parche $_patchVersion: $list');
      }
      if (_v4NewItems.isNotEmpty) {
        final list = _v4NewItems.take(4).map((it) => '${it['name']} (${(it['tags'] as List?)?.join(',') ?? ''})').join(' ; ');
        buf.writeln('- Objetos NUEVOS en parche $_patchVersion: $list');
      }
    }

    if (asksWorld && _v4PatchMeta.isNotEmpty) {
      final pace = (_v4PatchMeta['game_pace'] ?? '').toString();
      final prio = (_v4PatchMeta['objective_priority_order'] as List<dynamic>? ?? const [])
          .take(4)
          .join(' > ');
      final rules = (_v4PatchMeta['macro_rules'] as List<dynamic>? ?? const []).take(2);
      buf.writeln('- Meta/Mapa V4: ritmo=$pace | prioridad=$prio');
      for (final r in rules) {
        buf.writeln('  Regla macro: $r');
      }
      final monsters = (_v4WorldObjectives['epic_monsters'] as List<dynamic>? ?? const []);
      for (final m in monsters) {
        if (m is! Map<String, dynamic>) continue;
        final mName = (m['name'] ?? '').toString();
        if (lowerMsg.contains(mName.toLowerCase().split(' ').last)) {
          buf.writeln('  Objetivo $mName: ${m['buff_effect']} (${m['macro_advice']})');
        }
      }
    }
    buf.writeln('REGLA V4: Usa ÚNICAMENTE campeones, runas y objetos vigentes arriba; si algo no figura en el parche $_patchVersion, indícalo sin inventar.');
    return buf.toString().trim();
  }

  /// Verifica en segundo plano (máx. cada 6 h) si hay un nuevo parche OTA en el backend
  /// sin bloquear la UI y manteniendo 100% compatibilidad offline.
  Future<void> syncOtaInBackground({bool force = false}) async {
    // Nunca sobrescribir el árbol V4 vivo con el wr_vectors.json legado.
    if (_v4Loaded) return;
    if (_otaSyncInFlight) return;
    _otaSyncInFlight = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!force) {
        final lastMs = prefs.getInt(_otaLastCheckMsKey) ?? 0;
        final elapsed = DateTime.now().millisecondsSinceEpoch - lastMs;
        if (elapsed < _otaCheckInterval.inMilliseconds) {
          return;
        }
      }
      await prefs.setInt(_otaLastCheckMsKey, DateTime.now().millisecondsSinceEpoch);

      final metaRes = await http
          .get(AppConfig.apiUri('/wr-data/meta'))
          .timeout(const Duration(seconds: 6));
      if (metaRes.statusCode != 200) return;

      final meta = jsonDecode(metaRes.body) as Map<String, dynamic>;
      if (meta['available'] != true) return;
      final remoteSha = (meta['sha256'] ?? '').toString().trim();
      final localSha = prefs.getString(_otaShaKey) ?? '';
      if (remoteSha.isEmpty || (remoteSha == localSha && !force)) return;

      final vecRes = await http
          .get(AppConfig.apiUri('/wr-data/vectors'))
          .timeout(const Duration(seconds: 10));
      if (vecRes.statusCode != 200 || vecRes.body.length < 5000) return;

      if (_parseAndApplyVectors(vecRes.body)) {
        await prefs.setString(_otaVectorsKey, vecRes.body);
        await prefs.setString(_otaShaKey, remoteSha);

        // Descargar manifiesto de íconos nuevos OTA (si existe)
        try {
          final manRes = await http
              .get(AppConfig.apiUri('/wr-data/icon-manifest'))
              .timeout(const Duration(seconds: 6));
          if (manRes.statusCode == 200 && manRes.body.isNotEmpty) {
            await WrIconService.instance.saveOtaManifestJson(manRes.body);
          }
        } catch (_) {}

        otaRevision.value++;
      }
    } catch (_) {
      // Silencioso: si no hay red o el servidor no ha publicado OTA todavía, sigue offline normal.
    } finally {
      _otaSyncInFlight = false;
    }
  }

  bool _parseAndApplyVectors(String raw) {
    try {
      final root = jsonDecode(raw) as Map<String, dynamic>;
      final champsMap = root['champions'] as Map<String, dynamic>? ?? {};
      if (champsMap.length < 100) return false;

      _patchVersion = (root['version'] ?? '').toString();
      _wCnt = (root['w_cnt'] as List<dynamic>? ?? [])
          .map((row) => (row as List<dynamic>).map((v) => (v as num).toDouble()).toList())
          .toList();
      _wSyn = (root['w_syn'] as List<dynamic>? ?? [])
          .map((row) => (row as List<dynamic>).map((v) => (v as num).toDouble()).toList())
          .toList();

      _hardCounters.clear();
      final hcMap = root['hard_counters'] as Map<String, dynamic>? ?? {};
      hcMap.forEach((k, v) {
        _hardCounters[k] = (v as List<dynamic>).map((e) => e.toString()).toSet();
      });

      _duos.clear();
      final duosMap = root['duos'] as Map<String, dynamic>? ?? {};
      duosMap.forEach((k, v) {
        _duos[k] = (v as List<dynamic>).map((e) => e.toString()).toSet();
      });

      final sitMap = root['situational_items'] as Map<String, dynamic>? ?? {};
      sitMap.forEach((k, v) {
        _situationalItems[k] = v.toString();
      });

      _lanes.clear();
      final lanesMap = root['lanes'] as Map<String, dynamic>? ?? {};
      lanesMap.forEach((k, v) {
        _lanes[k] = (v as List<dynamic>).map((e) => e.toString()).toList();
      });

      _champions.clear();
      _lookup.clear();
      champsMap.forEach((name, value) {
        final obj = value as Map<String, dynamic>;
        final roles = (obj['roles'] as List<dynamic>? ?? []).map((e) => e.toString()).toList();
        final vecRaw = (obj['vec'] as List<dynamic>? ?? []).map((e) => (e as num).toInt()).toList();
        final vec = List<int>.generate(16, (i) => i < vecRaw.length ? vecRaw[i] : 0);
        final tags = (obj['tags'] as List<dynamic>? ?? []).map((e) => e.toString()).toSet();
        final runes = (obj['runes'] ?? '').toString();
        final items = (obj['items'] as List<dynamic>? ?? []).map((e) => e.toString()).toList();
        final pcRaw = (obj['power_curve'] as List<dynamic>? ?? []).map((e) => (e as num).toInt()).toList();
        final powerCurve = pcRaw.length == 3
            ? pcRaw.map((v) => v.clamp(1, 3)).toList()
            : const [2, 2, 2];

        final roleBuilds = <String, List<WrBuildOption>>{};
        final rbRaw = obj['role_builds'] as Map<String, dynamic>? ?? {};
        rbRaw.forEach((roleKey, listVal) {
          final opts = <WrBuildOption>[];
          for (final entry in (listVal as List<dynamic>? ?? [])) {
            final m = entry as Map<String, dynamic>;
            final optRunes = (m['runes'] ?? runes).toString();
            final optItems = (m['items'] as List<dynamic>? ?? items).map((e) => e.toString()).toList();
            opts.add(WrBuildOption(
              label: (m['label'] ?? 'Estándar').toString(),
              runes: optRunes,
              items: optItems,
            ));
          }
          if (opts.isNotEmpty) {
            roleBuilds[roleKey] = opts;
          }
        });

        _champions[name] = WrChampionData(
          name: name,
          roles: roles,
          vec: vec,
          tags: tags,
          runes: runes,
          items: items,
          powerCurve: powerCurve,
          roleBuilds: roleBuilds,
        );
        _lookup[_norm(name)] = name;
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  List<WrChampionData> get allChampions {
    final list = _champions.values.toList();
    list.sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  List<WrChampionData> championsForLane(String? lane) {
    if (lane == null || lane.isEmpty || lane == 'Todos') return allChampions;
    final names = _lanes[lane] ?? [];
    final list = <WrChampionData>[];
    for (final n in names) {
      final c = _champions[n];
      if (c != null) list.add(c);
    }
    list.sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  String? resolveChampion(String raw) => _lookup[_norm(raw)];

  double _bilinearDot(List<int> v1, List<List<double>> mat, List<int> v2) {
    if (mat.isEmpty) return 0.0;
    double total = 0.0;
    final n = v1.length < mat.length ? v1.length : mat.length;
    for (int i = 0; i < n; i++) {
      final vi = v1[i];
      if (vi == 0) continue;
      final row = mat[i];
      double s = 0.0;
      for (int j = 0; j < n && j < row.length && j < v2.length; j++) {
        final vj = v2[j];
        if (vj != 0 && row[j] != 0.0) {
          s += row[j] * vj;
        }
      }
      total += vi * s;
    }
    return total;
  }

  String _antiHealFor(WrChampionData c) {
    if (c.vec[WrChampionData.tank] >= 3) {
      return _situationalItems['anti_heal_tank'] ?? 'Malla de espinas';
    }
    if (c.vec[WrChampionData.ap] >= c.vec[WrChampionData.ad]) {
      return _situationalItems['anti_heal_ap'] ?? 'Morellonomicón';
    }
    return _situationalItems['anti_heal_ad'] ?? 'Recordatorio letal';
  }

  String _antiShieldFor(WrChampionData c) {
    if (c.vec[WrChampionData.ap] >= c.vec[WrChampionData.ad]) {
      return _situationalItems['anti_shield_ap'] ?? 'Tridente de oceánida';
    }
    return _situationalItems['anti_shield_ad'] ?? 'Colmillo de serpiente';
  }

  /// Devuelve la ficha completa de Builds, Runas, Counters y Combos de un campeón,
  /// filtrando matchups y opciones de build/runas al rol seleccionado.
  WrChampionProfile? getChampionProfile(String name, {String? role}) {
    final resolved = resolveChampion(name);
    if (resolved == null) return null;
    final champ = _champions[resolved];
    if (champ == null) return null;

    final activeRole = (role != null && champ.roles.contains(role))
        ? role
        : (champ.roles.isNotEmpty ? champ.roles.first : 'Mid');

    final sameRolePool = (_lanes[activeRole] ?? const <String>[]).toSet();
    final buildOptions = champ.optionsForRole(activeRole);

    // 1. Fuerte contra (matchups favorables del MISMO ROL: hard counters primero + ventaja bilineal neta)
    final strongSet = <String>{};
    for (final target in (_hardCounters[resolved] ?? const <String>{})) {
      if (sameRolePool.contains(target) && target != resolved) {
        strongSet.add(target);
      }
    }
    if (strongSet.length < 6) {
      final scored = <MapEntry<String, double>>[];
      for (final otherName in sameRolePool) {
        if (otherName == resolved || strongSet.contains(otherName)) continue;
        final other = _champions[otherName];
        if (other == null) continue;
        // Evitar marcar como "fuerte contra" a un rival que le hace hard counter directo
        if (_hardCounters[otherName]?.contains(resolved) == true) continue;
        final advantage = _bilinearDot(champ.vec, _wCnt, other.vec) -
            0.40 * _bilinearDot(other.vec, _wCnt, champ.vec);
        scored.add(MapEntry(otherName, advantage));
      }
      scored.sort((a, b) => b.value.compareTo(a.value));
      for (final e in scored) {
        if (strongSet.length >= 6) break;
        if (e.value > 0.15) strongSet.add(e.key);
      }
    }
    // Fallback solo si el rol tiene muy pocos resultados positivos
    if (strongSet.length < 4) {
      for (final target in (_hardCounters[resolved] ?? const <String>{})) {
        if (strongSet.length >= 6) break;
        if (target != resolved) strongSet.add(target);
      }
    }

    // 2. Débil contra (matchups desfavorables del MISMO ROL: hard counters inversos + desventaja neta)
    final weakSet = <String>{};
    _hardCounters.forEach((counterName, targets) {
      if (targets.contains(resolved) && sameRolePool.contains(counterName) && counterName != resolved) {
        weakSet.add(counterName);
      }
    });
    if (weakSet.length < 6) {
      final scored = <MapEntry<String, double>>[];
      for (final otherName in sameRolePool) {
        if (otherName == resolved || weakSet.contains(otherName) || strongSet.contains(otherName)) {
          continue;
        }
        final other = _champions[otherName];
        if (other == null) continue;
        if (_hardCounters[resolved]?.contains(otherName) == true) continue;
        final disadvantage = _bilinearDot(other.vec, _wCnt, champ.vec) -
            0.40 * _bilinearDot(champ.vec, _wCnt, other.vec);
        scored.add(MapEntry(otherName, disadvantage));
      }
      scored.sort((a, b) => b.value.compareTo(a.value));
      for (final e in scored) {
        if (weakSet.length >= 6) break;
        if (e.value > 0.15) weakSet.add(e.key);
      }
    }
    if (weakSet.length < 4) {
      _hardCounters.forEach((counterName, targets) {
        if (weakSet.length < 6 && targets.contains(resolved) && counterName != resolved) {
          weakSet.add(counterName);
        }
      });
    }

    // 3. Mejores combos / sinergias (duos verificados + top sinergia bilineal de otros roles)
    final comboSet = <String>{...?_duos[resolved]};
    _duos.forEach((partner, list) {
      if (list.contains(resolved)) comboSet.add(partner);
    });
    if (comboSet.length < 6) {
      final scored = <MapEntry<String, double>>[];
      _champions.forEach((otherName, other) {
        if (otherName == resolved || comboSet.contains(otherName)) return;
        // Preferir aliados que no compitan por la misma línea activa
        final sharesOnlyActiveRole =
            other.roles.length == 1 && other.roles.first == activeRole;
        if (sharesOnlyActiveRole) return;
        final s = _bilinearDot(champ.vec, _wSyn, other.vec);
        if (s > 0.4) scored.add(MapEntry(otherName, s));
      });
      scored.sort((a, b) => b.value.compareTo(a.value));
      for (final e in scored) {
        if (comboSet.length >= 6) break;
        comboSet.add(e.key);
      }
    }

    return WrChampionProfile(
      data: champ,
      selectedRole: activeRole,
      buildOptions: buildOptions,
      strongAgainst: strongSet.take(6).toList(),
      weakAgainst: weakSet.take(6).toList(),
      bestCombos: comboSet.take(6).toList(),
      antiHealItem: _antiHealFor(champ),
      antiShieldItem: _antiShieldFor(champ),
    );
  }

  /// Normalización justa combinando norma L2 y suma total de stats para que campeones
  /// "todoterreno" (Galio, Alistar, Poppy, Shen, Lissandra con suma 23-26) no aplasten por volumen
  /// a especialistas de daño, poke o enchanters (suma 16-20).
  double _vecNormScale(List<int> v) {
    double sumSq = 0.0;
    int sum = 0;
    for (final x in v) {
      sumSq += x * x;
      sum += x;
    }
    if (sumSq <= 0.0 || sum <= 0) return 1.0;
    final l2Factor = math.sqrt(sumSq) / 7.2;
    final sumFactor = sum / 18.5;
    return ((l2Factor * 0.5 + sumFactor * 0.5)).clamp(0.72, 1.75);
  }

  double _normalizedBilinearDot(List<int> v1, List<List<double>> mat, List<int> v2) {
    final raw = _bilinearDot(v1, mat, v2);
    if (raw == 0.0) return 0.0;
    return raw / _vecNormScale(v1);
  }

  /// Clasifica el sub-arquetipo táctico real (usando `archetype` V4 + vector) para ofrecer
  /// 3 estilos genuinamente distintos en las alternativas de cualquier línea.
  String _tacticalArchetypeOf(WrChampionData c) {
    final a = c.archetype;
    if (a.isNotEmpty) {
      if (a == 'warden' || a == 'tank') return 'warden_tank';
      if (a == 'vanguard') return 'vanguard_engage';
      if (a == 'enchanter') return 'enchanter';
      if (a == 'catcher') return 'catcher_pick';
      if (a == 'assassin') return 'assassin';
      if (a == 'burst_mage' || a == 'artillery_mage') return 'burst_poke_mage';
      if (a == 'battle_mage') return 'battle_mage';
      if (a == 'marksman') {
        if (c.vec[WrChampionData.antiTank] >= 3 || c.vec[WrChampionData.lateScaling] >= 3) {
          return 'marksman_hypercarry';
        }
        if (c.vec[WrChampionData.pokeRange] >= 3) return 'marksman_poke';
        return 'marksman_mobile';
      }
      if (a == 'juggernaut') return 'juggernaut';
      if (a == 'skirmisher') return 'skirmisher';
      if (a == 'fighter') return 'bruiser_fighter';
    }
    final adVal = c.vec[WrChampionData.ad];
    final apVal = c.vec[WrChampionData.ap];
    final tankVal = c.vec[WrChampionData.tank];
    final peelVal = c.vec[WrChampionData.peel];
    final burstVal = c.vec[WrChampionData.burst];
    final pokeVal = c.vec[WrChampionData.pokeRange];
    final shieldVal = c.vec[WrChampionData.shieldHeavy];
    final healVal = c.vec[WrChampionData.sustainHeal];

    if (tankVal >= 3 && (peelVal >= 2 || c.vec[WrChampionData.antiDashZone] >= 2)) {
      return 'warden_tank';
    }
    if (tankVal >= 3) return 'vanguard_engage';
    if (shieldVal >= 3 || healVal >= 3) return 'enchanter';
    if (apVal >= 2 && adVal <= 1) return pokeVal >= 3 ? 'burst_poke_mage' : 'battle_mage';
    if (burstVal >= 3 && c.vec[WrChampionData.mobility] >= 2) return 'assassin';
    if (pokeVal >= 3 && adVal >= 2) return 'marksman';
    return 'bruiser_fighter';
  }

  /// Analiza un Draft Manual 5v5 con los 6 pilares de coaching profesional:
  /// 1) Identidad de composición y triángulo pro (Engage > Poke > Peel > Engage)
  /// 2) Curva de poder (Early / Mid / Late)
  /// 3) Checklist de piezas faltantes (Engage, Peel, Anti-Tank, CC anti-reset, AD/AP)
  /// 4) Sinergia 2v2 real por pareja de línea (Bot: ADC↔Supp, Río: Mid↔Jg) + Rival directo 1v1
  /// 5) Control de objetivos y asedio de torres (`objective_profile`)
  /// 6) Normalización justa + diversidad estricta de 3 arquetipos
  ManualDraftResult analyzeManualDraft({
    required String role,
    required List<String> allies,
    required List<String> enemies,
    String? laneRival,
    Map<String, String> alliesByLane = const {},
    List<String> bans = const [],
    List<String> championPool = const [],
    String otp = '',
  }) {
    final sw = Stopwatch()..start();
    final normRole = _lanes.containsKey(role) ? role : 'Mid';

    final cleanAllies = allies.map(resolveChampion).whereType<String>().toList();
    final cleanEnemies = enemies.map(resolveChampion).whereType<String>().toList();
    final cleanRival = (laneRival != null && laneRival.trim().isNotEmpty)
        ? resolveChampion(laneRival)
        : null;
    if (cleanRival != null && !cleanEnemies.contains(cleanRival)) {
      cleanEnemies.insert(0, cleanRival);
    }
    final cleanBans = bans.map(resolveChampion).whereType<String>().toList();
    final cleanPool = championPool.map(resolveChampion).whereType<String>().toSet();
    final cleanOtp = otp.trim().isNotEmpty ? resolveChampion(otp) : null;
    if (cleanOtp != null) cleanPool.add(cleanOtp);

    final excluded = <String>{...cleanAllies, ...cleanEnemies, ...cleanBans};

    // Identificar pareja directa de línea (2v2 Bot o 2v2 Mid-Jungla)
    String? lanePartner;
    double partnerWeight = 1.0;
    String partnerLabel = '';
    if (normRole == 'Dragon') {
      lanePartner = resolveChampion(alliesByLane['Support'] ?? '');
      partnerWeight = 1.85;
      partnerLabel = 'dúo de línea Bot';
    } else if (normRole == 'Support') {
      lanePartner = resolveChampion(alliesByLane['Dragon'] ?? '');
      partnerWeight = 1.85;
      partnerLabel = 'dúo de línea Bot';
    } else if (normRole == 'Mid') {
      lanePartner = resolveChampion(alliesByLane['Jungle'] ?? '');
      partnerWeight = 1.5;
      partnerLabel = '2v2 Mid-Jungla';
    } else if (normRole == 'Jungle') {
      lanePartner = resolveChampion(alliesByLane['Mid'] ?? '');
      partnerWeight = 1.5;
      partnerLabel = '2v2 Jungla-Mid';
    }

    // === PILAR 1 & 2 & 3: Perfil estructural del equipo ENEMIGO ===
    int healScore = 0;
    int shieldScore = 0;
    int enemyTanks = 0;
    int enemyEngageDive = 0;
    int enemyPoke = 0;
    int enemyLate = 0;
    int enemyResetsOrDive = 0;
    for (final e in cleanEnemies) {
      final ec = _champions[e];
      if (ec == null) continue;
      if (ec.vec[WrChampionData.sustainHeal] >= 3 || ec.tags.contains('heavy_heal')) healScore++;
      if (ec.vec[WrChampionData.shieldHeavy] >= 3 || ec.tags.contains('heavy_shield')) shieldScore++;
      if (ec.vec[WrChampionData.tank] >= 2) enemyTanks++;
      if (ec.vec[WrChampionData.engage] >= 2 || (ec.vec[WrChampionData.mobility] >= 3 && ec.vec[WrChampionData.burst] >= 2)) {
        enemyEngageDive++;
      }
      if (ec.vec[WrChampionData.pokeRange] >= 3) enemyPoke++;
      if (ec.powerCurve[2] >= 3 || ec.vec[WrChampionData.lateScaling] >= 3) enemyLate++;
      if (ec.tags.contains('reset_teamfight') || (ec.vec[WrChampionData.mobility] >= 3 && ec.vec[WrChampionData.burst] >= 3)) {
        enemyResetsOrDive++;
      }
    }
    final needAntiHeal = healScore >= 1;
    final needAntiShield = shieldScore >= 2;
    final enemyIsPokeComp = enemyPoke >= 2 && enemyEngageDive <= 1;
    final enemyIsDiveComp = enemyEngageDive >= 2;
    final enemyIsLateComp = enemyLate >= 2;

    // === PILAR 1, 2, 3 & 5: Perfil estructural del equipo ALIADO ===
    int allyAd = 0;
    int allyAp = 0;
    int allyTanks = 0;
    int allyEngage = 0;
    int allyAntiTank = 0;
    int allyWeakEarly = 0;
    int allyLate = 0;
    int allyObjDps = 0;
    int allyTurretShred = 0;
    bool hasImmobileHyperCarry = false;

    for (final a in cleanAllies) {
      final ac = _champions[a];
      if (ac == null) continue;
      if (ac.vec[WrChampionData.ad] >= 2) allyAd++;
      if (ac.vec[WrChampionData.ap] >= 2) allyAp++;
      if (ac.vec[WrChampionData.tank] >= 2) allyTanks++;
      if (ac.vec[WrChampionData.engage] >= 2) allyEngage++;
      if (ac.vec[WrChampionData.antiTank] >= 2) allyAntiTank++;
      if (ac.powerCurve[0] <= 1) allyWeakEarly++;
      if (ac.powerCurve[2] >= 3 || ac.vec[WrChampionData.lateScaling] >= 3) allyLate++;
      allyObjDps += ac.dragonBaronDps;
      allyTurretShred += ac.turretShred;
      if (ac.vec[WrChampionData.lateScaling] >= 3 && ac.vec[WrChampionData.mobility] <= 1 && ac.vec[WrChampionData.tank] == 0) {
        hasImmobileHyperCarry = true;
      }
    }

    final needsEngage = cleanAllies.length >= 2 && allyEngage == 0;
    final needsAntiTank = enemyTanks >= 2 && allyAntiTank == 0;
    final needsEarlyStability = allyWeakEarly >= 2 || allyLate >= 3;
    final needsPeelForCarry = hasImmobileHyperCarry && enemyIsDiveComp;
    final needsObjectiveDps = cleanAllies.length >= 3 && allyObjDps <= 5;
    final needsTurretPressure = cleanAllies.length >= 3 && allyTurretShred <= 5;

    ManualPickRecommendation evaluateCandidate(String name, {bool boostPool = true}) {
      final c = _champions[name]!;
      double score = 0.0;
      final reasons = <String>[];
      final comboAllies = <String>[];

      // 1. Counters vs enemigos (con tope anti-monopolio + peso extra al rival directo de línea)
      double hardCounterAccum = 0.0;
      for (final e in cleanEnemies) {
        final ec = _champions[e];
        if (ec == null) continue;
        final isDirectRival = cleanRival != null && e == cleanRival;
        final laneWeight = isDirectRival ? 1.7 : 1.0;

        final hc = _hardCounters[name]?.contains(e) == true;
        if (hc) {
          if (isDirectRival) {
            score += 4.2;
            reasons.insert(0, 'Counter directo en línea contra $e');
          } else {
            hardCounterAccum += 2.4;
            reasons.add('Contrarresta muy bien a $e');
          }
        }
        final revHc = _hardCounters[e]?.contains(name) == true;
        if (revHc) {
          score -= isDirectRival ? 5.5 : 3.4;
        }

        // Rival de rango/poke fuera de posición (ej. Caitlyn o Vayne en Top)
        if (isDirectRival && (ec.vec[WrChampionData.pokeRange] >= 3 || (ec.rangeType == 'ranged' && normRole == 'Baron'))) {
          if (c.vec[WrChampionData.mobility] >= 2 && (c.vec[WrChampionData.burst] >= 2 || c.vec[WrChampionData.engage] >= 2)) {
            score += 2.8;
            reasons.add('Cierra distancia rápido y castiga el rango de $e');
          } else if (c.vec[WrChampionData.mobility] == 0 && c.vec[WrChampionData.pokeRange] == 0) {
            score -= 2.4;
          }
        }

        score += _normalizedBilinearDot(c.vec, _wCnt, ec.vec) * 0.40 * laneWeight;
        score -= _normalizedBilinearDot(ec.vec, _wCnt, c.vec) * 0.28 * laneWeight;
      }
      score += hardCounterAccum.clamp(0.0, 4.4);

      // 2. Sinergias / Combos con aliados (con peso 2v2 para pareja de línea Bot / Mid-Jg)
      for (final a in cleanAllies) {
        final ac = _champions[a];
        if (ac == null) continue;
        final isPartner = lanePartner != null && a == lanePartner;
        final synMult = isPartner ? partnerWeight : 1.0;
        final isDuo = (_duos[name]?.contains(a) == true) || (_duos[a]?.contains(name) == true);
        if (isDuo) {
          score += isPartner ? 5.0 : 3.6;
          comboAllies.add(a);
          reasons.insert(0, isPartner ? 'Dúo top con $a ($partnerLabel)' : 'Gran combo con $a');
        } else {
          final syn = _normalizedBilinearDot(c.vec, _wSyn, ac.vec);
          score += syn * 0.30 * synMult;
          if (syn >= 2.2) comboAllies.add(a);
        }
      }

      // 3. Triángulo Pro de Composiciones (Engage > Poke > Peel/Disengage > Engage)
      if (enemyIsPokeComp && c.vec[WrChampionData.engage] >= 2) {
        score += 2.4;
        reasons.add('Rompe la composición de desgaste (poke) enemiga iniciando peleas');
      } else if (enemyIsDiveComp && (c.vec[WrChampionData.peel] >= 2 || c.vec[WrChampionData.antiDashZone] >= 2)) {
        score += 1.9;
        if (needsPeelForCarry) {
          score += 1.6;
          reasons.add('Protege a tu hiper-carry frente al dive enemigo');
        }
      }

      // 4. Curva de Poder (Early / Mid / Late)
      if (needsEarlyStability) {
        if (c.powerCurve[0] >= 3) {
          score += 2.2;
          reasons.add('Da presión temprana mientras tu equipo escala al late');
        } else if (c.powerCurve[0] <= 1) {
          score -= 1.8;
        }
      } else if (enemyIsLateComp && (c.powerCurve[0] >= 3 || c.powerCurve[1] >= 3)) {
        score += 1.6;
        reasons.add('Acelera el ritmo antes de que el rival escale');
      }

      // 5. Checklist de Piezas Faltantes (AD/AP, Engage, Anti-Tank, CC anti-reset, Frontline)
      if (allyAd >= 2 && allyAp == 0 && c.vec[WrChampionData.ap] >= 2) {
        score += allyAd >= 3 ? 3.8 : 2.6;
        reasons.add('Aporta daño mágico clave para evitar que el rival acumule armadura');
      } else if (allyAp >= 2 && allyAd == 0 && c.vec[WrChampionData.ad] >= 2) {
        score += allyAp >= 3 ? 3.8 : 2.6;
        reasons.add('Equilibra el daño físico del equipo');
      }
      if (needsEngage && c.vec[WrChampionData.engage] >= 2 && normRole != 'Dragon') {
        score += 2.1;
        reasons.add('Aporta la iniciación que le falta a tu composición');
      }
      if (needsAntiTank && c.vec[WrChampionData.antiTank] >= 2) {
        score += 2.6;
        reasons.add('Derrite la línea frontal de tanques enemigos');
      }
      if (enemyResetsOrDive >= 2 && c.vec[WrChampionData.cc] >= 3) {
        score += 1.5;
        reasons.add('Control duro para frenar resets y asesinos rivales');
      }
      if (allyTanks == 0 && c.vec[WrChampionData.tank] >= 2 && (normRole == 'Baron' || normRole == 'Support' || normRole == 'Jungle')) {
        score += 1.2;
        reasons.add('Da aguante (frontline) que necesita tu equipo');
      }

      // 6. Control de Objetivos y Asedio de Torres (`objective_profile` V4)
      if (needsObjectiveDps && c.dragonBaronDps >= 3) {
        score += 1.6;
        reasons.add('Acelera Dragones y Barón Nashor para tu equipo');
      }
      if (needsTurretPressure && c.turretShred >= 3) {
        score += 1.3;
        reasons.add('Aporta presión de torres y cierre de partida');
      }

      // 7. Blind pick seguro si hay pocos enemigos visibles
      if (cleanEnemies.length <= 1 && c.vec[WrChampionData.blindSafe] >= 3) {
        score += 1.6;
        reasons.add('Seguro para elegir primero sin ver el draft rival');
      }

      // 8. Bono por estar en el Pool del usuario
      final inPool = cleanPool.contains(name);
      if (boostPool && inPool) {
        score += 2.8;
        reasons.insert(0, 'Está en tu pool de campeones');
      }

      if (reasons.isEmpty) {
        reasons.add(c.plainStrengths.first);
      }

      final roleOption = c.optionsForRole(normRole).first;
      final adaptedItems = List<String>.from(roleOption.items);
      if (needAntiHeal) {
        final ah = _antiHealFor(c);
        if (!adaptedItems.contains(ah)) {
          adaptedItems.add('$ah (Cortacuras)');
        }
      }
      if (needAntiShield) {
        final ash = _antiShieldFor(c);
        if (!adaptedItems.contains(ash)) {
          adaptedItems.add('$ash (Antiescudos)');
        }
      }

      return ManualPickRecommendation(
        name: name,
        score: score,
        runes: roleOption.runes,
        items: adaptedItems,
        reasons: reasons.take(3).toList(),
        comboAllies: comboAllies.take(3).toList(),
        isFromPool: inPool,
      );
    }

    // Evaluar estrictamente candidatos del rol seleccionado
    final laneCandidates = (_lanes[normRole] ?? [])
        .where((name) => _champions.containsKey(name) && !excluded.contains(name))
        .toList();

    final evaluated = laneCandidates.map((n) => evaluateCandidate(n)).toList();
    evaluated.sort((a, b) => b.score.compareTo(a.score));

    // Diversidad táctica estricta: 3 estilos distintos (máx. 1 por sub-arquetipo) para
    // evitar repetir siempre los mismos 2 picks en Mid, Soporte, Top, Jungla o ADC.
    final top3 = <ManualPickRecommendation>[];
    final usedArchetypes = <String>{};
    for (final rec in evaluated) {
      if (top3.length >= 3) break;
      final champ = _champions[rec.name];
      final arch = champ != null ? _tacticalArchetypeOf(champ) : 'other';
      if (usedArchetypes.contains(arch)) continue;
      top3.add(rec);
      usedArchetypes.add(arch);
    }
    if (top3.length < 3) {
      for (final rec in evaluated) {
        if (top3.length >= 3) break;
        if (top3.any((e) => e.name == rec.name)) continue;
        top3.add(rec);
      }
    }

    // Evaluar OTP específicamente si el usuario tiene uno configurado
    ManualPickRecommendation? otpEval;
    if (cleanOtp != null && _champions.containsKey(cleanOtp) && !cleanEnemies.contains(cleanOtp)) {
      otpEval = evaluateCandidate(cleanOtp, boostPool: false);
    }

    // Ventaja estimada (45% a 65% para que sea realista)
    final bestScore = top3.isNotEmpty ? top3.first.score : 0.0;
    final advantagePct = (50 + (bestScore * 1.4).round()).clamp(42, 68);

    // Plan de juego en español simple
    final plan = _buildSimpleGamePlan(
      bestPick: top3.isNotEmpty ? top3.first : null,
      needAntiHeal: needAntiHeal,
      needAntiShield: needAntiShield,
      enemies: cleanEnemies,
    );

    sw.stop();
    return ManualDraftResult(
      role: normRole,
      allies: cleanAllies,
      enemies: cleanEnemies,
      top3: top3,
      otpEvaluation: otpEval,
      needAntiHeal: needAntiHeal,
      needAntiShield: needAntiShield,
      simpleGamePlan: plan,
      allyAdvantagePct: advantagePct,
      latencyMs: sw.elapsedMicroseconds / 1000.0,
    );
  }

  String _buildSimpleGamePlan({
    required ManualPickRecommendation? bestPick,
    required bool needAntiHeal,
    required bool needAntiShield,
    required List<String> enemies,
  }) {
    if (bestPick == null) {
      return 'Agrega campeones enemigos o aliados para recibir tu plan de partida al instante.';
    }
    final c = _champions[bestPick.name];
    if (c == null) return 'Juega alrededor de objetivos con tu equipo.';

    final parts = <String>[];
    if (c.vec[WrChampionData.earlyLane] >= 3) {
      parts.add('Presiona desde los primeros niveles para sacar ventaja temprana.');
    } else if (c.vec[WrChampionData.lateScaling] >= 3) {
      parts.add('Farmea seguro al inicio; tu campeón brilla fuerte en partida media y larga.');
    } else {
      parts.add('Busca peleas cortas en línea y rota a dragón con tu jungla.');
    }

    if (needAntiHeal) {
      parts.add('Compra Cortacuras temprano porque el rival se cura demasiado.');
    } else if (needAntiShield) {
      parts.add('Prioriza tu objeto Antiescudos para romper las barreras enemigas.');
    } else if (bestPick.comboAllies.isNotEmpty) {
      parts.add('Juega pegado a ${bestPick.comboAllies.first} para aprovechar su combo en peleas.');
    } else if (enemies.isNotEmpty) {
      parts.add('Guarda tus habilidades clave para frenar a ${enemies.first}.');
    }

    return parts.join(' ');
  }

  /// Evalúa un campeón específico en el Laboratorio de Draft contra hasta 5 enemigos y 4 aliados,
  /// devolviendo su métrica de compatibilidad (0–100%), tier, explicación detallada y mejores alternativas.
  DraftLabEvaluation? evaluateChampionInLab({
    required String role,
    required List<String> allies,
    required List<String> enemies,
    required String candidateChampion,
    String? laneRival,
    Map<String, String> alliesByLane = const {},
  }) {
    if (!_loaded) return null;
    final normRole = orderedLanes.contains(role) ? role : 'Mid';
    final candName = resolveChampion(candidateChampion);
    if (candName == null || !_champions.containsKey(candName)) return null;

    final cleanAllies = allies
        .map(resolveChampion)
        .whereType<String>()
        .where((c) => c != candName)
        .toSet()
        .toList();
    final cleanEnemies = enemies
        .map(resolveChampion)
        .whereType<String>()
        .where((c) => c != candName && !cleanAllies.contains(c))
        .toSet()
        .toList();
    final resolvedRival = (laneRival != null && laneRival.trim().isNotEmpty)
        ? resolveChampion(laneRival)
        : null;

    final lanePool = _lanes[normRole] ?? _lanes['Mid'] ?? [];
    final isNaturalRole = lanePool.contains(candName);

    // Usar el motor existente para obtener la puntuación de todos los candidatos del rol + el candidato elegido
    final baseRes = analyzeManualDraft(
      role: normRole,
      allies: cleanAllies,
      enemies: cleanEnemies,
      laneRival: resolvedRival,
      alliesByLane: alliesByLane,
      otp: candName,
    );

    final candEval = baseRes.otpEvaluation;
    final candData = _champions[candName]!;
    final candScore = (candEval?.score ?? 0.0) - (isNaturalRole ? 0.0 : 6.0);

    // Puntuación de referencia del mejor del rol
    final bestRoleScore = baseRes.top3.isNotEmpty ? baseRes.top3.first.score : 8.0;
    final refSpan = (bestRoleScore - (-8.0)).clamp(6.0, 30.0);
    final rawRatio = ((candScore - (-8.0)) / refSpan).clamp(0.0, 1.0);
    final compatibilityPct = (rawRatio * 88 + 10).round().clamp(12, 99);

    String tierForPct(int pct) {
      if (pct >= 88) return 'S+';
      if (pct >= 78) return 'S';
      if (pct >= 68) return 'A+';
      if (pct >= 58) return 'A';
      if (pct >= 46) return 'B';
      if (pct >= 34) return 'C';
      return 'D';
    }

    final tier = tierForPct(compatibilityPct);
    final verdict = switch (tier) {
      'S+' => 'Compatibilidad Excelente',
      'S' => 'Muy buena elección',
      'A+' || 'A' => 'Opción sólida y viable',
      'B' => 'Viable pero situacional',
      _ => 'Elección arriesgada en este draft',
    };

    final explanations = <String>[];
    if (!isNaturalRole) {
      explanations.add(
        '$candName no es un pick natural en ${laneDisplayName(normRole)}; su rendimiento puede sufrir contra líneas estándar.',
      );
    }
    if (candEval != null) {
      for (final r in candEval.reasons) {
        if (!explanations.contains(r)) explanations.add(r);
      }
      if (candEval.comboAllies.isNotEmpty) {
        explanations.add(
          'Gran sinergia de dúo junto a ${candEval.comboAllies.join(', ')}.',
        );
      }
    }

    // Revisar si algún enemigo es hard counter directo del campeón elegido
    final counteredBy = <String>[];
    for (final e in cleanEnemies) {
      if ((_hardCounters[e] ?? const <String>{}).contains(candName)) {
        counteredBy.add(e);
      }
    }
    if (counteredBy.isNotEmpty) {
      explanations.add(
        'Cuidado: ${counteredBy.join(', ')} suele contrarrestar a $candName en esta partida.',
      );
    }

    if (baseRes.needAntiHeal) {
      explanations.add('El equipo rival tiene mucha curación: prioriza Cortacuras.');
    }
    if (baseRes.needAntiShield) {
      explanations.add('El rival acumula muchos escudos: considera un objeto Antiescudos.');
    }
    if (explanations.isEmpty) {
      explanations.add(
        'Aporta un perfil equilibrado (${candData.damageTypeLabel}) para tu equipo en ${laneDisplayName(normRole)}.',
      );
    }

    if (resolvedRival != null && _champions.containsKey(resolvedRival)) {
      final rivalData = _champions[resolvedRival]!;
      final rivalNatural = lanePool.contains(resolvedRival);
      if (!rivalNatural && rivalData.vec[WrChampionData.pokeRange] >= 3) {
        explanations.insert(
          0,
          'Rival de línea detectado: $resolvedRival (rango/poke fuera de posición en ${laneDisplayName(normRole)}).',
        );
      } else {
        explanations.insert(
          0,
          'Enfrentamiento directo en ${laneDisplayName(normRole)} contra $resolvedRival.',
        );
      }
    }

    // Más sugerencias: otros campeones con mayor sinergia/utilidad aparte del elegido
    final altRes = analyzeManualDraft(
      role: normRole,
      allies: [...cleanAllies, candName], // excluir candName de las alternativas
      enemies: cleanEnemies,
      laneRival: resolvedRival,
      alliesByLane: alliesByLane,
    );
    final suggestions = altRes.top3
        .where((p) => p.name != candName)
        .take(4)
        .map((p) {
          final pRatio = ((p.score - (-8.0)) / refSpan).clamp(0.0, 1.0);
          final pct = (pRatio * 88 + 10).round().clamp(18, 99);
          return DraftLabSuggestion(
            name: p.name,
            compatibilityPct: pct,
            tier: tierForPct(pct),
            reason: p.reasons.isNotEmpty
                ? p.reasons.first
                : 'Gran sinergia y utilidad para tu composición.',
          );
        })
        .toList();

    return DraftLabEvaluation(
      champion: candName,
      role: normRole,
      isNaturalRole: isNaturalRole,
      compatibilityPct: compatibilityPct,
      tier: tier,
      verdict: verdict,
      explanations: explanations,
      runes: candEval?.runes ?? candData.runes,
      items: candEval?.items ?? candData.items,
      suggestions: suggestions,
    );
  }
}

class DraftLabSuggestion {
  final String name;
  final int compatibilityPct;
  final String tier;
  final String reason;

  const DraftLabSuggestion({
    required this.name,
    required this.compatibilityPct,
    required this.tier,
    required this.reason,
  });
}

class DraftLabEvaluation {
  final String champion;
  final String role;
  final bool isNaturalRole;
  final int compatibilityPct;
  final String tier;
  final String verdict;
  final List<String> explanations;
  final String runes;
  final List<String> items;
  final List<DraftLabSuggestion> suggestions;

  const DraftLabEvaluation({
    required this.champion,
    required this.role,
    required this.isNaturalRole,
    required this.compatibilityPct,
    required this.tier,
    required this.verdict,
    required this.explanations,
    required this.runes,
    required this.items,
    required this.suggestions,
  });
}
