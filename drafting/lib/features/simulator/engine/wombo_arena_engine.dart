import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/wombo_champion_catalog.dart';
import '../models/wombo_models.dart';
import '../multiplayer/wombo_room_client.dart';
import 'wombo_shared_physics.dart';
import 'wombo_unique_kits.dart';

/// Motor desacoplado v2 de la Arena de Pruebas Wombo Combo (5v1 fiel a Wild Rift).
/// Orquesta las familias físicas compartidas (`WomboSharedPhysics`) y los kits únicos (`WomboUniqueKits`).
class WomboArenaEngine extends ChangeNotifier {
  static const double worldWidth = 2400.0;
  static const double worldHeight = 1500.0;
  static const double playerHitboxRadius = 42.0;
  static const double baseMoveSpeed = 355.0;
  static const double flashMaxCooldown = 8.0;
  static const double combatResetSeconds = 4.0;

  final List<ArenaPlayerSlot> slots = [];
  int activeSlotIndex = 0;
  bool isOnlineRoom = false;
  bool isRoomLocked = false;
  bool isLocalHost = false;
  String? localSlotId;

  final PracticeDummyState dummy = PracticeDummyState();
  final List<ActiveCastAbility> activeAbilities = [];
  final List<ArenaProp> props = [];
  final List<ArenaFloatingText> floatingTexts = [];

  Offset joystickVector = Offset.zero;
  bool zeroCooldownMode = false;
  int _propSeq = 0;

  /// Notificador de HUD (~10 Hz + eventos discretos) para mantener 60 FPS en el Canvas.
  final ValueNotifier<int> hudNotifier = ValueNotifier<int>(0);
  double _hudSyncAccum = 0.0;

  WomboArenaEngine({
    required List<WomboChampionDef> initialSquad,
    String localUserName = 'Invocador',
  }) {
    setupSquad(initialSquad, localUserName: localUserName);
  }

  ArenaPlayerSlot get activeSlot => slots[activeSlotIndex];

  String nextPropId(String prefix) => '${prefix}_${++_propSeq}';

  void notifyHudNow() {
    hudNotifier.value++;
  }

  @override
  void dispose() {
    hudNotifier.dispose();
    super.dispose();
  }

  /// Configura el equipo de hasta 5 campeones posicionándolos en semicírculo frente al Maniquí.
  void setupSquad(
    List<WomboChampionDef> champions, {
    String localUserName = 'Invocador',
  }) {
    final List<WomboChampionDef> safeList = champions.isEmpty
        ? [WomboChampionCatalog.champions.first]
        : champions.take(5).toList();

    slots.clear();
    activeAbilities.clear();
    props.clear();
    floatingTexts.clear();
    dummy.resetAll(snapPositionToCenter: true);

    const double spawnRadius = 360.0;
    final int count = safeList.length;

    for (int i = 0; i < count; i++) {
      final double angle = count == 1
          ? math.pi * 0.75
          : math.pi * 0.55 + (i / (count - 1)) * (math.pi * 0.90);
      final Offset pos = Offset(
        math.cos(angle) * spawnRadius,
        math.sin(angle) * spawnRadius,
      );
      final Offset toDummy = normalizeVec(dummy.position - pos);

      slots.add(
        ArenaPlayerSlot(
          slotId: 'slot_$i',
          playerName: i == 0 ? localUserName : 'P${i + 1}',
          champion: safeList[i],
          position: pos,
          facingDir: toDummy,
        ),
      );
    }

    WomboUniqueKits.initializePersistentProps(this);
    activeSlotIndex = 0;
    joystickVector = Offset.zero;
    notifyHudNow();
    notifyListeners();
  }

  void selectSlot(int index) {
    if (isOnlineRoom) return;
    if (index < 0 || index >= slots.length || index == activeSlotIndex) return;
    HapticFeedback.selectionClick();
    activeSlotIndex = index;
    notifyHudNow();
    notifyListeners();
  }

  /// Sincroniza la lista de jugadores conectados en una sala online (1 a 5 jugadores).
  void syncRemoteRoomPlayers(
    String selfSlotId,
    List<RemoteRoomPlayer> remotePlayers,
    bool remoteZeroCooldown,
    bool remoteRoomLocked,
  ) {
    isOnlineRoom = true;
    localSlotId = selfSlotId;
    zeroCooldownMode = remoteZeroCooldown;
    isRoomLocked = remoteRoomLocked;
    isLocalHost = remotePlayers.any((p) => p.slotId == selfSlotId && p.isHost);

    final Map<String, ArenaPlayerSlot> existingById = {
      for (final s in slots) s.slotId: s,
    };

    final List<ArenaPlayerSlot> nextSlots = [];
    for (final rp in remotePlayers) {
      final prev = existingById[rp.slotId];
      final champDef = WomboChampionCatalog.byId(rp.championId);
      if (prev != null && prev.champion.id == champDef.id) {
        if (rp.slotId != selfSlotId) {
          prev.position = Offset(rp.x, rp.y);
          prev.facingDir = Offset(rp.fx, rp.fy);
        }
        nextSlots.add(prev);
      } else {
        nextSlots.add(
          ArenaPlayerSlot(
            slotId: rp.slotId,
            playerName: rp.name,
            champion: champDef,
            position: prev != null && rp.slotId == selfSlotId
                ? prev.position
                : Offset(rp.x, rp.y),
            facingDir: Offset(rp.fx, rp.fy),
            totalDamageDealt: prev?.totalDamageDealt ?? 0.0,
            totalCcApplied: prev?.totalCcApplied ?? 0.0,
            abilitiesLanded: prev?.abilitiesLanded ?? 0,
            passiveProcs: prev?.passiveProcs ?? 0,
          ),
        );
      }
    }

    if (nextSlots.isNotEmpty) {
      slots
        ..clear()
        ..addAll(nextSlots);
      final int myIdx = slots.indexWhere((s) => s.slotId == selfSlotId);
      activeSlotIndex = myIdx >= 0 ? myIdx : 0;
      WomboUniqueKits.initializePersistentProps(this);
    }

    notifyHudNow();
    notifyListeners();
  }

  void applyRemoteMove(String slotId, Offset pos, Offset facingDir) {
    if (slotId == localSlotId) return;
    final slot = findSlotById(slotId);
    if (slot == null) return;
    slot.position = clampToWorld(pos);
    slot.facingDir = facingDir;
  }

  void applyRemoteCast(
    String slotId, {
    required int abilityIndex,
    Offset? castOrigin,
    Offset? castDir,
  }) {
    if (slotId == localSlotId) return;
    final int idx = slots.indexWhere((s) => s.slotId == slotId);
    if (idx < 0) return;
    final slot = slots[idx];
    if (castOrigin != null) {
      slot.position = clampToWorld(castOrigin);
    }
    if (castDir != null && castDir.distance > 0.01) {
      slot.facingDir = normalizeVec(castDir);
    }
    if (abilityIndex == 4) {
      castBasicAttack(slotIndex: idx);
    } else if (abilityIndex == 5) {
      castIgnite(slotIndex: idx);
    } else {
      castAbility(abilityIndex: abilityIndex, slotIndex: idx);
    }
  }

