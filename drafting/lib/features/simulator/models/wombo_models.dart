import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../../theme/app_theme.dart';
/// Tipos de Control de Masas (CC) fieles a Wild Rift que puede recibir el Maniquí.
enum CcType {
  none,
  slow,
  silence,
  root,
  sleep,
  fear,
  charm,
  stun,
  suppression,
  knockup,
}

extension CcTypeInfo on CcType {
  String get displayName {
    switch (this) {
      case CcType.none:
        return '';
      case CcType.slow:
        return 'RALENTIZADO';
      case CcType.silence:
        return 'SILENCIADO';
      case CcType.root:
        return 'INMOVILIZADO';
      case CcType.sleep:
        return 'DORMIDO';
      case CcType.fear:
        return 'ATERRORIZADO';
      case CcType.charm:
        return 'ENCANTADO';
      case CcType.stun:
        return 'ATURDIDO';
      case CcType.suppression:
        return 'SUPRIMIDO';
      case CcType.knockup:
        return 'DERRIBO AÉREO';
    }
  }

  /// Prioridad visual y de control cuando hay múltiples efectos activos.
  int get priority {
    switch (this) {
      case CcType.none:
        return 0;
      case CcType.slow:
        return 1;
      case CcType.silence:
        return 2;
      case CcType.root:
        return 3;
      case CcType.sleep:
        return 4;
      case CcType.fear:
        return 5;
      case CcType.charm:
        return 6;
      case CcType.stun:
        return 7;
      case CcType.suppression:
        return 8;
      case CcType.knockup:
        return 9;
    }
  }

  /// Indica si el CC cuenta como incapacitación dura (Hard CC) para Chain-CC y Quebradizo.
  bool get isHardCc =>
      this == CcType.root ||
      this == CcType.sleep ||
      this == CcType.fear ||
      this == CcType.charm ||
      this == CcType.stun ||
      this == CcType.suppression ||
      this == CcType.knockup;

  /// Indica si el objetivo está en el aire (habilita Yasuo R, Samira pasiva, etc.).
  bool get isAirborne => this == CcType.knockup;

  Color get color {
    switch (this) {
      case CcType.none:
        return Colors.white;
      case CcType.slow:
        return AppColors.accent;
      case CcType.silence:
        return const Color(0xFFA78BFA);
      case CcType.root:
        return AppColors.hextechYellowLight;
      case CcType.sleep:
        return const Color(0xFFE879F9);
      case CcType.fear:
        return AppColors.hextechOrange;
      case CcType.charm:
        return AppColors.hextechPinkSoft;
      case CcType.stun:
        return AppColors.hextechAmber;
      case CcType.suppression:
        return AppColors.hextechCrimsonDark;
      case CcType.knockup:
        return AppColors.hextechCrimson;
    }
  }
}

/// Familias físicas modulares reutilizables + hook limpio para kits únicos.
enum AbilityPhysicsKind {
  linearProjectile, // Proyectil recto (Lux Q, Morgana Q, Ezreal Q/R, etc.)
  groundAoe, // Área circular en el suelo (Amumu R, Leona R, Ziggs R, Brand W, etc.)
  dashImpact, // Desplazamiento del campeón + impacto AoE (Malphite R, Rakan W, etc.)
  zoneProjectile, // Proyectil que vuela y deja zona o detona en recast (Lux E, Gragas Q, etc.)
  laserBeam, // Rayo lineal tras canalización (Lux R, Jhin W, Caitlyn R, Varus Q, etc.)
  coneChannel, // Cono canalizado o barrido en abanico (MF R, Rumble Q, Ashe W, etc.)
  selfBuff, // Escudo / pulso / mejora defensiva o ofensiva sobre sí mismo
  meleeSlash, // Tajo cuerpo a cuerpo real frente al campeón
  empoweredAutoBuff, // Velocidad + AA-reset + N ataques básicos modificados (Garen Q, Sett Q, etc.)
  sweetspotAttack, // Geometría con borde/centro óptimo (Darius Q, Sett W, Lillia Q, Aatrox Q)
  mobileSpinAura, // Giro o aura continua adherida al campeón (Garen E, Wukong R, Kennen R, Morgana R)
  boomerangProjectile, // Proyectil de ida y vuelta (Ahri Q, Gnar Q, Ekko Q)
  hookAndPull, // Habilidad con física de tracción, empujón o transporte del maniquí
  customKit, // Mecánica única de campeón (Ornn, Orianna, Yasuo/Yone, Katarina, Ekko, Xayah, etc.)
}

