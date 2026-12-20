import 'dart:async';
import 'dart:convert';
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

  const WrChampionData({
    required this.name,
    required this.roles,
    required this.vec,
    required this.tags,
    required this.runes,
    required this.items,
    this.powerCurve = const [2, 2, 2],
    this.roleBuilds = const {},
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
  bool _otaSyncInFlight = false;
  String _patchVersion = '';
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
      unawaited(syncOtaInBackground());
      unawaited(V4KnowledgeSyncService.instance.syncIfDue());
      return Future.value();
    }
    return _loadFuture ??= _loadInternal();
  }

  Future<void> _loadInternal() async {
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

    _loaded = true;
    unawaited(syncOtaInBackground());
  }

  /// Verifica en segundo plano (máx. cada 6 h) si hay un nuevo parche OTA en el backend
  /// sin bloquear la UI y manteniendo 100% compatibilidad offline.
  Future<void> syncOtaInBackground({bool force = false}) async {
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

  /// Analiza un Draft Manual 5v5 en < 1 ms respetando estrictamente la línea elegida.
  ManualDraftResult analyzeManualDraft({
    required String role,
    required List<String> allies,
    required List<String> enemies,
    List<String> bans = const [],
    List<String> championPool = const [],
    String otp = '',
  }) {
    final sw = Stopwatch()..start();
    final normRole = _lanes.containsKey(role) ? role : 'Mid';

    final cleanAllies = allies.map(resolveChampion).whereType<String>().toList();
    final cleanEnemies = enemies.map(resolveChampion).whereType<String>().toList();
    final cleanBans = bans.map(resolveChampion).whereType<String>().toList();
    final cleanPool = championPool.map(resolveChampion).whereType<String>().toSet();
    final cleanOtp = otp.trim().isNotEmpty ? resolveChampion(otp) : null;
    if (cleanOtp != null) cleanPool.add(cleanOtp);

    final excluded = <String>{...cleanAllies, ...cleanEnemies, ...cleanBans};

    // Detectar necesidad de Anti-Curación / Anti-Escudos en el equipo enemigo
    int healScore = 0;
    int shieldScore = 0;
    for (final e in cleanEnemies) {
      final ec = _champions[e];
      if (ec == null) continue;
      if (ec.vec[WrChampionData.sustainHeal] >= 3 || ec.tags.contains('heavy_heal')) {
        healScore++;
      }
      if (ec.vec[WrChampionData.shieldHeavy] >= 3 || ec.tags.contains('heavy_shield')) {
        shieldScore++;
      }
    }
    final needAntiHeal = healScore >= 1;
    final needAntiShield = shieldScore >= 2;

    // Balance de daño actual del equipo aliado
    int allyAd = 0;
    int allyAp = 0;
    int allyTanks = 0;
    for (final a in cleanAllies) {
      final ac = _champions[a];
      if (ac == null) continue;
      if (ac.vec[WrChampionData.ad] >= 2) allyAd++;
      if (ac.vec[WrChampionData.ap] >= 2) allyAp++;
      if (ac.vec[WrChampionData.tank] >= 2) allyTanks++;
    }

    ManualPickRecommendation evaluateCandidate(String name, {bool boostPool = true}) {
      final c = _champions[name]!;
      double score = 0.0;
      final reasons = <String>[];
      final comboAllies = <String>[];

      // 1. Counters vs enemigos
      for (final e in cleanEnemies) {
        final ec = _champions[e];
        if (ec == null) continue;
        final hc = _hardCounters[name]?.contains(e) == true;
        if (hc) {
          score += 5.5;
          reasons.add('Counter directo contra $e');
        }
        final revHc = _hardCounters[e]?.contains(name) == true;
        if (revHc) {
          score -= 4.5;
        }
        score += _bilinearDot(c.vec, _wCnt, ec.vec) * 0.45;
        score -= _bilinearDot(ec.vec, _wCnt, c.vec) * 0.30;
      }

      // 2. Sinergias / Combos con aliados
      for (final a in cleanAllies) {
        final ac = _champions[a];
        if (ac == null) continue;
        final isDuo = (_duos[name]?.contains(a) == true) || (_duos[a]?.contains(name) == true);
        if (isDuo) {
          score += 4.2;
          comboAllies.add(a);
          reasons.add('Gran combo con $a');
        } else {
          final syn = _bilinearDot(c.vec, _wSyn, ac.vec);
          score += syn * 0.35;
          if (syn >= 2.2) comboAllies.add(a);
        }
      }

      // 3. Balance de composición aliada
      if (allyAd >= 2 && allyAp == 0 && c.vec[WrChampionData.ap] >= 2) {
        score += 2.4;
        reasons.add('Aporta daño mágico que le falta a tu equipo');
      } else if (allyAp >= 2 && allyAd == 0 && c.vec[WrChampionData.ad] >= 2) {
        score += 2.4;
        reasons.add('Aporta daño físico para equilibrar el equipo');
      }
      if (allyTanks == 0 && c.vec[WrChampionData.tank] >= 2 && (normRole == 'Baron' || normRole == 'Support' || normRole == 'Jungle')) {
        score += 2.0;
        reasons.add('Da aguante (tanque) que necesita tu equipo');
      }

      // 4. Si hay pocos enemigos visibles, premiar campeones seguros para elegir primero
      if (cleanEnemies.length <= 1 && c.vec[WrChampionData.blindSafe] >= 3) {
        score += 2.2;
        reasons.add('Seguro para elegir sin ver todo el equipo rival');
      }

      // 5. Bono por estar en el Pool del usuario
      final inPool = cleanPool.contains(name);
      if (boostPool && inPool) {
        score += 2.8;
        reasons.insert(0, 'Está en tu pool de campeones');
      }

      // Razón por defecto en español sencillo
      if (reasons.isEmpty) {
        reasons.add(c.plainStrengths.first);
      }

      // Build adaptada al rol seleccionado (inyectando Cortacuras o Antiescudos si hace falta)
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
    final top3 = evaluated.take(3).toList();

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

    final lanePool = _lanes[normRole] ?? _lanes['Mid'] ?? [];
    final isNaturalRole = lanePool.contains(candName);

    // Usar el motor existente para obtener la puntuación de todos los candidatos del rol + el candidato elegido
    final baseRes = analyzeManualDraft(
      role: normRole,
      allies: cleanAllies,
      enemies: cleanEnemies,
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

    // Más sugerencias: otros campeones con mayor sinergia/utilidad aparte del elegido
    final altRes = analyzeManualDraft(
      role: normRole,
      allies: [...cleanAllies, candName], // excluir candName de las alternativas
      enemies: cleanEnemies,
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