  void applyRemoteFlash(String slotId, Offset newPos) {
    if (slotId == localSlotId) return;
    final slot = findSlotById(slotId);
    if (slot == null) return;
    final Offset oldPos = slot.position;
    slot.lastFlashOrigin = oldPos;
    slot.flashVfxTimer = 0.40;
    slot.position = clampToWorld(newPos);
    WomboUniqueKits.onPlayerFlashed(this, slot, oldPos, slot.position);
    floatingTexts.add(
      ArenaFloatingText(
        text: '¡FLASH!',
        position: slot.position + const Offset(0, -56),
        color: const Color(0xFFFDE047),
        fontSize: 17,
      ),
    );
  }

  void applyRemoteZeroCooldown(bool enabled) {
    zeroCooldownMode = enabled;
    if (zeroCooldownMode) {
      for (final slot in slots) {
        slot.resetCooldowns();
      }
    }
    notifyHudNow();
    notifyListeners();
  }

  void toggleZeroCooldown() {
    zeroCooldownMode = !zeroCooldownMode;
    if (zeroCooldownMode) {
      for (final slot in slots) {
        slot.resetCooldowns();
      }
    }
    notifyHudNow();
    notifyListeners();
  }

  void resetDummyAndStats() {
    HapticFeedback.lightImpact();
    dummy.resetAll(snapPositionToCenter: true);
    dummy.lastComboDamage = 0;
    dummy.lastComboEffectiveCc = 0;
    dummy.lastComboOverlappedCc = 0;
    dummy.lastComboDps = 0;
    for (final slot in slots) {
      slot.resetStats();
      slot.resetCooldowns();
    }
    activeAbilities.clear();
    props.clear();
    floatingTexts.clear();
    WomboUniqueKits.initializePersistentProps(this);
    notifyHudNow();
    notifyListeners();
  }

  void setJoystick(Offset deltaNormalized) {
    final double mag = deltaNormalized.distance;
    if (mag > 0.12) {
      final Offset dir = deltaNormalized / mag;
      joystickVector = dir;
      activeSlot.facingDir = dir;
    } else {
      joystickVector = Offset.zero;
    }
  }

  bool castFlash({int? slotIndex}) {
    final ArenaPlayerSlot slot = slots[slotIndex ?? activeSlotIndex];
    if (slot.flashCooldown > 0 && !zeroCooldownMode) return false;

    HapticFeedback.lightImpact();
    final Offset oldPos = slot.position;
    slot.flashCooldown = zeroCooldownMode ? 0.0 : flashMaxCooldown;
    slot.lastFlashOrigin = oldPos;
    slot.flashVfxTimer = 0.40;

    final Offset dir = joystickVector.distance > 0.15
        ? joystickVector
        : normalizeVec(dummy.position - slot.position);

    slot.position = clampToWorld(slot.position + dir * 310.0);
    slot.facingDir = normalizeVec(dummy.position - slot.position);

    // Soporta combos reales con Flash (ej. Gragas E+Flash, Jarvan E+Q+Flash, Lee Sin R+Flash)
    WomboUniqueKits.onPlayerFlashed(this, slot, oldPos, slot.position);

    floatingTexts.add(
      ArenaFloatingText(
        text: '¡FLASH!',
        position: slot.position + const Offset(0, -56),
        color: const Color(0xFFFDE047),
        fontSize: 17,
      ),
    );
    notifyHudNow();
    notifyListeners();
    return true;
  }

  /// Ataque Básico v2: soporta Básicos Empoderados (`EmpoweredAutoSpec`), Cohetes de Jinx, Plumas de Xayah, etc.
  bool castBasicAttack({int? slotIndex}) {
    final ArenaPlayerSlot slot = slots[slotIndex ?? activeSlotIndex];
    if (slot.basicAttackCooldown > 0 && !zeroCooldownMode) return false;

    final EmpoweredAutoSpec? emp =
        (slot.empoweredAutoCharges > 0 && slot.empoweredAutoTimer > 0)
            ? slot.activeEmpoweredAuto
            : null;

    final Offset toDummy = dummy.position - slot.position;
    final double dist = toDummy.distance;
    final Offset dir = dist > 0.001 ? (toDummy / dist) : slot.facingDir;
    slot.facingDir = dir;

    final bool isMelee = slot.champion.isMelee;
    final double rocketRangeBonus =
        (slot.champion.id == 'jinx' && slot.jinxRocketsActive) ? 110.0 : 0.0;
    final double maxRange =
        slot.champion.attackRange + (emp?.bonusRange ?? 0.0) + rocketRangeBonus;

    // Auto-walk corto estilo Wild Rift (o mini-salto en ataques empoderados como Garen Q)
    if (dist > maxRange + PracticeDummyState.hitboxRadius * 0.6) {
      final double maxStep = emp != null ? 155.0 : (isMelee ? 120.0 : 95.0);
      final double step = math.min(dist - maxRange, maxStep);
      if (step > 0) {
        slot.position = clampToWorld(slot.position + dir * step);
      }
      final double newDist = (dummy.position - slot.position).distance;
      if (newDist > maxRange + PracticeDummyState.hitboxRadius * 0.6) {
        floatingTexts.add(
          ArenaFloatingText(
            text: isMelee ? '¡Acércate (Cuerpo a cuerpo)!' : 'Fuera de rango',
            position: slot.position + const Offset(0, -58),
            color: Colors.white70,
            fontSize: 13.5,
            duration: 0.7,
          ),
        );
        notifyHudNow();
        notifyListeners();
        return false;
      }
    }

    final double speedMult = emp?.attackSpeedMult ?? 1.0;
    final double baseCd = isMelee ? 0.58 : 0.62;
    slot.basicAttackCooldown =
        zeroCooldownMode ? 0.16 : (baseCd / math.max(0.5, speedMult));
    HapticFeedback.selectionClick();

    double aaDamage = isMelee ? 105.0 : 95.0;
    CcType aaCc = CcType.none;
    double aaCcDur = 0.0;
    double slashRadius = 155.0;

    if (emp != null) {
      aaDamage += emp.bonusDamage;
      aaCc = emp.onHitCc;
      aaCcDur = emp.onHitCcDuration;
      if (emp.cleaveRadius > 0) {
        slashRadius = emp.cleaveRadius;
      }
      slot.empoweredAutoCharges--;
      if (slot.empoweredAutoCharges <= 0) {
        slot.empoweredAutoTimer = 0.0;
        slot.activeEmpoweredAuto = null;
      }
    }

    if (slot.champion.id == 'jinx' && slot.jinxRocketsActive) {
      aaDamage = (aaDamage * 1.15).roundToDouble();
    }

    if (isMelee) {
      final WomboAbilityDef meleeDef = WomboAbilityDef(
        id: emp != null ? 'basic_melee_emp' : 'basic_melee',
        keyLabel: 'AA',
        name: emp != null ? 'Golpe Empoderado' : 'Golpe Cuerpo a Cuerpo',
        physicsKind: AbilityPhysicsKind.meleeSlash,
        primaryColor: slot.champion.themeColor,
        accentColor: Colors.white,
        cooldown: baseCd,
        castDuration: 0.04,
        range: maxRange,
        radius: math.max(slashRadius, maxRange + 20),
        lingerDuration: 0.22,
        damage: aaDamage,
        ccType: aaCc,
        ccDuration: aaCcDur,
        coneAngleRad: 1.65,
      );

      activeAbilities.add(
        ActiveCastAbility(
          casterSlotId: slot.slotId,
          casterName: slot.champion.name,
          champion: slot.champion,
          ability: meleeDef,
          origin: slot.position,
          target: slot.position + dir * 135.0,
          direction: dir,
          actualFlightDistance: 135.0,
        ),
      );
    } else {
      final bool isRocket = slot.champion.id == 'jinx' && slot.jinxRocketsActive;
      final WomboAbilityDef rangedDef = WomboAbilityDef(
        id: isRocket ? 'basic_jinx_rocket' : 'basic_ranged',
        keyLabel: 'AA',
        name: isRocket ? 'Cohete Espinas' : 'Ataque Básico',
        physicsKind: AbilityPhysicsKind.linearProjectile,
        primaryColor: slot.champion.themeColor,
        accentColor: const Color(0xFF7DD3FC),
        cooldown: baseCd,
        castDuration: 0.04,
        range: maxRange + 85.0,
        radius: isRocket ? 42 : 24,
        travelSpeed: isRocket ? 1850 : 2150,
        damage: aaDamage,
        ccType: aaCc,
        ccDuration: aaCcDur,
      );

      activeAbilities.add(
        ActiveCastAbility(
          casterSlotId: slot.slotId,
          casterName: slot.champion.name,
          champion: slot.champion,
          ability: rangedDef,
          origin: slot.position,
          target: slot.position + dir * rangedDef.range,
          direction: dir,
          actualFlightDistance: rangedDef.range,
        ),
      );
    }

    WomboUniqueKits.onBasicAttackFired(this, slot, dir);
    notifyHudNow();
    notifyListeners();
    return true;
  }