/// Modos parametrizables de desplazamiento forzado (del campeón o del Maniquí).
enum DisplacementMode {
  none,
  pullToCaster, // Trae al maniquí hacia el campeón (Blitz Q, Darius E)
  dashToTarget, // Lleva al campeón hacia el maniquí si impacta (Amumu Q, Leona E, Lee Q2)
  pullTogether, // Acerca el maniquí a media distancia frente al campeón (Nautilus Q, Sett E)
  knockback, // Empuja al maniquí lejos del origen o centro (Lee Sin R, Alistar W, Gragas R)
  carryAndSlam, // Agarra al maniquí, viaja con él y lo estampa adelante (Sett R, Vi R)
  vortexCenter, // Succiona al maniquí hacia el centro del área (Orianna R, Diana R)
  recoilCasterBack, // El campeón salta hacia atrás al disparar (Caitlyn E)
}

/// Geometría de punto dulce (Sweetspot) reutilizable.
enum SweetspotKind {
  none,
  outerRing, // Anillo exterior pega completo, interior reducido (Darius Q, Lillia Q)
  centerLineCone, // Cono amplio con eje central de daño verdadero (Sett W)
  tipBox, // Zona frontal con borde crítico de Knockup (Aatrox Q1/Q2)
}

/// Configuración declarativa para compartir la física de Básicos Empoderados (ej. Garen Q vs Sett Q).
class EmpoweredAutoSpec {
  final int charges;
  final double duration;
  final double moveSpeedBonus;
  final bool speedTowardDummyOnly;
  final double attackSpeedMult;
  final double bonusRange;
  final double bonusDamage;
  final CcType onHitCc;
  final double onHitCcDuration;
  final double cleaveRadius;

  const EmpoweredAutoSpec({
    this.charges = 1,
    this.duration = 4.5,
    this.moveSpeedBonus = 0.30,
    this.speedTowardDummyOnly = false,
    this.attackSpeedMult = 1.0,
    this.bonusRange = 45.0,
    required this.bonusDamage,
    this.onHitCc = CcType.none,
    this.onHitCcDuration = 0.0,
    this.cleaveRadius = 0.0,
  });
}

/// Tipos de objetos físicos temporales desplegados en la Arena (`ArenaProp`).
enum ArenaPropKind {
  ornnPillar, // Pilar volcánico de Ornn Q (colisionable con Ornn E)
  ornnRam, // Carnero elemental de Ornn R1 -> R2
  oriannaBall, // Bola persistente de Orianna (origen real de W y R)
  jarvanBanner, // Estandarte Demaciano de Jarvan E (permite combo E+Q)
  jarvanCrater, // Cráter de terreno de Jarvan R (colisionable con Ornn E)
  syndraSphere, // Esfera Oscura de Syndra Q (empujable con E, escala R)
  katarinaDagger, // Daga en el suelo de Katarina Q/W (giro + reset de E)
  xayahFeather, // Pluma en el suelo de Xayah (se retrae con E e inmoviliza con 3+)
  ekkoClone, // Sombra temporal de Ekko R
  ekkoSphere, // Zona paralela de Ekko W (aturde al entrar Ekko)
  yoneAnchor, // Cuerpo espiritual de Yone E (repite % de daño al volver)
  lissandraClaw, // Garra glacial en avance de Lissandra E (recast E2 teletransporta)
  gragasBarrel, // Barril fermentando de Gragas Q (recast Q2 detona)
  luxSingularity, // Singularidad luminosa de Lux E (recast E2 detona)
  ziggsSatchel, // Carga concentrada de Ziggs W (recast W2 detona)
  veigarCage, // Jaula perimetral de Veigar E (aturde en el anillo)
  wukongClone, // Clon de Wukong W (replica golpe/ciclón)
}

/// Instancia ligera de un objeto desplegado en el suelo de la Arena.
class ArenaProp {
  final String id;
  final String ownerSlotId;
  final ArenaPropKind kind;
  Offset position;
  Offset velocity;
  Offset direction;
  double radius;
  double remainingDuration;
  final double maxDuration;
  double elapsed = 0.0;
  double storedValue;
  bool triggered;
  bool secondaryHitDone = false;
  final Color color;