  /// Hechizo de Invocador: Prender (Ignite) - daño verdadero sobre el Maniquí.
  bool castIgnite({int? slotIndex}) {
    final ArenaPlayerSlot slot = slots[slotIndex ?? activeSlotIndex];
    if (slot.igniteCooldown > 0 && !zeroCooldownMode) return false;

    final Offset toDummy = dummy.position - slot.position;
    final double dist = toDummy.distance;
    final Offset dir = dist > 0.001 ? (toDummy / dist) : slot.facingDir;
    slot.facingDir = dir;
    slot.igniteCooldown = zeroCooldownMode ? 0.0 : 9.0;

    const WomboAbilityDef igniteDef = WomboAbilityDef(
      id: 'summoner_ignite',
      keyLabel: 'IGN',
      name: 'Prender',
      physicsKind: AbilityPhysicsKind.groundAoe,
      primaryColor: Color(0xFFF97316),
      accentColor: Color(0xFFEF4444),
      cooldown: 9.0,
      castDuration: 0.08,
      range: 680,
      radius: 105,
      lingerDuration: 0.45,
      damage: 210,
    );

    final double clampedDist = math.min(dist, igniteDef.range);
    final Offset target = clampToWorld(slot.position + dir * clampedDist);

    HapticFeedback.mediumImpact();
    activeAbilities.add(
      ActiveCastAbility(
        casterSlotId: slot.slotId,
        casterName: slot.champion.name,
        champion: slot.champion,
        ability: igniteDef,
        origin: slot.position,
        target: target,
        direction: dir,
        actualFlightDistance: clampedDist,
      ),
    );
    notifyHudNow();
    notifyListeners();
    return true;
  }

  /// Lanza cualquiera de las 4 habilidades (0=Q, 1=W, 2=E, 3=R), gestionando Recasts y Kits Únicos.
  bool castAbility({required int abilityIndex, int? slotIndex}) {
    final int safeIdx = abilityIndex.clamp(0, 3);
    final ArenaPlayerSlot slot = slots[slotIndex ?? activeSlotIndex];
    final WomboAbilityDef def = slot.champion.abilities[safeIdx];

    // 1. Verificar si es una detonación anticipada de zona desplegada (Lux E2, Gragas Q2, Ziggs W2)
    if (def.detonateOnRecast &&
        WomboSharedPhysics.tryDetonateDeployedZone(this, slot, safeIdx, def)) {
      notifyHudNow();
      notifyListeners();
      return true;
    }

    // 2. Verificar si está en enfriamiento (permitiendo Recast si recastTimers > 0)
    final bool isRecasting =
        slot.recastStages[safeIdx] > 0 && slot.recastTimers[safeIdx] > 0;
    if (!isRecasting && !zeroCooldownMode && slot.abilityCooldowns[safeIdx] > 0) {
      return false;
    }

    final Offset toDummy = dummy.position - slot.position;
    final double distToDummy = toDummy.distance;
    final Offset dir =
        distToDummy > 0.001 ? (toDummy / distToDummy) : slot.facingDir;
    slot.facingDir = dir;

    // 3. Delegar primero a Kits Únicos cuando corresponda
    if (def.physicsKind == AbilityPhysicsKind.customKit ||
        def.customMechanicId != null) {
      final bool handled = WomboUniqueKits.tryHandleAbilityCast(
        this,
        slot,
        safeIdx,
        def,
        dir,
        distToDummy,
      );
      if (handled) {
        HapticFeedback.selectionClick();
        notifyHudNow();
        notifyListeners();
        return true;
      }
      if (def.physicsKind == AbilityPhysicsKind.customKit) {
        notifyHudNow();
        notifyListeners();
        return false;
      }
    }

    // 4. Habilidades de Buff de Velocidad + Básicos Empoderados (Garen Q, Sett Q, Darius W, Leona Q, Blitz E)
    if (def.physicsKind == AbilityPhysicsKind.empoweredAutoBuff) {
      WomboSharedPhysics.activateEmpoweredAutoBuff(this, slot, safeIdx, def);
      HapticFeedback.selectionClick();
      notifyHudNow();
      notifyListeners();
      return true;
    }

    final int currentStage = isRecasting ? slot.recastStages[safeIdx] : 0;
    final double clampedDist = math.min(distToDummy, def.range);
    final Offset origin = slot.position;
    Offset target;
    double flightDist;

    switch (def.physicsKind) {
      case AbilityPhysicsKind.linearProjectile:
      case AbilityPhysicsKind.boomerangProjectile:
      case AbilityPhysicsKind.laserBeam:
      case AbilityPhysicsKind.coneChannel:
        target = origin + dir * def.range;
        flightDist = def.range;
        break;

      case AbilityPhysicsKind.hookAndPull:
        if (def.displacementMode == DisplacementMode.knockback ||
            def.displacementMode == DisplacementMode.carryAndSlam) {
          target = clampToWorld(origin + dir * clampedDist);
          flightDist = math.max(30.0, (target - origin).distance);
        } else {
          target = origin + dir * def.range;
          flightDist = def.range;
        }
        break;

      case AbilityPhysicsKind.groundAoe:
      case AbilityPhysicsKind.zoneProjectile:
      case AbilityPhysicsKind.dashImpact:
        target = clampToWorld(origin + dir * clampedDist);
        flightDist = math.max(30.0, (target - origin).distance);
        if (def.physicsKind == AbilityPhysicsKind.dashImpact) {
          slot.activeDashTimer =
              def.travelSpeed > 0 ? (flightDist / def.travelSpeed) : 0.22;
          slot.activeDashAbilityIdx = safeIdx;
          // Reposicionamiento en vivo si tiene un cast activo (ej. Aatrox Q + E)
          WomboSharedPhysics.shiftActiveSweetspotOnDash(this, slot, target - origin);
        }
        break;

      case AbilityPhysicsKind.selfBuff:
        target = origin;
        flightDist = 0.0;
        slot.empoweredTimer = 4.0;
        slot.buffVfxTimer = 0.45;
        break;

      case AbilityPhysicsKind.mobileSpinAura:
        target = origin;
        flightDist = 0.0;
        break;

      case AbilityPhysicsKind.sweetspotAttack:
        target = origin + dir * def.range;
        flightDist = def.range;
        break;

      case AbilityPhysicsKind.meleeSlash:
      case AbilityPhysicsKind.empoweredAutoBuff:
      case AbilityPhysicsKind.customKit:
        target = origin + dir * def.range;
        flightDist = def.range;
        break;
    }

    // Retroceso instantáneo del lanzador si aplica (ej. Caitlyn E)
    if (def.displacementMode == DisplacementMode.recoilCasterBack &&
        def.displacementDistance > 0) {
      slot.position =
          clampToWorld(slot.position - dir * def.displacementDistance);
    }

    // Gestión de Recast multi-etapa (ej. Ahri R1->R2->R3, Aatrox Q1->Q2->Q3)
    if (def.maxRecastStages > 1) {
      final int nextStage = currentStage + 1;
      if (nextStage < def.maxRecastStages) {
        slot.recastStages[safeIdx] = nextStage;
        slot.recastTimers[safeIdx] = def.recastWindow;
        slot.pendingCooldowns[safeIdx] = def.cooldown;
        slot.abilityCooldowns[safeIdx] = 0.22; // Breve bloqueo anti-doble-tap
      } else {
        slot.recastStages[safeIdx] = 0;
        slot.recastTimers[safeIdx] = 0.0;
        slot.abilityCooldowns[safeIdx] = zeroCooldownMode ? 0.0 : def.cooldown;
      }
    } else if (!zeroCooldownMode) {
      slot.abilityCooldowns[safeIdx] = def.cooldown;
    }

    HapticFeedback.selectionClick();

    activeAbilities.add(
      ActiveCastAbility(
        casterSlotId: slot.slotId,
        casterName: slot.champion.name,
        champion: slot.champion,
        ability: def,
        origin: origin,
        target: target,
        direction: dir,
        actualFlightDistance: flightDist,
        castStage: currentStage,
      ),
    );

    if (def.detonateOnRecast) {
      WomboSharedPhysics.spawnDetonableZoneProp(this, slot, safeIdx, def, target);
    }

    notifyHudNow();
    notifyListeners();
    return true;
  }

  void update(double dt) {
    final double safeDt = dt.clamp(0.0, 0.05);

    // 1. Movimiento del jugador activo (con cálculo real de buffs direccionales estilo Sett Q)
    if (joystickVector != Offset.zero) {
      double speedMult = activeSlot.empoweredTimer > 0 ? 1.15 : 1.0;
      if (activeSlot.moveSpeedTimer > 0 && activeSlot.moveSpeedBonus > 0) {
        if (activeSlot.moveSpeedTowardDummyOnly) {
          final Offset toDummy = normalizeVec(dummy.position - activeSlot.position);
          final double dot =
              joystickVector.dx * toDummy.dx + joystickVector.dy * toDummy.dy;
          if (dot > 0.25) {
            speedMult += activeSlot.moveSpeedBonus;
          } else {
            speedMult += activeSlot.moveSpeedBonus * 0.35;
          }
        } else {
          speedMult += activeSlot.moveSpeedBonus;
        }
      }
      final Offset nextPos =
          activeSlot.position + joystickVector * baseMoveSpeed * speedMult * safeDt;
      activeSlot.position = clampToWorld(nextPos);
    }

    // 2. Actualizar cooldowns, recasts, rastros y timers de todos los slots
    for (final slot in slots) {
      for (int i = 0; i < 4; i++) {
        if (slot.abilityCooldowns[i] > 0) {
          slot.abilityCooldowns[i] =
              math.max(0.0, slot.abilityCooldowns[i] - safeDt);
        }
        if (slot.recastTimers[i] > 0) {
          slot.recastTimers[i] = math.max(0.0, slot.recastTimers[i] - safeDt);
          if (slot.recastTimers[i] <= 0 && slot.recastStages[i] > 0) {
            slot.recastStages[i] = 0;
            if (!zeroCooldownMode) {
              slot.abilityCooldowns[i] = slot.pendingCooldowns[i];
            }
          }
        }
      }
      if (slot.basicAttackCooldown > 0) {
        slot.basicAttackCooldown =
            math.max(0.0, slot.basicAttackCooldown - safeDt);
      }
      if (slot.igniteCooldown > 0) {
        slot.igniteCooldown = math.max(0.0, slot.igniteCooldown - safeDt);
      }
      if (slot.flashCooldown > 0) {
        slot.flashCooldown = math.max(0.0, slot.flashCooldown - safeDt);
      }
      if (slot.flashVfxTimer > 0) {
        slot.flashVfxTimer = math.max(0.0, slot.flashVfxTimer - safeDt);
      }
      if (slot.empoweredTimer > 0) {
        slot.empoweredTimer = math.max(0.0, slot.empoweredTimer - safeDt);
      }
      if (slot.buffVfxTimer > 0) {
        slot.buffVfxTimer = math.max(0.0, slot.buffVfxTimer - safeDt);
      }
      if (slot.empoweredAutoTimer > 0) {
        slot.empoweredAutoTimer =
            math.max(0.0, slot.empoweredAutoTimer - safeDt);
        if (slot.empoweredAutoTimer <= 0) {
          slot.empoweredAutoCharges = 0;
          slot.activeEmpoweredAuto = null;
        }
      }
      if (slot.moveSpeedTimer > 0) {
        slot.moveSpeedTimer = math.max(0.0, slot.moveSpeedTimer - safeDt);
        if (slot.moveSpeedTimer <= 0) {
          slot.moveSpeedBonus = 0.0;
        }
      }
      if (slot.unstoppableTimer > 0) {
        slot.unstoppableTimer = math.max(0.0, slot.unstoppableTimer - safeDt);
      }
      if (slot.activeDashTimer > 0) {
        slot.activeDashTimer = math.max(0.0, slot.activeDashTimer - safeDt);
        if (slot.activeDashTimer <= 0) {
          slot.activeDashAbilityIdx = -1;
        }
      }
      if (slot.samiraStyleTimer > 0) {
        slot.samiraStyleTimer = math.max(0.0, slot.samiraStyleTimer - safeDt);
        if (slot.samiraStyleTimer <= 0) {
          slot.samiraStyleRank = 0;
          slot.lastSamiraHitKey = '';
        }
      }

      // Muestreo ligero de historial de posición (sombra de Ekko R)
      slot.trailSampleAccum += safeDt;
      if (slot.trailSampleAccum >= 0.15) {
        slot.trailSampleAccum = 0.0;
        slot.positionTrail.add(slot.position);
        if (slot.positionTrail.length > 20) {
          slot.positionTrail.removeAt(0);
        }
      }
    }

    // 3. Física dinámica del Maniquí + Estados de CC + Marcas Cooperativas
    _updateDummyPhysicsAndMarks(safeDt);

    // 4. Ventana de combate del combo (se archiva tras 4s sin golpes ni CC y regresa suave al centro)
    if (dummy.inCombat) {
      dummy.comboElapsed += safeDt;
      dummy.timeSinceLastHit += safeDt;
      if (dummy.timeSinceLastHit >= combatResetSeconds &&
          dummy.activeCcRemaining <= 0 &&
          dummy.drowsyTimer <= 0) {
        dummy.lastComboDamage = dummy.totalDamage;
        dummy.lastComboEffectiveCc = dummy.effectiveCcSeconds;
        dummy.lastComboOverlappedCc = dummy.overlappedCcSeconds;
        dummy.lastComboDps = dummy.currentDps;
        dummy.resetAll(snapPositionToCenter: false);
        for (final slot in slots) {
          slot.resetStats();
        }
        notifyHudNow();
      }
    }

    // 5. Actualizar objetos desplegados en la Arena (`ArenaProp`)
    WomboUniqueKits.updateArenaProps(this, safeDt);

    // 6. Actualizar física compartida y única de todas las habilidades activas
    for (int i = activeAbilities.length - 1; i >= 0; i--) {
      final ActiveCastAbility cast = activeAbilities[i];
      cast.elapsed += safeDt;
      final bool finished = _updateAbilityPhysics(cast, safeDt);
      if (finished) {
        if (cast.carryingDummy && dummy.carriedBySlotId == cast.casterSlotId) {
          dummy.carriedBySlotId = null;
        }
        activeAbilities.removeAt(i);
      }
    }

    // 7. Actualizar textos flotantes
    for (int i = floatingTexts.length - 1; i >= 0; i--) {
      final ArenaFloatingText ft = floatingTexts[i];
      ft.elapsed += safeDt;
      ft.position = ft.position.translate(0, -48 * safeDt);
      if (ft.elapsed >= ft.duration) {
        floatingTexts.removeAt(i);
      }
    }

    // 8. Sincronizar HUD a ~10 Hz
    _hudSyncAccum += safeDt;
    if (_hudSyncAccum >= 0.1) {
      _hudSyncAccum = 0.0;
      notifyHudNow();
    }

    notifyListeners();
  }