  ArenaProp({
    required this.id,
    required this.ownerSlotId,
    required this.kind,
    required this.position,
    this.velocity = Offset.zero,
    this.direction = const Offset(1, 0),
    this.radius = 65.0,
    required this.remainingDuration,
    double? maxDuration,
    this.storedValue = 0.0,
    this.triggered = false,
    required this.color,
  }) : maxDuration = maxDuration ?? remainingDuration;
}

/// 9 estilos visuales vectoriales reutilizables para que las habilidades se parezcan a Wild Rift.
enum AbilityVisualStyle {
  standard,
  tornado,
  crescentWave,
  hookChain,
  flamePillar,
  swordSlash,
  bulletBarrage,
  shockwaveRing,
  laserBeam,
}

/// 5 arquetipos de Pasivas base reutilizables (complementados por sinergias específicas de campeón).
enum PassiveKind {
  threeHitBurst,
  ccBonusDamage,
  spellblade,
  burnDot,
  cooldownRefund,
}

/// Definición declarativa de la Pasiva (P) de un campeón.
class WomboPassiveDef {
  final String name;
  final String shortDesc;
  final PassiveKind kind;
  final double value;

  const WomboPassiveDef({
    required this.name,
    required this.shortDesc,
    required this.kind,
    this.value = 120.0,
  });
}

/// Definición declarativa (data-driven) de una habilidad reutilizando bloques físicos modulares.
class WomboAbilityDef {
  final String id;
  final String keyLabel; // 'Q', 'W', 'E', 'R'
  final String name;
  final AbilityPhysicsKind physicsKind;
  final Color primaryColor;
  final Color accentColor;
  final double cooldown;
  final double castDuration;
  final double range;
  final double radius;
  final double outerRadius;
  final double innerRadius;
  final double travelSpeed;
  final double lingerDuration;
  final double damage;
  final CcType ccType;
  final double ccDuration;
  final double coneAngleRad;
  final int channelTicks;
  final bool requiresAirborneBonus;

  // Extensiones modulares v2 (todas opcionales y const para cero peso extra)
  final EmpoweredAutoSpec? empoweredAuto;
  final DisplacementMode displacementMode;
  final double displacementDistance;
  final SweetspotKind sweetspotKind;
  final double sweetspotMultiplier;
  final bool sweetspotTrueDamage;
  final bool allowMoveWhileSpinning;
  final double tetherEndStunDuration;
  final bool detonateOnRecast;
  final bool perimeterOnlyHit;
  final bool piercesDummy;
  final bool scalesStunWithDistance;
  final int maxRecastStages;
  final double recastWindow;
  final String? customMechanicId;

  const WomboAbilityDef({
    required this.id,
    required this.keyLabel,
    required this.name,
    required this.physicsKind,
    required this.primaryColor,
    required this.accentColor,
    required this.cooldown,
    required this.castDuration,
    required this.range,
    required this.radius,
    this.outerRadius = 0.0,
    this.innerRadius = 0.0,
    this.travelSpeed = 0.0,
    this.lingerDuration = 0.25,
    required this.damage,
    this.ccType = CcType.none,
    this.ccDuration = 0.0,
    this.coneAngleRad = 0.72,
    this.channelTicks = 1,
    this.requiresAirborneBonus = false,
    this.empoweredAuto,
    this.displacementMode = DisplacementMode.none,
    this.displacementDistance = 0.0,
    this.sweetspotKind = SweetspotKind.none,
    this.sweetspotMultiplier = 1.45,
    this.sweetspotTrueDamage = false,
    this.allowMoveWhileSpinning = true,
    this.tetherEndStunDuration = 0.0,
    this.detonateOnRecast = false,
    this.perimeterOnlyHit = false,
    this.piercesDummy = false,
    this.scalesStunWithDistance = false,
    this.maxRecastStages = 1,
    this.recastWindow = 3.5,
    this.customMechanicId,
  });