  void _updateDummyPhysicsAndMarks(double safeDt) {
    // Si un campeón lleva agarrado al maniquí en el aire (Sett R, Vi R)
    if (dummy.carriedBySlotId != null) {
      final carrier = findSlotById(dummy.carriedBySlotId!);
      if (carrier != null) {
        dummy.position =
            clampToWorld(carrier.position + carrier.facingDir * 44.0);
        dummy.velocity = Offset.zero;
      } else {
        dummy.carriedBySlotId = null;
      }
    } else if (dummy.velocity.distance > 3.0) {
      dummy.position = clampToWorld(dummy.position + dummy.velocity * safeDt);
      final double decay = math.max(0.0, 1.0 - 7.5 * safeDt);
      dummy.velocity = dummy.velocity * decay;
      if (dummy.velocity.distance <= 3.0) {
        dummy.velocity = Offset.zero;
      }
    } else if (dummy.returningToCenter && !dummy.inCombat) {
      final Offset toZero = Offset.zero - dummy.position;
      if (toZero.distance < 4.0) {
        dummy.position = Offset.zero;
        dummy.returningToCenter = false;
      } else {
        dummy.position = dummy.position + toZero * math.min(1.0, 4.5 * safeDt);
      }
    } else if (dummy.activeCcRemaining > 0 && dummy.forcedWalkAnchor != null) {
      // Movimiento lento involuntario en Charm (camina hacia el campeón) o Fear (huye)
      if (dummy.activeCcType == CcType.charm) {
        final Offset dir =
            normalizeVec(dummy.forcedWalkAnchor! - dummy.position);
        if ((dummy.forcedWalkAnchor! - dummy.position).distance > 85.0) {
          dummy.position = clampToWorld(dummy.position + dir * 92.0 * safeDt);
        }
      } else if (dummy.activeCcType == CcType.fear) {
        final Offset dir =
            normalizeVec(dummy.position - dummy.forcedWalkAnchor!);
        dummy.position = clampToWorld(dummy.position + dir * 105.0 * safeDt);
      }
    }

    if (dummy.hitFlashTimer > 0) {
      dummy.hitFlashTimer = math.max(0.0, dummy.hitFlashTimer - safeDt);
    }
    if (dummy.slowRemaining > 0) {
      dummy.slowRemaining = math.max(0.0, dummy.slowRemaining - safeDt);
    }
    if (dummy.silenceRemaining > 0) {
      dummy.silenceRemaining = math.max(0.0, dummy.silenceRemaining - safeDt);
    }
    if (dummy.recentlyDamagedTimer > 0) {
      dummy.recentlyDamagedTimer =
          math.max(0.0, dummy.recentlyDamagedTimer - safeDt);
    }

    // Timers de marcas cooperativas y de campeones
    if (dummy.brittleTimer > 0) {
      dummy.brittleTimer = math.max(0.0, dummy.brittleTimer - safeDt);
      if (dummy.brittleTimer <= 0) dummy.isBrittle = false;
    }
    if (dummy.braumTimer > 0) {
      dummy.braumTimer = math.max(0.0, dummy.braumTimer - safeDt);
      if (dummy.braumTimer <= 0) dummy.braumStacks = 0;
    }
    if (dummy.braumImmunityTimer > 0) {
      dummy.braumImmunityTimer =
          math.max(0.0, dummy.braumImmunityTimer - safeDt);
    }
    if (dummy.dariusTimer > 0) {
      dummy.dariusTimer = math.max(0.0, dummy.dariusTimer - safeDt);
      if (dummy.dariusTimer <= 0) dummy.dariusStacks = 0;
    }
    if (dummy.brandAblazeTimer > 0) {
      dummy.brandAblazeTimer = math.max(0.0, dummy.brandAblazeTimer - safeDt);
      if (dummy.brandAblazeTimer <= 0 && dummy.brandExplosionTimer <= 0) {
        dummy.brandStacks = 0;
      }
    }
    if (dummy.brandExplosionTimer > 0) {
      dummy.brandExplosionTimer -= safeDt;
      if (dummy.brandExplosionTimer <= 0) {
        dummy.brandExplosionTimer = 0.0;
        dummy.brandStacks = 0;
        _triggerBrandThreeStackExplosion();
      }
    }
    if (dummy.varusBlightTimer > 0) {
      dummy.varusBlightTimer = math.max(0.0, dummy.varusBlightTimer - safeDt);
      if (dummy.varusBlightTimer <= 0) dummy.varusBlightStacks = 0;
    }
    if (dummy.ezrealFluxTimer > 0) {
      dummy.ezrealFluxTimer = math.max(0.0, dummy.ezrealFluxTimer - safeDt);
    }
    if (dummy.luxIlluminationTimer > 0) {
      dummy.luxIlluminationTimer =
          math.max(0.0, dummy.luxIlluminationTimer - safeDt);
    }
    if (dummy.dianaMoonlightTimer > 0) {
      dummy.dianaMoonlightTimer =
          math.max(0.0, dummy.dianaMoonlightTimer - safeDt);
    }
    if (dummy.leeSonicTimer > 0) {
      dummy.leeSonicTimer = math.max(0.0, dummy.leeSonicTimer - safeDt);
      if (dummy.leeSonicTimer <= 0) dummy.leeSonicSlotId = null;
    }
    if (dummy.threshHookTimer > 0) {
      dummy.threshHookTimer = math.max(0.0, dummy.threshHookTimer - safeDt);
      if (dummy.threshHookTimer <= 0) dummy.threshHookSlotId = null;
    }

    // Somnolencia -> Dormido diferido (Lillia R)
    if (dummy.drowsyTimer > 0) {
      dummy.drowsyTimer -= safeDt;
      if (dummy.drowsyTimer <= 0 && dummy.pendingSleepDuration > 0) {
        final double dur = dummy.pendingSleepDuration;
        dummy.pendingSleepDuration = 0.0;
        applyDirectCcToDummy(
          CcType.sleep,
          dur,
          casterSlotId: dummy.sleepCasterSlotId,
          popupLabel: '¡DORMIDO! (${dur.toStringAsFixed(1)}s)',
        );
      }
    }

    // Temporizador activo de CC principal
    if (dummy.activeCcRemaining > 0) {
      final double ccStep = math.min(safeDt, dummy.activeCcRemaining);
      if (dummy.activeCcType.isHardCc) {
        dummy.effectiveCcSeconds += ccStep;
      }
      dummy.activeCcRemaining = math.max(0.0, dummy.activeCcRemaining - safeDt);
      if (dummy.activeCcRemaining <= 0) {
        dummy.activeCcType = CcType.none;
        dummy.activeCcMaxDuration = 0.0;
        dummy.forcedWalkAnchor = null;
      }
    }
  }