  /// Resuelve automáticamente el estilo visual más fiel a Wild Rift para esta habilidad.
  AbilityVisualStyle get resolvedVisualStyle {
    if (physicsKind == AbilityPhysicsKind.meleeSlash) {
      return AbilityVisualStyle.swordSlash;
    }
    if (physicsKind == AbilityPhysicsKind.laserBeam) {
      return AbilityVisualStyle.laserBeam;
    }

    switch (id) {
      case 'yas_q':
      case 'yas_q3':
      case 'yon_q':
      case 'yon_q3':
        return AbilityVisualStyle.tornado;

      case 'thr_q':
      case 'bli_q':
      case 'nau_q':
      case 'amu_q':
      case 'leo_e':
      case 'aat_w':
        return AbilityVisualStyle.hookChain;

      case 'ez_r':
      case 'ser_r':
      case 'nam_r':
      case 'ornn_r':
      case 'dia_q':
      case 'ash_r':
        return AbilityVisualStyle.crescentWave;

      case 'mf_r':
      case 'ash_w':
      case 'jhi_r':
      case 'xay_r':
        return AbilityVisualStyle.bulletBarrage;

      case 'bra_w':
      case 'bra_r':
      case 'rum_q':
      case 'rum_r':
      case 'zig_r':
      case 'leo_r':
      case 'summoner_ignite':
      case 'ornn_w':
        return AbilityVisualStyle.flamePillar;

      case 'yas_r':
      case 'yon_w':
      case 'yon_r':
      case 'dar_q':
      case 'dar_e':
      case 'gar_e':
      case 'aat_q':
      case 'sett_w':
      case 'kat_r':
      case 'sam_w':
      case 'sam_r':
      case 'wuk_r':
        return AbilityVisualStyle.swordSlash;

      case 'malph_r':
      case 'ori_r':
      case 'amu_r':
      case 'mor_r':
      case 'ken_r':
      case 'lis_r':
      case 'vei_e':
      case 'dia_r':
      case 'gnar_r':
      case 'bli_r':
      case 'ekk_w':
      case 'ekk_r':
      case 'ornn_e_shock':
        return AbilityVisualStyle.shockwaveRing;
    }

    if (physicsKind == AbilityPhysicsKind.hookAndPull &&
        displacementMode != DisplacementMode.knockback &&
        displacementMode != DisplacementMode.carryAndSlam) {
      return AbilityVisualStyle.hookChain;
    }
    if (physicsKind == AbilityPhysicsKind.mobileSpinAura) {
      return AbilityVisualStyle.swordSlash;
    }
    if (physicsKind == AbilityPhysicsKind.coneChannel) {
      return AbilityVisualStyle.bulletBarrage;
    }
    if (physicsKind == AbilityPhysicsKind.groundAoe && radius >= 200) {
      return AbilityVisualStyle.shockwaveRing;
    }
    if (physicsKind == AbilityPhysicsKind.linearProjectile && radius >= 85) {
      return AbilityVisualStyle.crescentWave;
    }
    return AbilityVisualStyle.standard;
  }
}

/// Conjunto oficial de campeones cuerpo a cuerpo (Melee) en Wild Rift dentro del catálogo.
const Set<String> _meleeChampionIds = {
  'malphite',
  'ornn',
  'rumble',
  'darius',
  'garen',
  'sett',
  'aatrox',
  'sion',
  'wukong',
  'amumu',
  'leesin',
  'jarvaniv',
  'vi',
  'hecarim',
  'lillia',
  'gragas',
  'diana',
  'nautilus',
  'yasuo',
  'yone',
  'ekko',
  'katarina',
  'leona',
  'blitzcrank',
  'rakan',
  'alistar',
  'braum',
};

/// Definición declarativa de un campeón con Pasiva (P) y 4 habilidades (Q, W, E, R).
class WomboChampionDef {
  final String id;
  final String name;
  final String role; // 'Top', 'Jg', 'Mid', 'ADC', 'Sup'
  final Color themeColor;
  final WomboPassiveDef passive;
  final List<WomboAbilityDef> abilities; // Siempre 4: [Q, W, E, R]

  const WomboChampionDef({
    required this.id,
    required this.name,
    required this.role,
    required this.themeColor,
    required this.passive,
    required this.abilities,
  });

  String get assetPath => 'assets/champions/$id.webp';

  /// Indica si el campeón ataca cuerpo a cuerpo (Melee) o a distancia (Ranged).
  bool get isMelee => _meleeChampionIds.contains(id);

  /// Alcance real de ataque básico (Melee ~175u vs Ranged ~540u).
  double get attackRange => isMelee ? 175.0 : 540.0;

  WomboAbilityDef get q => abilities[0];
  WomboAbilityDef get w => abilities[1];
  WomboAbilityDef get e => abilities[2];
  WomboAbilityDef get r => abilities[3];
}