  void _triggerBrandThreeStackExplosion() {
    final slot =
        dummy.brandOwnerSlotId != null ? findSlotById(dummy.brandOwnerSlotId!) : null;
    const double burst = 260.0;
    dummy.totalDamage += burst;
    dummy.hitFlashTimer = 0.24;
    if (slot != null) {
      slot.totalDamageDealt += burst;
      slot.passiveProcs++;
    }
    floatingTexts.add(
      ArenaFloatingText(
        text: '¡LLAMARADA DETONADA! (-260)',
        position: dummy.position + const Offset(0, -116),
        color: const Color(0xFFEF4444),
        fontSize: 19,
        duration: 1.15,
      ),
    );
    notifyHudNow();
  }

  /// Actualiza la física reutilizable según `AbilityPhysicsKind`.
  bool _updateAbilityPhysics(ActiveCastAbility cast, double dt) {
    final WomboAbilityDef def = cast.ability;
    final double activeTime = cast.activeElapsed;

    switch (def.physicsKind) {
      case AbilityPhysicsKind.customKit:
        return WomboUniqueKits.updateCustomAbility(this, cast, dt);

      case AbilityPhysicsKind.sweetspotAttack:
        return WomboSharedPhysics.updateSweetspotAttack(this, cast, dt);

      case AbilityPhysicsKind.mobileSpinAura:
        return WomboSharedPhysics.updateMobileSpinAura(this, cast, dt);

      case AbilityPhysicsKind.boomerangProjectile:
        return WomboSharedPhysics.updateBoomerangProjectile(this, cast, dt);

      case AbilityPhysicsKind.hookAndPull:
        return WomboSharedPhysics.updateHookAndPull(this, cast, dt);

      case AbilityPhysicsKind.empoweredAutoBuff:
        return true;

      case AbilityPhysicsKind.meleeSlash:
        if (!cast.isCasting && !cast.hasImpacted) {
          cast.hasImpacted = true;
          if (isDummyInsideCone(
            cast.origin,
            cast.direction,
            def.radius,
            def.coneAngleRad,
          )) {
            applyHitToDummy(cast, def.damage, def.ccType, def.ccDuration);
          }
        }
        return !cast.isCasting && activeTime >= def.lingerDuration;

      case AbilityPhysicsKind.selfBuff:
        if (!cast.isCasting && !cast.hasImpacted) {
          cast.hasImpacted = true;
          final double dist = (dummy.position - cast.origin).distance;
          if (def.damage > 0 &&
              dist <= def.radius + PracticeDummyState.hitboxRadius) {
            applyHitToDummy(cast, def.damage, def.ccType, def.ccDuration);
          } else {
            floatingTexts.add(
              ArenaFloatingText(
                text: '${def.keyLabel} ACTIVO',
                position: cast.origin + const Offset(0, -60),
                color: def.primaryColor,
                fontSize: 15,
              ),
            );
          }
        }
        return !cast.isCasting && activeTime >= def.lingerDuration;

      case AbilityPhysicsKind.groundAoe:
        if (!cast.isCasting && !cast.hasImpacted) {
          cast.hasImpacted = true;
          final double dist = (dummy.position - cast.target).distance;
          if (def.perimeterOnlyHit) {
            // Anillo perimetral hueco real (ej. Jaula de Veigar E, Thresh R)
            final double ringDelta = (dist - def.radius).abs();
            if (ringDelta <= 58.0 + PracticeDummyState.hitboxRadius * 0.5) {
              dummy.velocity = Offset.zero;
              applyHitToDummy(cast, def.damage, def.ccType, def.ccDuration);
            }
          } else if (dist <= def.radius + PracticeDummyState.hitboxRadius * 0.7) {
            if (def.displacementMode != DisplacementMode.none) {
              WomboSharedPhysics.applyDisplacementEffect(
                this,
                cast,
                def.displacementMode,
                def.displacementDistance,
                centerOverride: cast.target,
              );
            }
            applyHitToDummy(cast, def.damage, def.ccType, def.ccDuration);
          } else if (def.outerRadius > 0 &&
              dist <= def.outerRadius + PracticeDummyState.hitboxRadius * 0.6) {
            applyHitToDummy(
              cast,
              (def.damage * 0.65).roundToDouble(),
              CcType.slow,
              1.0,
            );
          }
        }
        return !cast.isCasting && activeTime >= def.lingerDuration;

      case AbilityPhysicsKind.laserBeam:
        if (!cast.isCasting && !cast.hasImpacted) {
          cast.hasImpacted = true;
          final double perpDist =
              distancePointToSegment(dummy.position, cast.origin, cast.target);
          if (perpDist <= def.radius + PracticeDummyState.hitboxRadius * 0.7) {
            applyHitToDummy(cast, def.damage, def.ccType, def.ccDuration);
          }
        }
        return !cast.isCasting && activeTime >= def.lingerDuration;

      case AbilityPhysicsKind.linearProjectile:
        if (cast.isCasting) return false;
        final double travelled = def.travelSpeed * activeTime;
        cast.currentPos = cast.origin + cast.direction * travelled;
        if (!cast.hasImpacted) {
          final double dist = (dummy.position - cast.currentPos).distance;
          if (dist <= def.radius + PracticeDummyState.hitboxRadius * 0.7) {
            cast.hasImpacted = true;
            double ccDur = def.ccDuration;
            // Escalado real con distancia recorrida (ej. Flecha de Cristal de Ashe R)
            if (def.scalesStunWithDistance && ccDur > 0) {
              final double distScale = (travelled / 750.0).clamp(0.55, 1.45);
              ccDur = double.parse((ccDur * distScale).toStringAsFixed(2));
            }
            applyHitToDummy(cast, def.damage, def.ccType, ccDur);
            if (!def.piercesDummy && def.radius < 80) return true;
          }
        }
        return travelled >= cast.actualFlightDistance;

      case AbilityPhysicsKind.zoneProjectile:
        if (cast.isCasting) return false;
        final double flightDuration = def.travelSpeed > 0
            ? (cast.actualFlightDistance / def.travelSpeed)
            : 0.0;
        if (activeTime < flightDuration) {
          cast.currentPos =
              cast.origin + cast.direction * (def.travelSpeed * activeTime);
          return false;
        }
        cast.currentPos = cast.target;
        if (!cast.hasImpacted && !def.detonateOnRecast) {
          cast.hasImpacted = true;
          final double dist = (dummy.position - cast.target).distance;
          if (dist <= def.radius + PracticeDummyState.hitboxRadius * 0.7) {
            if (def.displacementMode != DisplacementMode.none) {
              WomboSharedPhysics.applyDisplacementEffect(
                this,
                cast,
                def.displacementMode,
                def.displacementDistance,
                centerOverride: cast.target,
              );
            }
            applyHitToDummy(cast, def.damage, def.ccType, def.ccDuration);
          }
        }
        return activeTime >= (flightDuration + def.lingerDuration);

      case AbilityPhysicsKind.dashImpact:
        if (cast.isCasting) return false;
        final double flightDuration = def.travelSpeed > 0
            ? (cast.actualFlightDistance / def.travelSpeed)
            : 0.0;
        final ArenaPlayerSlot? casterSlot = findSlotById(cast.casterSlotId);

        if (activeTime < flightDuration) {
          cast.currentPos =
              cast.origin + cast.direction * (def.travelSpeed * activeTime);
          if (casterSlot != null) {
            casterSlot.position = clampToWorld(cast.currentPos);
          }
          return false;
        }

        cast.currentPos = cast.target;
        if (casterSlot != null && !cast.hasImpacted) {
          final Offset stopPos = cast.target - cast.direction * 65.0;
          casterSlot.position = clampToWorld(stopPos);
        }

        if (!cast.hasImpacted) {
          cast.hasImpacted = true;
          final double dist = (dummy.position - cast.target).distance;
          if (dist <= def.radius + PracticeDummyState.hitboxRadius * 0.75) {
            if (def.displacementMode != DisplacementMode.none) {
              WomboSharedPhysics.applyDisplacementEffect(
                this,
                cast,
                def.displacementMode,
                def.displacementDistance,
                centerOverride: cast.origin,
              );
            }
            double dmg = def.damage;
            bool airborneCombo = false;
            if (def.requiresAirborneBonus &&
                dummy.activeCcType.isAirborne &&
                dummy.activeCcRemaining > 0) {
              dmg = (dmg * 1.25).roundToDouble();
              airborneCombo = true;
            }
            applyHitToDummy(
              cast,
              dmg,
              def.ccType,
              def.ccDuration,
              bonusLabel: airborneCombo ? '¡WOMBO AÉREO!' : null,
            );
          }
        }
        return activeTime >= (flightDuration + def.lingerDuration);

      case AbilityPhysicsKind.coneChannel:
        if (cast.isCasting) return false;
        final int totalTicks = math.max(1, def.channelTicks);
        final double tickInterval = def.lingerDuration / totalTicks;
        final int expectedTicks =
            ((activeTime / tickInterval).floor() + 1).clamp(0, totalTicks);

        while (cast.ticksApplied < expectedTicks) {
          cast.ticksApplied++;
          if (isDummyInsideCone(
            cast.origin,
            cast.direction,
            def.range,
            def.coneAngleRad,
          )) {
            if (cast.ticksApplied == 1 &&
                def.displacementMode != DisplacementMode.none) {
              WomboSharedPhysics.applyDisplacementEffect(
                this,
                cast,
                def.displacementMode,
                def.displacementDistance,
                centerOverride: cast.origin,
              );
            }
            final double tickDmg = (def.damage / totalTicks).roundToDouble();
            applyHitToDummy(
              cast,
              tickDmg,
              cast.ticksApplied == 1 ? def.ccType : CcType.none,
              cast.ticksApplied == 1 ? def.ccDuration : 0.0,
            );
          }
        }
        return activeTime >= def.lingerDuration;
    }
  }

  /// Aplica un impacto real al Maniquí resolviendo Pasivas, Quebradizo (Ornn), Conmoción (Braum) y Chain-CC.
  void applyHitToDummy(
    ActiveCastAbility cast,
    double baseDamage,
    CcType ccType,
    double ccDuration, {
    String? bonusLabel,
  }) {
    if (!dummy.inCombat) {
      dummy.inCombat = true;
      dummy.comboElapsed = 0.0;
    }
    dummy.returningToCenter = false;
    dummy.timeSinceLastHit = 0.0;
    dummy.hitFlashTimer = 0.18;

    final ArenaPlayerSlot? casterSlot = findSlotById(cast.casterSlotId);
    double finalDamage = baseDamage;
    CcType finalCcType = ccType;
    double finalCcDuration = ccDuration;
    String? passivePopup;

    // 1. Interacciones específicas de campeón antes de cerrar el daño
    final hookMod = WomboUniqueKits.modifyIncomingHit(
      this,
      casterSlot,
      cast,
      finalDamage,
      finalCcType,
      finalCcDuration,
    );
    finalDamage = hookMod.damage;
    finalCcType = hookMod.ccType;
    finalCcDuration = hookMod.ccDuration;
    if (hookMod.popup != null) {
      passivePopup = hookMod.popup;
    }

    // 2. Despertar de Sueño (Lillia R): daño extra al romper el sueño
    if (dummy.activeCcType == CcType.sleep && dummy.activeCcRemaining > 0) {
      dummy.activeCcRemaining = 0.0;
      dummy.activeCcType = CcType.none;
      finalDamage += 155.0;
      passivePopup ??= '¡DESPERTAR ONÍRICO! (+155)';
    }

    // 3. Sinergia Cooperativa: QUEBRADIZO de Ornn (+30% duración de CC aliado + daño bonus)
    if (dummy.isBrittle &&
        (finalCcType.isHardCc ||
            (casterSlot?.champion.id == 'ornn' &&
                cast.ability.keyLabel == 'AA'))) {
      dummy.isBrittle = false;
      dummy.brittleTimer = 0.0;
      finalDamage += 145.0;
      if (finalCcType.isHardCc && finalCcDuration > 0) {
        finalCcDuration =
            double.parse((finalCcDuration * 1.30).toStringAsFixed(2));
      } else {
        finalCcType = CcType.knockup;
        finalCcDuration = 0.65;
        dummy.applyImpulse(cast.direction * 360.0);
      }
      passivePopup = '¡QUEBRADIZO DETONADO! (+145 / +30% CC)';
    }

    // 4. Sinergia Cooperativa: GOLPES CONMOCIONANTES de Braum (4 básicos del equipo aturden)
    if (dummy.braumImmunityTimer <= 0) {
      final bool isBraumStarter = casterSlot?.champion.id == 'braum' &&
          (cast.ability.keyLabel == 'AA' || cast.ability.keyLabel == 'Q');
      final bool isAllyBasicAttack =
          dummy.braumStacks > 0 && cast.ability.keyLabel == 'AA';
      if (isBraumStarter || isAllyBasicAttack) {
        dummy.braumStacks++;
        dummy.braumTimer = 4.0;
        if (dummy.braumStacks >= 4) {
          dummy.braumStacks = 0;
          dummy.braumTimer = 0.0;
          dummy.braumImmunityTimer = 5.0;
          finalDamage += 150.0;
          finalCcType = CcType.stun;
          finalCcDuration = math.max(finalCcDuration, 1.5);
          passivePopup = '¡PASIVA BRAUM 4/4 ATURDIDO! (+150)';
        }
      }
    }

    // 5. Bonus de SelfBuff clásico (+20% daño)
    if (casterSlot != null && casterSlot.empoweredTimer > 0) {
      finalDamage = (finalDamage * 1.20).roundToDouble();
      casterSlot.empoweredTimer = 0.0;
    }

    // 6. Ejecución de la Pasiva (P) declarativa del campeón
    if (casterSlot != null) {
      final WomboPassiveDef passive = casterSlot.champion.passive;
      switch (passive.kind) {
        case PassiveKind.threeHitBurst:
          casterSlot.passiveStacks++;
          if (casterSlot.passiveStacks >= 3) {
            casterSlot.passiveStacks = 0;
            casterSlot.passiveProcs++;
            finalDamage += passive.value;
            passivePopup ??=
                'PASIVA: ${passive.name} (+${passive.value.round()})';
          }
          break;

        case PassiveKind.ccBonusDamage:
          if (dummy.activeCcRemaining > 0 && dummy.activeCcType.isHardCc) {
            final double bonus = (finalDamage * 0.20).roundToDouble();
            finalDamage += bonus;
            casterSlot.passiveProcs++;
            passivePopup ??= 'PASIVA +${bonus.round()} (CC)';
          }
          break;

        case PassiveKind.spellblade:
          finalDamage += passive.value;
          casterSlot.passiveProcs++;
          break;

        case PassiveKind.burnDot:
          finalDamage += passive.value;
          casterSlot.passiveProcs++;
          break;

        case PassiveKind.cooldownRefund:
          for (int i = 0; i < 4; i++) {
            if (casterSlot.abilityCooldowns[i] > 0) {
              casterSlot.abilityCooldowns[i] =
                  math.max(0.0, casterSlot.abilityCooldowns[i] - 0.6);
            }
          }
          casterSlot.passiveProcs++;
          break;
      }
    }

    dummy.totalDamage += finalDamage;
    dummy.comboHitCount++;
    dummy.recentlyDamagedTimer = 4.0;

    if (casterSlot != null) {
      casterSlot.totalDamageDealt += finalDamage;
      casterSlot.abilitiesLanded++;
      WomboUniqueKits.onHitLandedPostDamage(this, casterSlot, cast, finalDamage);
    }

    // 7. Cálculo real de Chain-CC y CC solapado (desperdiciado)
    final bool hadOverlap = applyDirectCcToDummy(
      finalCcType,
      finalCcDuration,
      casterSlotId: cast.casterSlotId,
      sourceAnchor: casterSlot?.position ?? cast.origin,
    );

    HapticFeedback.lightImpact();

    final double offsetX = ((dummy.comboHitCount % 3) - 1) * 34.0;
    floatingTexts.add(
      ArenaFloatingText(
        text:
            '-${finalDamage.round()} (${cast.champion.name} ${cast.ability.keyLabel})',
        position: dummy.position + Offset(offsetX, -72),
        color: cast.ability.primaryColor,
        fontSize: 18,
      ),
    );

    if (bonusLabel != null) {
      floatingTexts.add(
        ArenaFloatingText(
          text: bonusLabel,
          position: dummy.position + const Offset(0, -112),
          color: const Color(0xFFFACC15),
          fontSize: 21,
          duration: 1.15,
        ),
      );
    } else if (passivePopup != null) {
      floatingTexts.add(
        ArenaFloatingText(
          text: passivePopup,
          position: dummy.position + const Offset(0, -108),
          color: const Color(0xFF00E5FF),
          fontSize: 15.5,
          duration: 1.05,
        ),
      );
    } else if (hadOverlap) {
      floatingTexts.add(
        ArenaFloatingText(
          text: 'CC solapado',
          position: dummy.position + const Offset(0, -104),
          color: const Color(0xFFF97316),
          fontSize: 15,
          duration: 1.0,
        ),
      );
    }

    notifyHudNow();
  }