/// Slot de un jugador dentro de la sala de 5 (local o remoto por WebSocket).
class ArenaPlayerSlot {
  final String slotId;
  final String playerName;
  final WomboChampionDef champion;
  Offset position;
  Offset facingDir;
  final List<double> abilityCooldowns; // [Q, W, E, R]
  double basicAttackCooldown;
  double igniteCooldown;
  double flashCooldown;
  double flashVfxTimer;
  Offset? lastFlashOrigin;

  // Estado de Pasiva y SelfBuff clásico
  int passiveStacks;
  double empoweredTimer;
  double buffVfxTimer;

  // Estado v2: Básicos empoderados + Velocidad de movimiento (ej. Garen Q, Sett Q, Darius W, Leona Q)
  int empoweredAutoCharges;
  double empoweredAutoTimer;
  EmpoweredAutoSpec? activeEmpoweredAuto;
  double moveSpeedBonus;
  double moveSpeedTimer;
  bool moveSpeedTowardDummyOnly;
  double unstoppableTimer;

  // Estado v2: Ventanas de Recast / Secuencia por habilidad [Q, W, E, R]
  final List<int> recastStages;
  final List<double> recastTimers;
  final List<double> pendingCooldowns;

  // Estado v2: Rastro temporal (Ekko R), Estilo (Samira E..S) y arma activa (Jinx Q)
  final List<Offset> positionTrail;
  double trailSampleAccum;
  int samiraStyleRank; // 0=ninguno, 1=E, 2=D, 3=C, 4=B, 5=A, 6=S
  String lastSamiraHitKey;
  double samiraStyleTimer;
  bool jinxRocketsActive;
  double activeDashTimer;
  int activeDashAbilityIdx;

  // Estadísticas aportadas por este slot en el combo actual
  double totalDamageDealt;
  double totalCcApplied;
  int abilitiesLanded;
  int passiveProcs;

  ArenaPlayerSlot({
    required this.slotId,
    required this.playerName,
    required this.champion,
    required this.position,
    this.facingDir = const Offset(1, 0),
    List<double>? abilityCooldowns,
    this.basicAttackCooldown = 0.0,
    this.igniteCooldown = 0.0,
    this.flashCooldown = 0.0,
    this.flashVfxTimer = 0.0,
    this.lastFlashOrigin,
    this.passiveStacks = 0,
    this.empoweredTimer = 0.0,
    this.buffVfxTimer = 0.0,
    this.empoweredAutoCharges = 0,
    this.empoweredAutoTimer = 0.0,
    this.activeEmpoweredAuto,
    this.moveSpeedBonus = 0.0,
    this.moveSpeedTimer = 0.0,
    this.moveSpeedTowardDummyOnly = false,
    this.unstoppableTimer = 0.0,
    List<int>? recastStages,
    List<double>? recastTimers,
    List<double>? pendingCooldowns,
    List<Offset>? positionTrail,
    this.trailSampleAccum = 0.0,
    this.samiraStyleRank = 0,
    this.lastSamiraHitKey = '',
    this.samiraStyleTimer = 0.0,
    this.jinxRocketsActive = false,
    this.activeDashTimer = 0.0,
    this.activeDashAbilityIdx = -1,
    this.totalDamageDealt = 0.0,
    this.totalCcApplied = 0.0,
    this.abilitiesLanded = 0,
    this.passiveProcs = 0,
  })  : abilityCooldowns = abilityCooldowns ?? [0.0, 0.0, 0.0, 0.0],
        recastStages = recastStages ?? [0, 0, 0, 0],
        recastTimers = recastTimers ?? [0.0, 0.0, 0.0, 0.0],
        pendingCooldowns = pendingCooldowns ?? [0.0, 0.0, 0.0, 0.0],
        positionTrail = positionTrail ?? [position];

  double get ultimateCooldown => abilityCooldowns[3];

  /// Etiqueta dinámica de botón cuando hay recast o modo activo (ej. `Q2`, `Q3`, `R2`, `E2`).
  String buttonLabelFor(int abilityIdx, String defaultKey) {
    final int stage = recastStages[abilityIdx];
    if (stage > 0 && recastTimers[abilityIdx] > 0) {
      return '$defaultKey${stage + 1}';
    }
    if (champion.id == 'jinx' && abilityIdx == 0 && jinxRocketsActive) {
      return 'Q★';
    }
    if (champion.id == 'samira' && abilityIdx == 3) {
      const ranks = ['-', 'E', 'D', 'C', 'B', 'A', 'S'];
      return samiraStyleRank >= 6 ? 'R(S)' : 'R(${ranks[samiraStyleRank]})';
    }
    return defaultKey;
  }

  void resetCooldowns() {
    for (int i = 0; i < 4; i++) {
      abilityCooldowns[i] = 0.0;
      recastStages[i] = 0;
      recastTimers[i] = 0.0;
      pendingCooldowns[i] = 0.0;
    }
    basicAttackCooldown = 0.0;
    igniteCooldown = 0.0;
    flashCooldown = 0.0;
  }

  void resetStats() {
    totalDamageDealt = 0.0;
    totalCcApplied = 0.0;
    abilitiesLanded = 0;
    passiveStacks = 0;
    passiveProcs = 0;
    empoweredTimer = 0.0;
    empoweredAutoCharges = 0;
    empoweredAutoTimer = 0.0;
    activeEmpoweredAuto = null;
    moveSpeedBonus = 0.0;
    moveSpeedTimer = 0.0;
    unstoppableTimer = 0.0;
    samiraStyleRank = 0;
    lastSamiraHitKey = '';
    samiraStyleTimer = 0.0;
    activeDashTimer = 0.0;
    activeDashAbilityIdx = -1;
  }
}

/// Instancia en tiempo real de una habilidad lanzada por un jugador.
class ActiveCastAbility {
  final String casterSlotId;
  final String casterName;
  final WomboChampionDef champion;
  final WomboAbilityDef ability;
  Offset origin;
  Offset target;
  Offset direction;
  final double actualFlightDistance;
  final int castStage;

  double elapsed = 0.0;
  Offset currentPos;
  bool hasImpacted = false;
  bool returning = false;
  bool returnImpacted = false;
  int ticksApplied = 0;
  bool carryingDummy = false;

  ActiveCastAbility({
    required this.casterSlotId,
    required this.casterName,
    required this.champion,
    required this.ability,
    required this.origin,
    required this.target,
    required this.direction,
    required this.actualFlightDistance,
    this.castStage = 0,
  }) : currentPos = origin;

  bool get isCasting => elapsed < ability.castDuration;

  double get castProgress => ability.castDuration <= 0
      ? 1.0
      : (elapsed / ability.castDuration).clamp(0.0, 1.0);

  double get activeElapsed => math.max(0.0, elapsed - ability.castDuration);
}

/// Estado físico dinámico y telemetría real del Maniquí de Práctica.
class PracticeDummyState {
  static const double hitboxRadius = 52.0;

  // Física dinámica v2: Posición desplazable, velocidad con fricción y retorno suave al centro
  Offset position = Offset.zero;
  Offset velocity = Offset.zero;
  String? carriedBySlotId;
  bool returningToCenter = false;

  // Estado actual de CC y Debuffs
  CcType activeCcType = CcType.none;
  double activeCcRemaining = 0.0;
  double activeCcMaxDuration = 0.0;
  double slowRemaining = 0.0;
  double silenceRemaining = 0.0;
  double hitFlashTimer = 0.0;
  Offset? forcedWalkAnchor; // Origen de Charm (camina hacia él) o Fear (huye de él)

  // Marcas cooperativas y de campeones fieles a Wild Rift
  bool isBrittle = false; // Quebradizo de Ornn (+30% siguiente CC aliado + daño bonus)
  double brittleTimer = 0.0;

  int braumStacks = 0; // Golpes Conmocionantes de Braum (1..4 compartido con básicos aliados)
  double braumTimer = 0.0;
  double braumImmunityTimer = 0.0;

  int dariusStacks = 0; // Hemorragia de Darius (1..5 -> multiplica R)
  double dariusTimer = 0.0;

  int brandStacks = 0; // Llamarada de Brand (Q aturde si >0; 3 detona anillo)
  double brandAblazeTimer = 0.0;
  double brandExplosionTimer = 0.0;
  String? brandOwnerSlotId;

  int varusBlightStacks = 0; // Infección de Varus (1..3 detonada por Q/E)
  double varusBlightTimer = 0.0;