  /// Aplica un estado de CC directamente al maniquí contabilizando cadena y solapamiento.
  bool applyDirectCcToDummy(
    CcType ccType,
    double ccDuration, {
    String? casterSlotId,
    Offset? sourceAnchor,
    String? popupLabel,
  }) {
    if (ccType == CcType.none || ccDuration <= 0) return false;

    final casterSlot = casterSlotId != null ? findSlotById(casterSlotId) : null;
    bool hadOverlap = false;

    if (ccType.isHardCc) {
      if (casterSlot != null) {
        casterSlot.totalCcApplied += ccDuration;
      }
      if (dummy.activeCcRemaining > 0 && dummy.activeCcType.isHardCc) {
        final double overlapAmount =
            math.min(dummy.activeCcRemaining, ccDuration);
        dummy.overlappedCcSeconds += overlapAmount;
        hadOverlap = overlapAmount >= 0.15;
      }
      if (ccDuration > dummy.activeCcRemaining) {
        dummy.activeCcRemaining = ccDuration;
        dummy.activeCcMaxDuration = ccDuration;
        dummy.activeCcType = ccType;
      } else if (ccType.priority > dummy.activeCcType.priority) {
        dummy.activeCcType = ccType;
      }
      if (ccType == CcType.charm || ccType == CcType.fear) {
        dummy.forcedWalkAnchor = sourceAnchor;
      }
    } else if (ccType == CcType.silence) {
      dummy.silenceRemaining = math.max(dummy.silenceRemaining, ccDuration);
      if (dummy.activeCcRemaining <= 0) {
        dummy.activeCcType = CcType.silence;
        dummy.activeCcRemaining = ccDuration;
        dummy.activeCcMaxDuration = ccDuration;
      }
    } else if (ccType == CcType.slow) {
      dummy.slowRemaining = math.max(dummy.slowRemaining, ccDuration);
    }

    if (popupLabel != null) {
      floatingTexts.add(
        ArenaFloatingText(
          text: popupLabel,
          position: dummy.position + const Offset(0, -112),
          color: ccType.color,
          fontSize: 18,
        ),
      );
    }
    return hadOverlap;
  }

  bool isDummyInsideCone(
    Offset origin,
    Offset dir,
    double range,
    double halfAngleRad,
  ) {
    final Offset toDummy = dummy.position - origin;
    final double dist = toDummy.distance;
    if (dist > range + PracticeDummyState.hitboxRadius) return false;
    if (dist < 1.0) return true;
    final Offset unitToDummy = toDummy / dist;
    final double dot =
        (unitToDummy.dx * dir.dx + unitToDummy.dy * dir.dy).clamp(-1.0, 1.0);
    final double angle = math.acos(dot);
    return angle <= (halfAngleRad / 2.0 + 0.12);
  }

  ArenaPlayerSlot? findSlotById(String slotId) {
    for (final slot in slots) {
      if (slot.slotId == slotId) return slot;
    }
    return null;
  }

  Offset clampToWorld(Offset p) {
    return Offset(
      p.dx.clamp(-worldWidth / 2 + 80, worldWidth / 2 - 80),
      p.dy.clamp(-worldHeight / 2 + 80, worldHeight / 2 - 80),
    );
  }

  Offset normalizeVec(Offset v) {
    final double d = v.distance;
    if (d < 0.0001) return const Offset(1, 0);
    return v / d;
  }

  double distancePointToSegment(Offset p, Offset a, Offset b) {
    final Offset ab = b - a;
    final double lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lenSq == 0) return (p - a).distance;
    final double t =
        (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lenSq)
            .clamp(0.0, 1.0);
    final Offset projection = Offset(a.dx + t * ab.dx, a.dy + t * ab.dy);
    return (p - projection).distance;
  }
}