  double ezrealFluxTimer = 0.0; // Flujo de Esencia de Ezreal W
  double luxIlluminationTimer = 0.0; // Iluminación de Lux
  double dianaMoonlightTimer = 0.0; // Luz Lunar de Diana Q (resetea Diana E)
  String? leeSonicSlotId; // Onda Sónica de Lee Sin Q1 -> Q2
  double leeSonicTimer = 0.0;
  String? threshHookSlotId; // Sentencia de Muerte de Thresh Q1 -> Q2
  double threshHookTimer = 0.0;

  double drowsyTimer = 0.0; // Somnolencia de Lillia R antes de dormir
  double pendingSleepDuration = 0.0;
  String? sleepCasterSlotId;

  double recentlyDamagedTimer = 0.0; // Habilita raíz de Jhin W si un aliado ya golpeó

  // Métricas reales del combo actual
  double totalDamage = 0.0;
  double comboElapsed = 0.0;
  double timeSinceLastHit = 0.0;
  bool inCombat = false;

  /// Segundos continuos efectivos en los que el maniquí estuvo bajo Hard CC.
  double effectiveCcSeconds = 0.0;

  /// Segundos de Hard CC que se solaparon (desperdiciaron) por tirar habilidades a la vez.
  double overlappedCcSeconds = 0.0;

  /// Cantidad de habilidades encadenadas en el combo actual.
  int comboHitCount = 0;

  /// Último resumen guardado (para no perder el resultado al salir de combate).
  double lastComboDamage = 0.0;
  double lastComboEffectiveCc = 0.0;
  double lastComboOverlappedCc = 0.0;
  double lastComboDps = 0.0;

  double get currentDps {
    if (!inCombat || comboElapsed < 0.2) return totalDamage;
    return totalDamage / comboElapsed;
  }

  /// Eficiencia del encadenamiento de CC (0% a 100%).
  int get ccEfficiencyPercent {
    final double totalRaw = effectiveCcSeconds + overlappedCcSeconds;
    if (totalRaw <= 0.01) return 100;
    return ((effectiveCcSeconds / totalRaw) * 100.0).round().clamp(0, 100);
  }

  /// Empuja o atrae al maniquí con velocidad física amortiguada por fricción.
  void applyImpulse(Offset impulseVelocity) {
    returningToCenter = false;
    velocity = impulseVelocity;
  }

  void clearCombatMarks() {
    activeCcType = CcType.none;
    activeCcRemaining = 0.0;
    activeCcMaxDuration = 0.0;
    slowRemaining = 0.0;
    silenceRemaining = 0.0;
    hitFlashTimer = 0.0;
    forcedWalkAnchor = null;
    carriedBySlotId = null;
    isBrittle = false;
    brittleTimer = 0.0;
    braumStacks = 0;
    braumTimer = 0.0;
    braumImmunityTimer = 0.0;
    dariusStacks = 0;
    dariusTimer = 0.0;
    brandStacks = 0;
    brandAblazeTimer = 0.0;
    brandExplosionTimer = 0.0;
    varusBlightStacks = 0;
    varusBlightTimer = 0.0;
    ezrealFluxTimer = 0.0;
    luxIlluminationTimer = 0.0;
    dianaMoonlightTimer = 0.0;
    leeSonicSlotId = null;
    leeSonicTimer = 0.0;
    threshHookSlotId = null;
    threshHookTimer = 0.0;
    drowsyTimer = 0.0;
    pendingSleepDuration = 0.0;
    recentlyDamagedTimer = 0.0;
  }

  void resetAll({bool snapPositionToCenter = true}) {
    clearCombatMarks();
    velocity = Offset.zero;
    if (snapPositionToCenter) {
      position = Offset.zero;
      returningToCenter = false;
    } else if (position.distance > 4.0) {
      returningToCenter = true;
    }
    totalDamage = 0.0;
    comboElapsed = 0.0;
    timeSinceLastHit = 0.0;
    inCombat = false;
    effectiveCcSeconds = 0.0;
    overlappedCcSeconds = 0.0;
    comboHitCount = 0;
  }
}

/// Texto flotante de daño o estado de CC sobre el maniquí.
class ArenaFloatingText {
  final String text;
  Offset position;
  final Color color;
  final double fontSize;
  double elapsed = 0.0;
  final double duration;

  ArenaFloatingText({
    required this.text,
    required this.position,
    required this.color,
    this.fontSize = 20.0,
    this.duration = 0.95,
  });
}
