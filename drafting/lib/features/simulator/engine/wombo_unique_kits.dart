import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../models/wombo_models.dart';
import 'wombo_arena_engine.dart';
import 'wombo_shared_physics.dart';

class HitModificationResult {
  final double damage;
  final CcType ccType;
  final double ccDuration;
  final String? popup;

  const HitModificationResult({
    required this.damage,
    required this.ccType,
    required this.ccDuration,
    this.popup,
  });
}

/// Módulo limpio y desacoplado para Campeones con Mecánicas Únicas de Wild Rift
/// (Ornn, Yasuo, Yone, Orianna, Katarina, Ekko, Lee Sin, Jarvan IV, Syndra, Lissandra,
/// Xayah, Samira, Thresh, Alistar, Ezreal, Jinx, Brand, Lux, Darius, Varus, Seraphine).
class WomboUniqueKits {
  WomboUniqueKits._();

  static void initializePersistentProps(WomboArenaEngine engine) {
    for (int i = 0; i < engine.slots.length; i++) {
      final slot = engine.slots[i];
      if (slot.champion.id == 'orianna') {
        final bool exists = engine.props.any(
          (p) =>
              p.ownerSlotId == slot.slotId &&
              p.kind == ArenaPropKind.oriannaBall,
        );
        if (!exists) {
          engine.props.add(
            ArenaProp(
              id: engine.nextPropId('ori_ball'),
              ownerSlotId: slot.slotId,
              kind: ArenaPropKind.oriannaBall,
              position: slot.position + slot.facingDir * 48.0,
              radius: 42.0,
              remainingDuration: 999999.0,
              storedValue: i.toDouble(),
              triggered: true,
              color: const Color(0xFFD8B4FE),
            ),
          );
        }
      } else if (slot.champion.id == 'ekko') {
        final bool exists = engine.props.any(
          (p) =>
              p.ownerSlotId == slot.slotId &&
              p.kind == ArenaPropKind.ekkoClone,
        );
        if (!exists) {
          engine.props.add(
            ArenaProp(
              id: engine.nextPropId('ekk_clone'),
              ownerSlotId: slot.slotId,
              kind: ArenaPropKind.ekkoClone,
              position: slot.position,
              radius: 38.0,
              remainingDuration: 999999.0,
              color: const Color(0xFF2DD4BF),
            ),
          );
        }
      }
    }
  }

  static void onPlayerFlashed(
    WomboArenaEngine engine,
    ArenaPlayerSlot slot,
    Offset oldPos,
    Offset newPos,
  ) {
    for (final cast in engine.activeAbilities) {
      if (cast.casterSlotId != slot.slotId || cast.hasImpacted) continue;

      if (cast.ability.id == 'lee_r' && cast.isCasting) {
        cast.origin = newPos;
        cast.direction = engine.normalizeVec(engine.dummy.position - newPos);
        engine.floatingTexts.add(
          ArenaFloatingText(
            text: '¡INSEC R + FLASH!',
            position: newPos + const Offset(0, -82),
            color: const Color(0xFFFACC15),
            fontSize: 19,
          ),
        );
      } else if (cast.ability.id == 'gra_e' ||
          cast.ability.id == 'vi_q' ||
          cast.ability.id == 'j4_q') {
        cast.currentPos = newPos;
        cast.target = newPos;
        final double d = (engine.dummy.position - newPos).distance;
        if (d <= 145.0 + PracticeDummyState.hitboxRadius * 0.75) {
          cast.hasImpacted = true;
          engine.applyHitToDummy(
            cast,
            cast.ability.damage,
            CcType.knockup,
            1.1,
            bonusLabel: '¡COMBO + FLASH!',
          );
        }
      }
    }
  }

  static void onBasicAttackFired(
    WomboArenaEngine engine,
    ArenaPlayerSlot slot,
    Offset dir,
  ) {
    // Xayah: sus ataques básicos empoderados (Cortes Limpios / W) clavan Plumas detrás del maniquí
    if (slot.champion.id == 'xayah') {
      _plantXayahFeather(
        engine,
        slot,
        engine.dummy.position + dir * 150.0,
      );
    }
  }

  static void _plantXayahFeather(
    WomboArenaEngine engine,
    ArenaPlayerSlot slot,
    Offset rawPos,
  ) {
    final existing = engine.props
        .where((p) =>
            p.ownerSlotId == slot.slotId &&
            p.kind == ArenaPropKind.xayahFeather)
        .toList();
    if (existing.length >= 10) {
      engine.props.remove(existing.first);
    }
    engine.props.add(
      ArenaProp(
        id: engine.nextPropId('xay_feather'),
        ownerSlotId: slot.slotId,
        kind: ArenaPropKind.xayahFeather,
        position: engine.clampToWorld(rawPos),
        radius: 34.0,
        remainingDuration: 6.0,
        color: const Color(0xFFFB7185),
      ),
    );
  }

  static bool tryHandleAbilityCast(
    WomboArenaEngine engine,
    ArenaPlayerSlot slot,
    int abilityIdx,
    WomboAbilityDef def,
    Offset dir,
    double distToDummy,
  ) {
    // Interacciones secundarias en habilidades estándar
    if (def.id == 'wuk_r') {
      for (final p in engine.props) {
        if (p.ownerSlotId == slot.slotId &&
            p.kind == ArenaPropKind.wukongClone) {
          engine.activeAbilities.add(
            ActiveCastAbility(
              casterSlotId: slot.slotId,
              casterName: '${slot.champion.name} (Clon)',
              champion: slot.champion,
              ability: WomboAbilityDef(
                id: 'wuk_r_clone',
                keyLabel: 'R',
                name: 'Ciclón (Clon)',
                physicsKind: AbilityPhysicsKind.mobileSpinAura,
                primaryColor: def.primaryColor,
                accentColor: Colors.white,
                cooldown: 0,
                castDuration: 0.05,
                range: 195,
                radius: 195,
                lingerDuration: 1.3,
                damage: 145,
                ccType: CcType.knockup,
                ccDuration: 0.75,
                channelTicks: 4,
                allowMoveWhileSpinning: false,
              ),
              origin: p.position,
              target: p.position,
              direction: p.direction,
              actualFlightDistance: 0,
            ),
          );
        }
      }
    } else if (def.id == 'ken_e' || def.id == 'rak_r') {
      slot.moveSpeedBonus = 0.58;
      slot.moveSpeedTimer = 1.8;
    } else if (def.id == 'cai_e' || def.id == 'cai_w') {
      slot.empoweredAutoCharges = 1;
      slot.empoweredAutoTimer = 4.0;
      slot.activeEmpoweredAuto = const EmpoweredAutoSpec(
        charges: 1,
        bonusRange: 180.0,
        bonusDamage: 145.0,
        moveSpeedBonus: 0.0,
      );
    }

    switch (def.customMechanicId) {
      case 'ornn_q':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        double fissureLen = def.range;
        final Offset maxEnd = slot.position + dir * def.range;
        final double perp = engine.distancePointToSegment(
          engine.dummy.position,
          slot.position,
          maxEnd,
        );
        if (perp <= 68.0 + PracticeDummyState.hitboxRadius * 0.6 &&
            distToDummy < def.range - 80.0) {
          fissureLen = math.min(def.range, distToDummy + 105.0);
        }
        final Offset pillarTarget =
            engine.clampToWorld(slot.position + dir * fissureLen);
        engine.activeAbilities.add(
          ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: slot.position,
            target: pillarTarget,
            direction: dir,
            actualFlightDistance: (pillarTarget - slot.position).distance,
          ),
        );
        return true;

      case 'ornn_w':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        slot.unstoppableTimer = def.lingerDuration;
        engine.activeAbilities.add(
          ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: slot.position,
            target: slot.position + dir * def.range,
            direction: dir,
            actualFlightDistance: 125.0,
          ),
        );
        return true;

      case 'ornn_e':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final Offset dashEnd =
            engine.clampToWorld(slot.position + dir * def.range);
        slot.activeDashTimer = def.range / def.travelSpeed;
        slot.activeDashAbilityIdx = abilityIdx;
        engine.activeAbilities.add(
          ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: slot.position,
            target: dashEnd,
            direction: dir,
            actualFlightDistance: (dashEnd - slot.position).distance,
          ),
        );
        return true;

      case 'ornn_r':
        final int stage = slot.recastStages[abilityIdx];
        if (stage == 0) {
          engine.props.removeWhere(
            (p) =>
                p.ownerSlotId == slot.slotId &&
                p.kind == ArenaPropKind.ornnRam,
          );
          final Offset spawnPos = engine.clampToWorld(
            engine.dummy.position + dir * 560.0,
          );
          final Offset toOrnn = engine.normalizeVec(slot.position - spawnPos);
          engine.props.add(
            ArenaProp(
              id: engine.nextPropId('ornn_ram'),
              ownerSlotId: slot.slotId,
              kind: ArenaPropKind.ornnRam,
              position: spawnPos,
              velocity: toOrnn * 720.0,
              direction: toOrnn,
              radius: 118.0,
              remainingDuration: 3.4,
              color: def.primaryColor,
            ),
          );
          slot.recastStages[abilityIdx] = 1;
          slot.recastTimers[abilityIdx] = def.recastWindow;
          slot.pendingCooldowns[abilityIdx] = def.cooldown;
          slot.abilityCooldowns[abilityIdx] = 0.28;
          engine.floatingTexts.add(
            ArenaFloatingText(
              text: '¡CARNERO EN CAMINO! (Pulsa R2 al acercarse)',
              position: slot.position + const Offset(0, -64),
              color: const Color(0xFFFB923C),
              fontSize: 14.5,
            ),
          );
          return true;
        } else {
          slot.recastStages[abilityIdx] = 0;
          slot.recastTimers[abilityIdx] = 0.0;
          slot.abilityCooldowns[abilityIdx] =
              engine.zeroCooldownMode ? 0.0 : def.cooldown;
          slot.position = engine.clampToWorld(slot.position + dir * 135.0);

          ArenaProp? ram;
          for (final p in engine.props) {
            if (p.ownerSlotId == slot.slotId &&
                p.kind == ArenaPropKind.ornnRam &&
                !p.triggered) {
              ram = p;
              break;
            }
          }
          if (ram != null && (ram.position - slot.position).distance <= 360.0) {
            final Offset redirectDir =
                engine.normalizeVec(engine.dummy.position - ram.position);
            ram.triggered = true;
            ram.secondaryHitDone = false;
            ram.position = slot.position + redirectDir * 40.0;
            ram.direction = redirectDir;
            ram.velocity = redirectDir * 1540.0;
            ram.remainingDuration = 1.15;
            engine.floatingTexts.add(
              ArenaFloatingText(
                text: '¡CABEZAZO DE LA FORJA!',
                position: slot.position + const Offset(0, -64),
                color: const Color(0xFFFACC15),
                fontSize: 18,
              ),
            );
          } else {
            engine.floatingTexts.add(
              ArenaFloatingText(
                text: '¡Cabezazo a destiempo!',
                position: slot.position + const Offset(0, -60),
                color: Colors.white70,
                fontSize: 14,
              ),
            );
          }
          return true;
        }

      case 'wukong_w':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final Offset clonePos = slot.position;
        slot.position = engine.clampToWorld(slot.position + dir * 195.0);
        engine.props.removeWhere(
          (p) =>
              p.ownerSlotId == slot.slotId &&
              p.kind == ArenaPropKind.wukongClone,
        );
        engine.props.add(
          ArenaProp(
            id: engine.nextPropId('wuk_clone'),
            ownerSlotId: slot.slotId,
            kind: ArenaPropKind.wukongClone,
            position: clonePos,
            direction: dir,
            radius: 175.0,
            remainingDuration: 3.2,
            color: def.primaryColor,
          ),
        );
        return true;

      case 'leesin_q':
        final int stage = slot.recastStages[abilityIdx];
        if (stage == 0 || engine.dummy.leeSonicSlotId != slot.slotId) {
          if (!engine.zeroCooldownMode) {
            slot.abilityCooldowns[abilityIdx] = def.cooldown;
          }
          engine.activeAbilities.add(
            ActiveCastAbility(
              casterSlotId: slot.slotId,
              casterName: slot.champion.name,
              champion: slot.champion,
              ability: def,
              origin: slot.position,
              target: slot.position + dir * def.range,
              direction: dir,
              actualFlightDistance: def.range,
              castStage: 0,
            ),
          );
          return true;
        } else {
          slot.recastStages[abilityIdx] = 0;
          slot.recastTimers[abilityIdx] = 0.0;
          slot.abilityCooldowns[abilityIdx] =
              engine.zeroCooldownMode ? 0.0 : def.cooldown;
          engine.dummy.leeSonicSlotId = null;
          engine.dummy.leeSonicTimer = 0.0;

          final Offset toDummy =
              engine.normalizeVec(engine.dummy.position - slot.position);
          engine.activeAbilities.add(
            ActiveCastAbility(
              casterSlotId: slot.slotId,
              casterName: slot.champion.name,
              champion: slot.champion,
              ability: def,
              origin: slot.position,
              target: engine.dummy.position,
              direction: toDummy,
              actualFlightDistance:
                  (engine.dummy.position - slot.position).distance,
              castStage: 1,
            ),
          );
          return true;
        }

      case 'jarvan_e':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final double d = math.min(distToDummy, def.range);
        final Offset flagPos =
            engine.clampToWorld(slot.position + dir * math.max(160.0, d));
        engine.props.removeWhere(
          (p) =>
              p.ownerSlotId == slot.slotId &&
              p.kind == ArenaPropKind.jarvanBanner,
        );
        engine.props.add(
          ArenaProp(
            id: engine.nextPropId('j4_flag'),
            ownerSlotId: slot.slotId,
            kind: ArenaPropKind.jarvanBanner,
            position: flagPos,
            radius: 95.0,
            remainingDuration: 6.0,
            color: def.primaryColor,
          ),
        );
        if ((engine.dummy.position - flagPos).distance <=
            115.0 + PracticeDummyState.hitboxRadius * 0.7) {
          final cast = ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: flagPos,
            target: flagPos,
            direction: dir,
            actualFlightDistance: 0,
          )..hasImpacted = true;
          engine.applyHitToDummy(cast, def.damage, CcType.none, 0.0);
        }
        return true;

      case 'jarvan_q':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        ArenaProp? hitBanner;
        final Offset lanceEnd = slot.position + dir * def.range;
        for (final p in engine.props) {
          if (p.ownerSlotId == slot.slotId &&
              p.kind == ArenaPropKind.jarvanBanner) {
            final double perp = engine.distancePointToSegment(
              p.position,
              slot.position,
              lanceEnd,
            );
            if (perp <= 95.0 &&
                (p.position - slot.position).distance <= def.range + 65.0) {
              hitBanner = p;
              break;
            }
          }
        }
        if (hitBanner != null) {
          final Offset dashDir =
              engine.normalizeVec(hitBanner.position - slot.position);
          engine.activeAbilities.add(
            ActiveCastAbility(
              casterSlotId: slot.slotId,
              casterName: slot.champion.name,
              champion: slot.champion,
              ability: def,
              origin: slot.position,
              target: hitBanner.position,
              direction: dashDir,
              actualFlightDistance:
                  (hitBanner.position - slot.position).distance,
              castStage: 1,
            ),
          );
        } else {
          engine.activeAbilities.add(
            ActiveCastAbility(
              casterSlotId: slot.slotId,
              casterName: slot.champion.name,
              champion: slot.champion,
              ability: def,
              origin: slot.position,
              target: lanceEnd,
              direction: dir,
              actualFlightDistance: def.range,
              castStage: 0,
            ),
          );
        }
        return true;

      case 'jarvan_r':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final double d = math.min(distToDummy, def.range);
        final Offset craterCenter = engine.clampToWorld(slot.position + dir * d);
        slot.position = engine.clampToWorld(craterCenter - dir * 55.0);
        engine.props.removeWhere(
          (p) =>
              p.ownerSlotId == slot.slotId &&
              p.kind == ArenaPropKind.jarvanCrater,
        );
        engine.props.add(
          ArenaProp(
            id: engine.nextPropId('j4_crater'),
            ownerSlotId: slot.slotId,
            kind: ArenaPropKind.jarvanCrater,
            position: craterCenter,
            radius: def.radius,
            remainingDuration: 3.5,
            color: def.primaryColor,
          ),
        );
        if ((engine.dummy.position - craterCenter).distance <=
            def.radius + PracticeDummyState.hitboxRadius * 0.75) {
          final cast = ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: craterCenter,
            target: craterCenter,
            direction: dir,
            actualFlightDistance: 0,
          )..hasImpacted = true;
          engine.applyHitToDummy(
            cast,
            def.damage,
            def.ccType,
            def.ccDuration,
            bonusLabel: '¡CATACLISMO!',
          );
        }
        return true;

      case 'lillia_r':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        if (engine.dummy.inCombat || distToDummy <= def.range) {
          final cast = ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: slot.position,
            target: engine.dummy.position,
            direction: dir,
            actualFlightDistance: distToDummy,
          )..hasImpacted = true;
          engine.applyHitToDummy(
            cast,
            def.damage,
            CcType.slow,
            1.1,
            bonusLabel: '¡SOMNOLENCIA (DORMIRÁ EN 1.1s)!',
          );
          engine.dummy.drowsyTimer = 1.1;
          engine.dummy.pendingSleepDuration = def.ccDuration;
          engine.dummy.sleepCasterSlotId = slot.slotId;
        }
        return true;

      case 'fiddle_r':
      case 'syndra_q':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final double d = math.min(distToDummy, def.range);
        final Offset dest = engine.clampToWorld(slot.position + dir * d);
        engine.activeAbilities.add(
          ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: slot.position,
            target: dest,
            direction: dir,
            actualFlightDistance: d,
          ),
        );
        return true;

      case 'syndra_e':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        if (engine.isDummyInsideCone(slot.position, dir, def.range, 0.92)) {
          final cast = ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: slot.position,
            target: slot.position + dir * def.range,
            direction: dir,
            actualFlightDistance: def.range,
          )..hasImpacted = true;
          engine.dummy.applyImpulse(dir * 1350.0);
          engine.applyHitToDummy(cast, def.damage, CcType.none, 0.0);
        }
        for (final p in engine.props) {
          if (p.ownerSlotId == slot.slotId &&
              p.kind == ArenaPropKind.syndraSphere) {
            final Offset pushDir =
                engine.normalizeVec(p.position - slot.position);
            p.triggered = true;
            p.secondaryHitDone = false;
            p.direction = pushDir;
            p.velocity = pushDir * 1650.0;
            p.remainingDuration = math.max(p.remainingDuration, 1.5);
          }
        }
        return true;

      case 'syndra_r':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final int activeSpheres = engine.props
            .where((p) =>
                p.ownerSlotId == slot.slotId &&
                p.kind == ArenaPropKind.syndraSphere)
            .length;
        final int totalBolts = (3 + activeSpheres).clamp(3, 7);
        final double totalDmg = def.damage * totalBolts;
        engine.activeAbilities.add(
          ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: WomboAbilityDef(
              id: 'syn_r_bolt',
              keyLabel: 'R',
              name: def.name,
              physicsKind: AbilityPhysicsKind.linearProjectile,
              primaryColor: def.primaryColor,
              accentColor: Colors.white,
              cooldown: def.cooldown,
              castDuration: 0.12,
              range: def.range + 120,
              radius: 75,
              travelSpeed: def.travelSpeed,
              damage: totalDmg,
            ),
            origin: slot.position,
            target: engine.dummy.position,
            direction: dir,
            actualFlightDistance: distToDummy + 80.0,
          ),
        );
        engine.props.add(
          ArenaProp(
            id: engine.nextPropId('syn_sphere'),
            ownerSlotId: slot.slotId,
            kind: ArenaPropKind.syndraSphere,
            position: engine.clampToWorld(engine.dummy.position - dir * 45.0),
            radius: 44.0,
            remainingDuration: 6.0,
            color: const Color(0xFFA855F7),
          ),
        );
        engine.floatingTexts.add(
          ArenaFloatingText(
            text: '¡PODER DESATADO ($totalBolts ESFERAS)!',
            position: slot.position + const Offset(0, -64),
            color: const Color(0xFFD8B4FE),
            fontSize: 16,
          ),
        );
        return true;

      case 'veigar_e':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final double d = math.min(distToDummy, def.range);
        final Offset cageCenter = engine.clampToWorld(slot.position + dir * d);
        engine.props.removeWhere(
          (p) =>
              p.ownerSlotId == slot.slotId &&
              p.kind == ArenaPropKind.veigarCage,
        );
        engine.props.add(
          ArenaProp(
            id: engine.nextPropId('vei_cage'),
            ownerSlotId: slot.slotId,
            kind: ArenaPropKind.veigarCage,
            position: cageCenter,
            radius: def.radius,
            remainingDuration: 2.8,
            color: def.primaryColor,
          ),
        );
        return true;

      case 'lissandra_e':
        final int stage = slot.recastStages[abilityIdx];
        if (stage == 0) {
          engine.props.removeWhere(
            (p) =>
                p.ownerSlotId == slot.slotId &&
                p.kind == ArenaPropKind.lissandraClaw,
          );
          engine.props.add(
            ArenaProp(
              id: engine.nextPropId('lis_claw'),
              ownerSlotId: slot.slotId,
              kind: ArenaPropKind.lissandraClaw,
              position: slot.position,
              velocity: dir * def.travelSpeed,
              direction: dir,
              radius: 85.0,
              remainingDuration: 1.30,
              color: def.primaryColor,
            ),
          );
          slot.recastStages[abilityIdx] = 1;
          slot.recastTimers[abilityIdx] = 1.30;
          slot.pendingCooldowns[abilityIdx] = def.cooldown;
          slot.abilityCooldowns[abilityIdx] = 0.20;
          return true;
        } else {
          slot.recastStages[abilityIdx] = 0;
          slot.recastTimers[abilityIdx] = 0.0;
          slot.abilityCooldowns[abilityIdx] =
              engine.zeroCooldownMode ? 0.0 : def.cooldown;
          final int idx = engine.props.indexWhere(
            (p) =>
                p.ownerSlotId == slot.slotId &&
                p.kind == ArenaPropKind.lissandraClaw,
          );
          if (idx >= 0) {
            final claw = engine.props.removeAt(idx);
            slot.position = engine.clampToWorld(claw.position);
            engine.floatingTexts.add(
              ArenaFloatingText(
                text: '¡TELETRANSPORTE GLACIAL!',
                position: slot.position + const Offset(0, -60),
                color: const Color(0xFF7DD3FC),
                fontSize: 16,
              ),
            );
          }
          return true;
        }

      case 'yasuo_q':
        final int stage = slot.recastStages[abilityIdx];
        final bool duringDash = slot.activeDashTimer > 0;
        if (stage < 2) {
          if (!engine.zeroCooldownMode) {
            slot.abilityCooldowns[abilityIdx] = def.cooldown;
          }
          bool hit = false;
          if (duringDash) {
            hit = (engine.dummy.position - slot.position).distance <=
                210.0 + PracticeDummyState.hitboxRadius * 0.75;
          } else {
            final Offset tip = slot.position + dir * def.range;
            final double perp = engine.distancePointToSegment(
              engine.dummy.position,
              slot.position,
              tip,
            );
            hit = perp <= 58.0 + PracticeDummyState.hitboxRadius * 0.55 &&
                distToDummy <= def.range + PracticeDummyState.hitboxRadius * 0.6;
          }
          engine.activeAbilities.add(
            ActiveCastAbility(
              casterSlotId: slot.slotId,
              casterName: slot.champion.name,
              champion: slot.champion,
              ability: WomboAbilityDef(
                id: duringDash ? 'yas_r' : 'basic_melee',
                keyLabel: 'Q',
                name: def.name,
                physicsKind: duringDash
                    ? AbilityPhysicsKind.groundAoe
                    : AbilityPhysicsKind.meleeSlash,
                primaryColor: def.primaryColor,
                accentColor: Colors.white,
                cooldown: def.cooldown,
                castDuration: 0,
                range: def.range,
                radius: duringDash ? 210 : def.range,
                lingerDuration: 0.22,
                damage: 0,
                coneAngleRad: 0.75,
              ),
              origin: slot.position,
              target: slot.position,
              direction: dir,
              actualFlightDistance: 0,
            )..hasImpacted = true,
          );
          if (hit) {
            final cast = ActiveCastAbility(
              casterSlotId: slot.slotId,
              casterName: slot.champion.name,
              champion: slot.champion,
              ability: def,
              origin: slot.position,
              target: engine.dummy.position,
              direction: dir,
              actualFlightDistance: 0,
            )..hasImpacted = true;
            engine.applyHitToDummy(
              cast,
              def.damage,
              CcType.none,
              0.0,
              bonusLabel: stage == 1 ? '¡TORMENTA LISTA (Q3)!' : null,
            );
            slot.recastStages[abilityIdx] = stage + 1;
            slot.recastTimers[abilityIdx] = def.recastWindow;
            slot.pendingCooldowns[abilityIdx] = def.cooldown;
          }
          return true;
        } else {
          slot.recastStages[abilityIdx] = 0;
          slot.recastTimers[abilityIdx] = 0.0;
          slot.abilityCooldowns[abilityIdx] =
              engine.zeroCooldownMode ? 0.0 : def.cooldown;
          if (duringDash) {
            if ((engine.dummy.position - slot.position).distance <=
                225.0 + PracticeDummyState.hitboxRadius * 0.75) {
              final cast = ActiveCastAbility(
                casterSlotId: slot.slotId,
                casterName: slot.champion.name,
                champion: slot.champion,
                ability: def,
                origin: slot.position,
                target: slot.position,
                direction: dir,
                actualFlightDistance: 0,
              )..hasImpacted = true;
              engine.applyHitToDummy(
                cast,
                (def.damage * 1.25).roundToDouble(),
                CcType.knockup,
                def.ccDuration,
                bonusLabel: '¡COMBO E+Q3 BEYBLADE!',
              );
            }
          } else {
            const double tornadoRange = 840.0;
            engine.activeAbilities.add(
              ActiveCastAbility(
                casterSlotId: slot.slotId,
                casterName: slot.champion.name,
                champion: slot.champion,
                ability: WomboAbilityDef(
                  id: 'yas_q3',
                  keyLabel: 'Q',
                  name: 'Tempestad de Acero (Tornado)',
                  physicsKind: AbilityPhysicsKind.linearProjectile,
                  primaryColor: def.primaryColor,
                  accentColor: Colors.white,
                  cooldown: def.cooldown,
                  castDuration: 0.12,
                  range: tornadoRange,
                  radius: 66,
                  travelSpeed: def.travelSpeed,
                  damage: (def.damage * 1.25).roundToDouble(),
                  ccType: CcType.knockup,
                  ccDuration: def.ccDuration,
                  piercesDummy: true,
                ),
                origin: slot.position,
                target: slot.position + dir * tornadoRange,
                direction: dir,
                actualFlightDistance: tornadoRange,
              ),
            );
          }
          return true;
        }

      case 'yasuo_r':
        if (!engine.dummy.activeCcType.isAirborne ||
            engine.dummy.activeCcRemaining <= 0) {
          engine.floatingTexts.add(
            ArenaFloatingText(
              text: '¡Requiere Derribo Aéreo (Knockup)!',
              position: slot.position + const Offset(0, -62),
              color: const Color(0xFF7DD3FC),
              fontSize: 14.5,
            ),
          );
          return false;
        }
        if (distToDummy > def.range) return false;
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        slot.position =
            engine.clampToWorld(engine.dummy.position - dir * 68.0);
        engine.dummy.activeCcType = CcType.knockup;
        engine.dummy.activeCcRemaining =
            math.max(engine.dummy.activeCcRemaining, def.ccDuration);
        engine.dummy.activeCcMaxDuration = def.ccDuration;

        final cast = ActiveCastAbility(
          casterSlotId: slot.slotId,
          casterName: slot.champion.name,
          champion: slot.champion,
          ability: WomboAbilityDef(
            id: 'yas_r',
            keyLabel: 'R',
            name: def.name,
            physicsKind: AbilityPhysicsKind.groundAoe,
            primaryColor: def.primaryColor,
            accentColor: Colors.white,
            cooldown: def.cooldown,
            castDuration: 0,
            range: 0,
            radius: def.radius,
            lingerDuration: 0.55,
            damage: 0,
          ),
          origin: engine.dummy.position,
          target: engine.dummy.position,
          direction: dir,
          actualFlightDistance: 0,
        )..hasImpacted = true;
        engine.activeAbilities.add(cast);
        engine.applyHitToDummy(
          cast,
          def.damage,
          CcType.knockup,
          def.ccDuration,
          bonusLabel: '¡ÚLTIMO ALIENTO: SUSPENSIÓN AÉREA!',
        );
        return true;

      case 'yone_q':
        final int stage = slot.recastStages[abilityIdx];
        if (stage < 2) {
          if (!engine.zeroCooldownMode) {
            slot.abilityCooldowns[abilityIdx] = def.cooldown;
          }
          final Offset tip = slot.position + dir * def.range;
          final double perp = engine.distancePointToSegment(
            engine.dummy.position,
            slot.position,
            tip,
          );
          final bool hit =
              perp <= 58.0 + PracticeDummyState.hitboxRadius * 0.55 &&
                  distToDummy <= def.range + PracticeDummyState.hitboxRadius * 0.6;
          if (hit) {
            final cast = ActiveCastAbility(
              casterSlotId: slot.slotId,
              casterName: slot.champion.name,
              champion: slot.champion,
              ability: def,
              origin: slot.position,
              target: engine.dummy.position,
              direction: dir,
              actualFlightDistance: 0,
            )..hasImpacted = true;
            engine.applyHitToDummy(
              cast,
              def.damage,
              CcType.none,
              0.0,
              bonusLabel: stage == 1 ? '¡VIENTO MORTAL LISTO (Q3)!' : null,
            );
            slot.recastStages[abilityIdx] = stage + 1;
            slot.recastTimers[abilityIdx] = def.recastWindow;
            slot.pendingCooldowns[abilityIdx] = def.cooldown;
          }
          return true;
        } else {
          slot.recastStages[abilityIdx] = 0;
          slot.recastTimers[abilityIdx] = 0.0;
          slot.abilityCooldowns[abilityIdx] =
              engine.zeroCooldownMode ? 0.0 : def.cooldown;
          slot.position = engine.clampToWorld(slot.position + dir * 360.0);
          const double waveRange = 680.0;
          engine.activeAbilities.add(
            ActiveCastAbility(
              casterSlotId: slot.slotId,
              casterName: slot.champion.name,
              champion: slot.champion,
              ability: WomboAbilityDef(
                id: 'yon_q3',
                keyLabel: 'Q',
                name: 'Acero Mortal (Q3)',
                physicsKind: AbilityPhysicsKind.linearProjectile,
                primaryColor: def.primaryColor,
                accentColor: Colors.white,
                cooldown: def.cooldown,
                castDuration: 0.08,
                range: waveRange,
                radius: 68,
                travelSpeed: def.travelSpeed,
                damage: (def.damage * 1.30).roundToDouble(),
                ccType: CcType.knockup,
                ccDuration: def.ccDuration,
                piercesDummy: true,
              ),
              origin: slot.position - dir * 180.0,
              target: slot.position + dir * (waveRange - 180.0),
              direction: dir,
              actualFlightDistance: waveRange,
            ),
          );
          return true;
        }

      case 'yone_e':
        final int stage = slot.recastStages[abilityIdx];
        if (stage == 0) {
          engine.props.removeWhere(
            (p) =>
                p.ownerSlotId == slot.slotId &&
                p.kind == ArenaPropKind.yoneAnchor,
          );
          engine.props.add(
            ArenaProp(
              id: engine.nextPropId('yon_anchor'),
              ownerSlotId: slot.slotId,
              kind: ArenaPropKind.yoneAnchor,
              position: slot.position,
              radius: 42.0,
              remainingDuration: def.recastWindow,
              storedValue: 0.0,
              color: def.primaryColor,
            ),
          );
          slot.position = engine.clampToWorld(slot.position + dir * def.range);
          slot.moveSpeedBonus = 0.32;
          slot.moveSpeedTimer = def.recastWindow;
          slot.recastStages[abilityIdx] = 1;
          slot.recastTimers[abilityIdx] = def.recastWindow;
          slot.pendingCooldowns[abilityIdx] = def.cooldown;
          slot.abilityCooldowns[abilityIdx] = 0.25;
          return true;
        } else {
          slot.recastStages[abilityIdx] = 0;
          slot.recastTimers[abilityIdx] = 0.0;
          slot.abilityCooldowns[abilityIdx] =
              engine.zeroCooldownMode ? 0.0 : def.cooldown;
          final int idx = engine.props.indexWhere(
            (p) =>
                p.ownerSlotId == slot.slotId &&
                p.kind == ArenaPropKind.yoneAnchor,
          );
          if (idx >= 0) {
            final anchor = engine.props.removeAt(idx);
            _snapBackYoneSpirit(engine, slot, anchor);
          }
          return true;
        }

      case 'yone_r':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final Offset blinkEnd =
            engine.clampToWorld(slot.position + dir * def.range);
        engine.activeAbilities.add(
          ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: slot.position,
            target: blinkEnd,
            direction: dir,
            actualFlightDistance: def.range,
          ),
        );
        return true;

      case 'orianna_q':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final ball = _ensureOriannaBall(engine, slot);
        final Offset oldBallPos = ball.position;
        final double d = math.min(distToDummy, def.range);
        final Offset dest = engine.clampToWorld(slot.position + dir * d);
        ball.triggered = false;
        ball.position = dest;
        if (engine.distancePointToSegment(
              engine.dummy.position,
              oldBallPos,
              dest,
            ) <=
            def.radius + PracticeDummyState.hitboxRadius * 0.65) {
          final cast = ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: oldBallPos,
            target: dest,
            direction: engine.normalizeVec(dest - oldBallPos),
            actualFlightDistance: (dest - oldBallPos).distance,
          )..hasImpacted = true;
          engine.applyHitToDummy(cast, def.damage, CcType.none, 0.0);
        }
        return true;

      case 'orianna_w':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final ball = _ensureOriannaBall(engine, slot);
        if ((slot.position - ball.position).distance <= def.radius + 45.0) {
          slot.moveSpeedBonus = 0.35;
          slot.moveSpeedTimer = 2.0;
        }
        if ((engine.dummy.position - ball.position).distance <=
            def.radius + PracticeDummyState.hitboxRadius * 0.75) {
          final cast = ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: ball.position,
            target: ball.position,
            direction: dir,
            actualFlightDistance: 0,
          )..hasImpacted = true;
          engine.applyHitToDummy(cast, def.damage, def.ccType, def.ccDuration);
        }
        engine.activeAbilities.add(
          ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: WomboAbilityDef(
              id: 'ori_w_vfx',
              keyLabel: 'W',
              name: def.name,
              physicsKind: AbilityPhysicsKind.groundAoe,
              primaryColor: def.primaryColor,
              accentColor: Colors.white,
              cooldown: 0,
              castDuration: 0,
              range: 0,
              radius: def.radius,
              lingerDuration: 0.30,
              damage: 0,
            ),
            origin: ball.position,
            target: ball.position,
            direction: dir,
            actualFlightDistance: 0,
          )..hasImpacted = true,
        );
        return true;

      case 'orianna_e':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final ball = _ensureOriannaBall(engine, slot);
        int hostIdx = engine.slots.indexOf(slot);
        double bestAllyDist = 340.0;
        for (int i = 0; i < engine.slots.length; i++) {
          final ally = engine.slots[i];
          if (ally.slotId == slot.slotId) continue;
          final double dDummy = (ally.position - engine.dummy.position).distance;
          if (dDummy < bestAllyDist) {
            bestAllyDist = dDummy;
            hostIdx = i;
          }
        }
        ball.triggered = true;
        ball.storedValue = hostIdx.toDouble();
        final carrier = engine.slots[hostIdx];
        ball.position = carrier.position + carrier.facingDir * 48.0;
        engine.floatingTexts.add(
          ArenaFloatingText(
            text: hostIdx == engine.slots.indexOf(slot)
                ? 'BOLA EN ORIANNA'
                : '¡BOLA EN ${carrier.champion.name.toUpperCase()}!',
            position: carrier.position + const Offset(0, -62),
            color: const Color(0xFFD8B4FE),
            fontSize: 15,
          ),
        );
        return true;

      case 'orianna_r':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final ball = _ensureOriannaBall(engine, slot);
        engine.activeAbilities.add(
          ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: ball.position,
            target: ball.position,
            direction: dir,
            actualFlightDistance: 0,
          ),
        );
        return true;

      case 'ekko_w':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final double d = math.min(distToDummy, def.range);
        final Offset spherePos = engine.clampToWorld(slot.position + dir * d);
        engine.props.removeWhere(
          (p) =>
              p.ownerSlotId == slot.slotId &&
              p.kind == ArenaPropKind.ekkoSphere,
        );
        engine.props.add(
          ArenaProp(
            id: engine.nextPropId('ekk_sphere'),
            ownerSlotId: slot.slotId,
            kind: ArenaPropKind.ekkoSphere,
            position: spherePos,
            radius: def.radius,
            remainingDuration: 3.0,
            color: def.primaryColor,
          ),
        );
        return true;

      case 'ekko_e':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        slot.position = engine.clampToWorld(slot.position + dir * def.range);
        slot.basicAttackCooldown = 0.0;
        slot.empoweredAutoCharges = 1;
        slot.empoweredAutoTimer = 3.5;
        slot.activeEmpoweredAuto = EmpoweredAutoSpec(
          charges: 1,
          bonusRange: 250.0,
          bonusDamage: def.damage,
          moveSpeedBonus: 0.15,
        );
        return true;

      case 'ekko_r':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        ArenaProp? clone;
        for (final p in engine.props) {
          if (p.ownerSlotId == slot.slotId && p.kind == ArenaPropKind.ekkoClone) {
            clone = p;
            break;
          }
        }
        final Offset blastPos = clone?.position ?? slot.position;
        slot.position = engine.clampToWorld(blastPos);
        if ((engine.dummy.position - blastPos).distance <=
            def.radius + PracticeDummyState.hitboxRadius * 0.8) {
          final cast = ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: blastPos,
            target: blastPos,
            direction: dir,
            actualFlightDistance: 0,
          )..hasImpacted = true;
          engine.applyHitToDummy(
            cast,
            def.damage,
            CcType.none,
            0.0,
            bonusLabel: '¡CRONORRUPTURA!',
          );
        }
        engine.activeAbilities.add(
          ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: WomboAbilityDef(
              id: 'ekk_r',
              keyLabel: 'R',
              name: def.name,
              physicsKind: AbilityPhysicsKind.groundAoe,
              primaryColor: def.primaryColor,
              accentColor: Colors.white,
              cooldown: 0,
              castDuration: 0,
              range: 0,
              radius: def.radius,
              lingerDuration: 0.40,
              damage: 0,
            ),
            origin: blastPos,
            target: blastPos,
            direction: dir,
            actualFlightDistance: 0,
          )..hasImpacted = true,
        );
        return true;

      case 'katarina_q':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        if (distToDummy <= def.range + PracticeDummyState.hitboxRadius) {
          final cast = ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: slot.position,
            target: engine.dummy.position,
            direction: dir,
            actualFlightDistance: distToDummy,
          )..hasImpacted = true;
          engine.applyHitToDummy(cast, def.damage, CcType.none, 0.0);
        }
        final Offset daggerPos =
            engine.clampToWorld(engine.dummy.position + dir * 135.0);
        engine.props.add(
          ArenaProp(
            id: engine.nextPropId('kat_dagger'),
            ownerSlotId: slot.slotId,
            kind: ArenaPropKind.katarinaDagger,
            position: daggerPos,
            radius: 75.0,
            remainingDuration: 4.5,
            color: def.primaryColor,
          ),
        );
        return true;

      case 'katarina_w':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        slot.moveSpeedBonus = 0.45;
        slot.moveSpeedTimer = 1.4;
        engine.props.add(
          ArenaProp(
            id: engine.nextPropId('kat_dagger_w'),
            ownerSlotId: slot.slotId,
            kind: ArenaPropKind.katarinaDagger,
            position: slot.position,
            radius: 75.0,
            remainingDuration: 4.5,
            storedValue: 0.65,
            color: def.primaryColor,
          ),
        );
        return true;

      case 'katarina_e':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        ArenaProp? bestDagger;
        double bestDist = 9999.0;
        for (final p in engine.props) {
          if (p.ownerSlotId == slot.slotId &&
              p.kind == ArenaPropKind.katarinaDagger &&
              (p.position - slot.position).distance <= def.range + 60.0) {
            final double dDummy = (p.position - engine.dummy.position).distance;
            if (dDummy < bestDist) {
              bestDist = dDummy;
              bestDagger = p;
            }
          }
        }
        final Offset blinkTo = bestDagger != null
            ? bestDagger.position
            : engine.clampToWorld(engine.dummy.position + dir * 70.0);
        slot.position = blinkTo;
        if ((engine.dummy.position - blinkTo).distance <=
            185.0 + PracticeDummyState.hitboxRadius) {
          final cast = ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: blinkTo,
            target: engine.dummy.position,
            direction: dir,
            actualFlightDistance: 0,
          )..hasImpacted = true;
          engine.applyHitToDummy(cast, def.damage, CcType.none, 0.0);
        }
        if (bestDagger != null) {
          bestDagger.storedValue = 0.0;
        }
        return true;

      // ==================== ADC & SUPPORT KITS ÚNICOS (FASE 9) ====================
      case 'ezreal_e':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        final Offset blinkDir = engine.joystickVector.distance > 0.15
            ? engine.joystickVector
            : Offset(-dir.dy, dir.dx); // Desplazamiento lateral táctico si no usa joystick
        slot.position =
            engine.clampToWorld(slot.position + blinkDir * def.range);
        if ((engine.dummy.position - slot.position).distance <= 680.0) {
          final Offset shotDir =
              engine.normalizeVec(engine.dummy.position - slot.position);
          engine.activeAbilities.add(
            ActiveCastAbility(
              casterSlotId: slot.slotId,
              casterName: slot.champion.name,
              champion: slot.champion,
              ability: WomboAbilityDef(
                id: 'ez_e_bolt',
                keyLabel: 'E',
                name: def.name,
                physicsKind: AbilityPhysicsKind.linearProjectile,
                primaryColor: def.primaryColor,
                accentColor: Colors.white,
                cooldown: 0,
                castDuration: 0.05,
                range: 720,
                radius: 48,
                travelSpeed: 1950,
                damage: def.damage,
              ),
              origin: slot.position,
              target: engine.dummy.position,
              direction: shotDir,
              actualFlightDistance: 720,
            ),
          );
        }
        return true;

      case 'jinx_q':
        slot.jinxRocketsActive = !slot.jinxRocketsActive;
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        engine.floatingTexts.add(
          ArenaFloatingText(
            text: slot.jinxRocketsActive
                ? '¡COHETES ESPINAS (+RANGO)!'
                : '¡AMETRALLADORA POW-POW!',
            position: slot.position + const Offset(0, -60),
            color: const Color(0xFFF472B6),
            fontSize: 15,
          ),
        );
        return true;

      case 'samira_r':
        if (slot.samiraStyleRank < 6 && !engine.zeroCooldownMode) {
          const ranks = ['-', 'E', 'D', 'C', 'B', 'A', 'S'];
          engine.floatingTexts.add(
            ArenaFloatingText(
              text:
                  '¡Requiere Estilo S! (Actual: ${ranks[slot.samiraStyleRank]})',
              position: slot.position + const Offset(0, -62),
              color: const Color(0xFFF87171),
              fontSize: 14.5,
            ),
          );
          return false;
        }
        slot.samiraStyleRank = 0;
        slot.lastSamiraHitKey = '';
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        engine.activeAbilities.add(
          ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: WomboAbilityDef(
              id: 'sam_r',
              keyLabel: 'R',
              name: def.name,
              physicsKind: AbilityPhysicsKind.mobileSpinAura,
              primaryColor: def.primaryColor,
              accentColor: Colors.white,
              cooldown: def.cooldown,
              castDuration: 0.05,
              range: def.radius,
              radius: def.radius,
              lingerDuration: def.lingerDuration,
              damage: def.damage,
              channelTicks: 8,
            ),
            origin: slot.position,
            target: slot.position,
            direction: dir,
            actualFlightDistance: 0,
          ),
        );
        return true;

      case 'xayah_q':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        engine.activeAbilities.add(
          ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: WomboAbilityDef(
              id: 'xay_q_proj',
              keyLabel: 'Q',
              name: def.name,
              physicsKind: AbilityPhysicsKind.linearProjectile,
              primaryColor: def.primaryColor,
              accentColor: Colors.white,
              cooldown: def.cooldown,
              castDuration: 0.12,
              range: def.range,
              radius: def.radius,
              travelSpeed: def.travelSpeed,
              damage: def.damage,
              piercesDummy: true,
            ),
            origin: slot.position,
            target: slot.position + dir * def.range,
            direction: dir,
            actualFlightDistance: def.range,
          ),
        );
        final Offset perpVec = Offset(-dir.dy, dir.dx);
        _plantXayahFeather(
          engine,
          slot,
          engine.dummy.position + dir * 155.0 + perpVec * 32.0,
        );
        _plantXayahFeather(
          engine,
          slot,
          engine.dummy.position + dir * 155.0 - perpVec * 32.0,
        );
        return true;

      case 'xayah_r':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        // Salto defensivo corto hacia atrás + abanico de 5 plumas clavadas detrás del maniquí
        slot.unstoppableTimer = 0.85;
        slot.position = engine.clampToWorld(slot.position - dir * 115.0);
        if (engine.isDummyInsideCone(slot.position, dir, def.range, 0.85)) {
          final cast = ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: slot.position,
            target: engine.dummy.position,
            direction: dir,
            actualFlightDistance: def.range,
          )..hasImpacted = true;
          engine.applyHitToDummy(cast, def.damage, CcType.none, 0.0);
        }
        final Offset baseAnglePos = engine.dummy.position + dir * 185.0;
        final Offset perp = Offset(-dir.dy, dir.dx);
        for (int k = -2; k <= 2; k++) {
          _plantXayahFeather(engine, slot, baseAnglePos + perp * (k * 52.0));
        }
        return true;

      case 'xayah_e':
        final feathers = engine.props
            .where((p) =>
                p.ownerSlotId == slot.slotId &&
                p.kind == ArenaPropKind.xayahFeather)
            .toList();
        if (feathers.isEmpty) {
          engine.floatingTexts.add(
            ArenaFloatingText(
              text: '¡Sin plumas en el suelo!',
              position: slot.position + const Offset(0, -60),
              color: Colors.white70,
              fontSize: 14,
            ),
          );
          return false;
        }
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        int hits = 0;
        for (final f in feathers) {
          engine.props.remove(f);
          final double perp = engine.distancePointToSegment(
            engine.dummy.position,
            f.position,
            slot.position,
          );
          if (perp <= 68.0 + PracticeDummyState.hitboxRadius * 0.65) {
            hits++;
          }
        }
        if (hits > 0) {
          final bool roots = hits >= 3;
          final cast = ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: slot.position,
            target: engine.dummy.position,
            direction: dir,
            actualFlightDistance: 0,
          )..hasImpacted = true;
          engine.applyHitToDummy(
            cast,
            def.damage * hits,
            roots ? CcType.root : CcType.none,
            roots ? def.ccDuration : 0.0,
            bonusLabel: roots
                ? '¡DAGAS A MÍ ($hits PLUMAS): INMOVILIZADO!'
                : 'DAGAS A MÍ ($hits PLUMAS)',
          );
        }
        return true;

      case 'thresh_q':
        final int stage = slot.recastStages[abilityIdx];
        if (stage == 0 || engine.dummy.threshHookSlotId != slot.slotId) {
          if (!engine.zeroCooldownMode) {
            slot.abilityCooldowns[abilityIdx] = def.cooldown;
          }
          engine.activeAbilities.add(
            ActiveCastAbility(
              casterSlotId: slot.slotId,
              casterName: slot.champion.name,
              champion: slot.champion,
              ability: def,
              origin: slot.position,
              target: slot.position + dir * def.range,
              direction: dir,
              actualFlightDistance: def.range,
              castStage: 0,
            ),
          );
          return true;
        } else {
          // Q2: Salto de la Muerte hacia el maniquí enganchado
          slot.recastStages[abilityIdx] = 0;
          slot.recastTimers[abilityIdx] = 0.0;
          slot.abilityCooldowns[abilityIdx] =
              engine.zeroCooldownMode ? 0.0 : def.cooldown;
          engine.dummy.threshHookSlotId = null;
          engine.dummy.threshHookTimer = 0.0;
          slot.position =
              engine.clampToWorld(engine.dummy.position - dir * 68.0);
          engine.floatingTexts.add(
            ArenaFloatingText(
              text: '¡SALTO DE SENTENCIA!',
              position: slot.position + const Offset(0, -60),
              color: const Color(0xFF34D399),
              fontSize: 16,
            ),
          );
          return true;
        }

      case 'alistar_w':
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        slot.activeDashTimer = 0.35;
        slot.activeDashAbilityIdx = abilityIdx;
        engine.activeAbilities.add(
          ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: slot.position,
            target: engine.dummy.position,
            direction: dir,
            actualFlightDistance: distToDummy,
          ),
        );
        return true;

      case 'alistar_q':
        // Verificar si Alistar está en pleno vuelo de Testarazo (W) -> activa el famoso Combo W + Q
        for (final cast in engine.activeAbilities) {
          if (cast.casterSlotId == slot.slotId &&
              cast.ability.id == 'ali_w' &&
              !cast.hasImpacted) {
            if (!engine.zeroCooldownMode) {
              slot.abilityCooldowns[abilityIdx] = def.cooldown;
            }
            cast.returning = true; // Flag de buffer W + Q activado
            return true;
          }
        }
        if (!engine.zeroCooldownMode) {
          slot.abilityCooldowns[abilityIdx] = def.cooldown;
        }
        if ((engine.dummy.position - slot.position).distance <=
            def.radius + PracticeDummyState.hitboxRadius * 0.75) {
          final cast = ActiveCastAbility(
            casterSlotId: slot.slotId,
            casterName: slot.champion.name,
            champion: slot.champion,
            ability: def,
            origin: slot.position,
            target: slot.position,
            direction: dir,
            actualFlightDistance: 0,
          )..hasImpacted = true;
          engine.applyHitToDummy(cast, def.damage, def.ccType, def.ccDuration);
        }
        return true;
    }

    return false;
  }

  static bool updateCustomAbility(
    WomboArenaEngine engine,
    ActiveCastAbility cast,
    double dt,
  ) {
    final WomboAbilityDef def = cast.ability;
    final ArenaPlayerSlot? caster = engine.findSlotById(cast.casterSlotId);

    switch (def.customMechanicId) {
      case 'ornn_q':
        if (cast.isCasting) return false;
        final double travelled = def.travelSpeed * cast.activeElapsed;
        cast.currentPos = cast.origin + cast.direction * travelled;
        if (!cast.hasImpacted) {
          final double d = (engine.dummy.position - cast.currentPos).distance;
          if (d <= def.radius + PracticeDummyState.hitboxRadius * 0.7) {
            cast.hasImpacted = true;
            engine.applyHitToDummy(cast, def.damage, def.ccType, def.ccDuration);
          }
        }
        if (travelled >= cast.actualFlightDistance) {
          engine.props.removeWhere(
            (p) =>
                p.ownerSlotId == cast.casterSlotId &&
                p.kind == ArenaPropKind.ornnPillar,
          );
          engine.props.add(
            ArenaProp(
              id: engine.nextPropId('ornn_pillar'),
              ownerSlotId: cast.casterSlotId,
              kind: ArenaPropKind.ornnPillar,
              position: cast.target,
              radius: 64.0,
              remainingDuration: 4.0,
              color: const Color(0xFFFB923C),
            ),
          );
          return true;
        }
        return false;

      case 'ornn_w':
        if (caster != null) {
          caster.position =
              engine.clampToWorld(caster.position + cast.direction * (145.0 * dt));
          cast.origin = caster.position;
        }
        const int totalTicks = 4;
        final double tickInterval = def.lingerDuration / totalTicks;
        final int expectedTicks =
            ((cast.activeElapsed / tickInterval).floor() + 1).clamp(0, totalTicks);
        while (cast.ticksApplied < expectedTicks) {
          cast.ticksApplied++;
          if (engine.isDummyInsideCone(
            cast.origin,
            cast.direction,
            def.range,
            0.92,
          )) {
            final bool isLast = cast.ticksApplied == totalTicks;
            if (isLast) {
              engine.dummy.isBrittle = true;
              engine.dummy.brittleTimer = 4.5;
            }
            engine.applyHitToDummy(
              cast,
              (def.damage / totalTicks).roundToDouble(),
              CcType.none,
              0.0,
              bonusLabel: isLast ? '¡QUEBRADIZO APLICADO!' : null,
            );
          }
        }
        return cast.activeElapsed >= def.lingerDuration;

      case 'ornn_e':
        if (cast.isCasting) return false;
        final double step = def.travelSpeed * dt;
        cast.currentPos += cast.direction * step;
        if (caster != null) {
          caster.position = engine.clampToWorld(cast.currentPos);
        }
        if (!cast.returning) {
          final double dDummy = (engine.dummy.position - cast.currentPos).distance;
          if (dDummy <= 95.0 + PracticeDummyState.hitboxRadius * 0.6) {
            cast.returning = true;
            engine.applyHitToDummy(cast, 115.0, CcType.none, 0.0);
          }
        }

        int hitPillarIdx = -1;
        bool hitTerrain = false;
        for (int i = 0; i < engine.props.length; i++) {
          final p = engine.props[i];
          if (p.kind == ArenaPropKind.ornnPillar ||
              p.kind == ArenaPropKind.jarvanCrater) {
            if ((cast.currentPos - p.position).distance <= p.radius + 78.0) {
              hitTerrain = true;
              if (p.kind == ArenaPropKind.ornnPillar) hitPillarIdx = i;
              break;
            }
          }
        }
        if (!hitTerrain &&
            isNearWallOrTerrain(
              engine,
              cast.currentPos,
              margin: 105.0,
              includePillars: false,
            )) {
          hitTerrain = true;
        }

        if (hitTerrain && !cast.hasImpacted) {
          cast.hasImpacted = true;
          final Offset shockPos = hitPillarIdx >= 0
              ? engine.props[hitPillarIdx].position
              : cast.currentPos;
          if (hitPillarIdx >= 0) {
            engine.props.removeAt(hitPillarIdx);
          }
          if ((engine.dummy.position - shockPos).distance <=
              def.radius + PracticeDummyState.hitboxRadius * 0.8) {
            engine.applyHitToDummy(
              cast,
              def.damage,
              CcType.knockup,
              def.ccDuration,
              bonusLabel: '¡CHOQUE VOLCÁNICO: DERRIBO AÉREO!',
            );
          }
          engine.activeAbilities.add(
            ActiveCastAbility(
              casterSlotId: cast.casterSlotId,
              casterName: cast.casterName,
              champion: cast.champion,
              ability: WomboAbilityDef(
                id: 'ornn_e_shock',
                keyLabel: 'E',
                name: 'Onda Volcánica',
                physicsKind: AbilityPhysicsKind.groundAoe,
                primaryColor: def.primaryColor,
                accentColor: Colors.white,
                cooldown: 0,
                castDuration: 0,
                range: 0,
                radius: def.radius,
                lingerDuration: 0.35,
                damage: 0,
              ),
              origin: shockPos,
              target: shockPos,
              direction: cast.direction,
              actualFlightDistance: 0,
            )..hasImpacted = true,
          );
          return true;
        }
        return (cast.currentPos - cast.origin).distance >=
            cast.actualFlightDistance;

      case 'leesin_q':
        if (cast.castStage == 0) {
          final double travelled = def.travelSpeed * cast.activeElapsed;
          cast.currentPos = cast.origin + cast.direction * travelled;
          if (!cast.hasImpacted) {
            final double d = (engine.dummy.position - cast.currentPos).distance;
            if (d <= def.radius + PracticeDummyState.hitboxRadius * 0.75) {
              cast.hasImpacted = true;
              engine.dummy.leeSonicSlotId = cast.casterSlotId;
              engine.dummy.leeSonicTimer = 3.5;
              if (caster != null) {
                caster.recastStages[0] = 1;
                caster.recastTimers[0] = 3.5;
                caster.pendingCooldowns[0] = def.cooldown;
                caster.abilityCooldowns[0] = 0.18;
              }
              engine.applyHitToDummy(
                cast,
                def.damage,
                CcType.none,
                0.0,
                bonusLabel: '¡ONDA SÓNICA! (Pulsa Q2)',
              );
              return true;
            }
          }
          return travelled >= cast.actualFlightDistance;
        } else {
          if (caster == null) return true;
          final Offset toDummy = engine.dummy.position - caster.position;
          final double rem = toDummy.distance;
          final double step = 1950.0 * dt;
          if (rem <= step + 62.0) {
            caster.position = engine.clampToWorld(
              engine.dummy.position - engine.normalizeVec(toDummy) * 58.0,
            );
            cast.currentPos = caster.position;
            if (!cast.hasImpacted) {
              cast.hasImpacted = true;
              engine.applyHitToDummy(
                cast,
                (def.damage * 1.38).roundToDouble(),
                CcType.none,
                0.0,
                bonusLabel: '¡GOLPE RESONANTE!',
              );
            }
            return true;
          }
          caster.position = engine.clampToWorld(
            caster.position + engine.normalizeVec(toDummy) * step,
          );
          cast.currentPos = caster.position;
          return false;
        }

      case 'jarvan_q':
        if (cast.isCasting) return false;
        if (cast.castStage == 0) {
          if (!cast.hasImpacted) {
            cast.hasImpacted = true;
            final double perp = engine.distancePointToSegment(
              engine.dummy.position,
              cast.origin,
              cast.target,
            );
            if (perp <= def.radius + PracticeDummyState.hitboxRadius * 0.7) {
              engine.applyHitToDummy(cast, def.damage, CcType.none, 0.0);
            }
          }
          return cast.activeElapsed >= 0.24;
        } else {
          final double step = def.travelSpeed * dt;
          cast.currentPos += cast.direction * step;
          if (caster != null) {
            caster.position = engine.clampToWorld(cast.currentPos);
          }
          if (!cast.hasImpacted) {
            final double d = (engine.dummy.position - cast.currentPos).distance;
            if (d <= 125.0 + PracticeDummyState.hitboxRadius * 0.75) {
              cast.hasImpacted = true;
              engine.applyHitToDummy(
                cast,
                (def.damage * 1.25).roundToDouble(),
                CcType.knockup,
                def.ccDuration,
                bonusLabel: '¡COMBO E+Q DEMACIANO!',
              );
            }
          }
          return (cast.currentPos - cast.origin).distance >=
              cast.actualFlightDistance;
        }

      case 'fiddle_r':
        if (cast.isCasting) return false;
        if (caster != null && cast.ticksApplied == 0) {
          caster.position = cast.target;
        }
        if (caster != null) {
          cast.origin = caster.position;
          cast.target = caster.position;
        }
        const int ticks = 6;
        final double interval = def.lingerDuration / ticks;
        final int expected =
            ((cast.activeElapsed / interval).floor() + 1).clamp(0, ticks);
        while (cast.ticksApplied < expected) {
          cast.ticksApplied++;
          if ((engine.dummy.position - cast.origin).distance <=
              def.radius + PracticeDummyState.hitboxRadius * 0.75) {
            final bool first = cast.ticksApplied == 1;
            engine.applyHitToDummy(
              cast,
              (def.damage / ticks).roundToDouble(),
              first ? CcType.fear : CcType.none,
              first ? def.ccDuration : 0.0,
              bonusLabel: first ? '¡TORMENTA DE CUERVOS!' : null,
            );
          }
        }
        return cast.activeElapsed >= def.lingerDuration;

      case 'syndra_q':
        if (cast.isCasting) return false;
        if (!cast.hasImpacted) {
          cast.hasImpacted = true;
          if ((engine.dummy.position - cast.target).distance <=
              def.radius + PracticeDummyState.hitboxRadius * 0.7) {
            engine.applyHitToDummy(cast, def.damage, CcType.none, 0.0);
          }
          final existing = engine.props
              .where((p) =>
                  p.ownerSlotId == cast.casterSlotId &&
                  p.kind == ArenaPropKind.syndraSphere)
              .toList();
          if (existing.length >= 4) {
            engine.props.remove(existing.first);
          }
          engine.props.add(
            ArenaProp(
              id: engine.nextPropId('syn_sphere'),
              ownerSlotId: cast.casterSlotId,
              kind: ArenaPropKind.syndraSphere,
              position: cast.target,
              radius: 44.0,
              remainingDuration: 6.0,
              color: def.primaryColor,
            ),
          );
        }
        return cast.activeElapsed >= 0.20;

      case 'yone_r':
        if (cast.isCasting) return false;
        if (!cast.hasImpacted) {
          cast.hasImpacted = true;
          if (caster != null) {
            caster.position = cast.target;
          }
          final double perp = engine.distancePointToSegment(
            engine.dummy.position,
            cast.origin,
            cast.target,
          );
          if (perp <= 125.0 + PracticeDummyState.hitboxRadius * 0.75) {
            final Offset dragDest =
                engine.clampToWorld(cast.target - cast.direction * 65.0);
            engine.dummy.applyImpulse((dragDest - engine.dummy.position) * 7.2);
            engine.applyHitToDummy(
              cast,
              def.damage,
              CcType.knockup,
              def.ccDuration,
              bonusLabel: '¡DESTINO SELLADO!',
            );
          }
        }
        return cast.activeElapsed >= 0.30;

      case 'orianna_r':
        final ball = caster != null ? _ensureOriannaBall(engine, caster) : null;
        if (ball != null) {
          cast.origin = ball.position;
          cast.target = ball.position;
        }
        if (cast.isCasting) return false;
        if (!cast.hasImpacted) {
          cast.hasImpacted = true;
          final double d = (engine.dummy.position - cast.target).distance;
          if (d <= def.radius + PracticeDummyState.hitboxRadius * 0.8) {
            engine.dummy.applyImpulse((cast.target - engine.dummy.position) * 7.5);
            engine.applyHitToDummy(
              cast,
              def.damage,
              CcType.knockup,
              def.ccDuration,
              bonusLabel: '¡ONDA DE CHOQUE!',
            );
          }
        }
        return cast.activeElapsed >= 0.35;

      case 'thresh_q':
        if (cast.isCasting) return false;
        final double travelled = def.travelSpeed * cast.activeElapsed;
        cast.currentPos = cast.origin + cast.direction * travelled;
        if (!cast.hasImpacted) {
          final double d = (engine.dummy.position - cast.currentPos).distance;
          if (d <= def.radius + PracticeDummyState.hitboxRadius * 0.75) {
            cast.hasImpacted = true;
            engine.dummy.threshHookSlotId = cast.casterSlotId;
            engine.dummy.threshHookTimer = 3.0;
            // Dos tirones cortos hacia Thresh igual que en Wild Rift
            if (caster != null) {
              final Offset toThresh =
                  engine.normalizeVec(caster.position - engine.dummy.position);
              engine.dummy.applyImpulse(toThresh * 820.0);
              caster.recastStages[0] = 1;
              caster.recastTimers[0] = 3.0;
              caster.pendingCooldowns[0] = def.cooldown;
              caster.abilityCooldowns[0] = 0.25;
            }
            engine.applyHitToDummy(
              cast,
              def.damage,
              CcType.stun,
              def.ccDuration,
              bonusLabel: '¡ENGANCHADO! (Pulsa Q2 para volar)',
            );
            return true;
          }
        }
        return travelled >= cast.actualFlightDistance;

      case 'alistar_w':
        if (caster == null) return true;
        final Offset toDummy = engine.dummy.position - caster.position;
        final double rem = toDummy.distance;
        final double step = def.travelSpeed * dt;
        if (rem <= step + 68.0) {
          caster.position = engine.clampToWorld(
            engine.dummy.position - engine.normalizeVec(toDummy) * 58.0,
          );
          cast.hasImpacted = true;
          if (cast.returning) {
            // Buffer W + Q activado: NO empuja lejos, sino que Pulveriza en el sitio!
            final WomboAbilityDef qDef = caster.champion.abilities[0];
            engine.applyHitToDummy(
              cast,
              def.damage + qDef.damage,
              CcType.knockup,
              1.25,
              bonusLabel: '¡COMBO W+Q PULVERIZAR!',
            );
          } else {
            // Testarazo estándar: empuja lejos al maniquí
            engine.dummy.applyImpulse(cast.direction * 2100.0);
            engine.applyHitToDummy(cast, def.damage, def.ccType, def.ccDuration);
          }
          return true;
        }
        caster.position = engine.clampToWorld(
          caster.position + engine.normalizeVec(toDummy) * step,
        );
        cast.currentPos = caster.position;
        return false;
    }

    return true;
  }

  static void updateArenaProps(WomboArenaEngine engine, double dt) {
    for (int i = engine.props.length - 1; i >= 0; i--) {
      final prop = engine.props[i];
      prop.elapsed += dt;
      prop.remainingDuration -= dt;

      if (prop.kind == ArenaPropKind.ornnRam) {
        final owner = engine.findSlotById(prop.ownerSlotId);
        if (!prop.triggered && owner != null) {
          final Offset toOrnn = owner.position - prop.position;
          if (toOrnn.distance > 25.0) {
            prop.direction = engine.normalizeVec(toOrnn);
            prop.velocity = prop.direction * 720.0;
          }
        }
        prop.position += prop.velocity * dt;

        if (!prop.secondaryHitDone && owner != null) {
          final double d = (engine.dummy.position - prop.position).distance;
          if (d <= prop.radius + PracticeDummyState.hitboxRadius * 0.75) {
            prop.secondaryHitDone = true;
            final WomboAbilityDef rDef = owner.champion.abilities[3];
            final cast = ActiveCastAbility(
              casterSlotId: owner.slotId,
              casterName: owner.champion.name,
              champion: owner.champion,
              ability: rDef,
              origin: prop.position,
              target: prop.position,
              direction: prop.direction,
              actualFlightDistance: 0,
            )..hasImpacted = true;

            if (!prop.triggered) {
              engine.dummy.isBrittle = true;
              engine.dummy.brittleTimer = 4.5;
              engine.applyHitToDummy(
                cast,
                165.0,
                CcType.slow,
                1.6,
                bonusLabel: '¡R1: QUEBRADIZO APLICADO!',
              );
            } else {
              engine.applyHitToDummy(
                cast,
                rDef.damage,
                CcType.knockup,
                rDef.ccDuration,
                bonusLabel: '¡R2 FORJA: DERRIBO + QUEBRADIZO!',
              );
              engine.dummy.isBrittle = true;
              engine.dummy.brittleTimer = 4.5;
            }
          }
        }
      } else if (prop.kind == ArenaPropKind.syndraSphere && prop.triggered) {
        prop.position = engine.clampToWorld(prop.position + prop.velocity * dt);
        prop.velocity = prop.velocity * math.max(0.0, 1.0 - 3.8 * dt);
        if (prop.velocity.distance < 40.0) {
          prop.velocity = Offset.zero;
          prop.triggered = false;
        } else if (!prop.secondaryHitDone) {
          final double d = (engine.dummy.position - prop.position).distance;
          if (d <= prop.radius + PracticeDummyState.hitboxRadius * 0.8) {
            prop.secondaryHitDone = true;
            final owner = engine.findSlotById(prop.ownerSlotId);
            if (owner != null) {
              final cast = ActiveCastAbility(
                casterSlotId: owner.slotId,
                casterName: owner.champion.name,
                champion: owner.champion,
                ability: owner.champion.abilities[2],
                origin: prop.position,
                target: prop.position,
                direction: prop.direction,
                actualFlightDistance: 0,
              )..hasImpacted = true;
              engine.applyHitToDummy(
                cast,
                145.0,
                CcType.stun,
                1.35,
                bonusLabel: '¡ESFERA DISPERSADA: ATURDIDO!',
              );
            }
          }
        }
      } else if (prop.kind == ArenaPropKind.lissandraClaw) {
        prop.position = engine.clampToWorld(prop.position + prop.velocity * dt);
        if (!prop.secondaryHitDone) {
          final double d = (engine.dummy.position - prop.position).distance;
          if (d <= prop.radius + PracticeDummyState.hitboxRadius * 0.7) {
            prop.secondaryHitDone = true;
            final owner = engine.findSlotById(prop.ownerSlotId);
            if (owner != null) {
              final cast = ActiveCastAbility(
                casterSlotId: owner.slotId,
                casterName: owner.champion.name,
                champion: owner.champion,
                ability: owner.champion.abilities[2],
                origin: prop.position,
                target: prop.position,
                direction: prop.direction,
                actualFlightDistance: 0,
              )..hasImpacted = true;
              engine.applyHitToDummy(cast, 185.0, CcType.none, 0.0);
            }
          }
        }
      } else if (prop.kind == ArenaPropKind.veigarCage &&
          prop.elapsed >= 0.35 &&
          !prop.secondaryHitDone) {
        final double dist = (engine.dummy.position - prop.position).distance;
        final double ringDelta = (dist - prop.radius).abs();
        if (ringDelta <= 54.0 + PracticeDummyState.hitboxRadius * 0.45) {
          prop.secondaryHitDone = true;
          engine.dummy.velocity = Offset.zero;
          engine.applyDirectCcToDummy(
            CcType.stun,
            1.75,
            casterSlotId: prop.ownerSlotId,
            popupLabel: '¡HORIZONTE DE SUCESOS: ATURDIDO!',
          );
        }
      } else if (prop.kind == ArenaPropKind.oriannaBall) {
        prop.remainingDuration = 999999.0;
        if (prop.triggered && engine.slots.isNotEmpty) {
          final int carrierIdx =
              prop.storedValue.round().clamp(0, engine.slots.length - 1);
          final carrier = engine.slots[carrierIdx];
          prop.position = carrier.position + carrier.facingDir * 46.0;
        }
      } else if (prop.kind == ArenaPropKind.ekkoClone) {
        prop.remainingDuration = 999999.0;
        final owner = engine.findSlotById(prop.ownerSlotId);
        if (owner != null && owner.positionTrail.isNotEmpty) {
          prop.position = owner.positionTrail.first;
        }
      } else if (prop.kind == ArenaPropKind.ekkoSphere &&
          prop.elapsed >= 0.75 &&
          !prop.secondaryHitDone) {
        final owner = engine.findSlotById(prop.ownerSlotId);
        if (owner != null &&
            (owner.position - prop.position).distance <= prop.radius) {
          prop.secondaryHitDone = true;
          prop.remainingDuration = 0.25;
          if ((engine.dummy.position - prop.position).distance <=
              prop.radius + PracticeDummyState.hitboxRadius * 0.75) {
            final cast = ActiveCastAbility(
              casterSlotId: owner.slotId,
              casterName: owner.champion.name,
              champion: owner.champion,
              ability: owner.champion.abilities[1],
              origin: prop.position,
              target: prop.position,
              direction: owner.facingDir,
              actualFlightDistance: 0,
            )..hasImpacted = true;
            engine.applyHitToDummy(
              cast,
              140.0,
              CcType.stun,
              2.0,
              bonusLabel: '¡CONVERGENCIA PARALELA: ATURDIDO!',
            );
          }
        }
      } else if (prop.kind == ArenaPropKind.katarinaDagger &&
          prop.elapsed >= prop.storedValue) {
        final owner = engine.findSlotById(prop.ownerSlotId);
        if (owner != null &&
            (owner.position - prop.position).distance <= 88.0) {
          engine.props.removeAt(i);
          owner.abilityCooldowns[2] =
              math.min(owner.abilityCooldowns[2], 0.20);
          if ((engine.dummy.position - prop.position).distance <=
              225.0 + PracticeDummyState.hitboxRadius * 0.75) {
            final cast = ActiveCastAbility(
              casterSlotId: owner.slotId,
              casterName: owner.champion.name,
              champion: owner.champion,
              ability: owner.champion.abilities[0],
              origin: owner.position,
              target: owner.position,
              direction: owner.facingDir,
              actualFlightDistance: 0,
            )..hasImpacted = true;
            engine.applyHitToDummy(
              cast,
              215.0,
              CcType.none,
              0.0,
              bonusLabel: '¡GIRO DE DAGA: E REINICIADA!',
            );
          } else {
            engine.floatingTexts.add(
              ArenaFloatingText(
                text: '¡DAGA: SHUNPO LISTO!',
                position: owner.position + const Offset(0, -60),
                color: const Color(0xFFFB7185),
                fontSize: 15,
              ),
            );
          }
          continue;
        }
      }

      if (prop.remainingDuration <= 0) {
        engine.props.removeAt(i);
        if (prop.kind == ArenaPropKind.yoneAnchor) {
          final owner = engine.findSlotById(prop.ownerSlotId);
          if (owner != null) {
            _snapBackYoneSpirit(engine, owner, prop);
          }
        } else if (prop.kind == ArenaPropKind.luxSingularity ||
            prop.kind == ArenaPropKind.gragasBarrel ||
            prop.kind == ArenaPropKind.ziggsSatchel) {
          final owner = engine.findSlotById(prop.ownerSlotId);
          final int idx = prop.storedValue.round().clamp(0, 3);
          if (owner != null) {
            WomboSharedPhysics.detonateZonePropImpact(
              engine,
              owner,
              owner.champion.abilities[idx],
              prop,
            );
          }
        }
      }
    }
  }

  static bool isNearWallOrTerrain(
    WomboArenaEngine engine,
    Offset pos, {
    double margin = 175.0,
    bool includePillars = true,
  }) {
    const double halfW = WomboArenaEngine.worldWidth / 2;
    const double halfH = WomboArenaEngine.worldHeight / 2;
    if (pos.dx.abs() >= halfW - margin || pos.dy.abs() >= halfH - margin) {
      return true;
    }
    if (includePillars) {
      for (final p in engine.props) {
        if (p.kind == ArenaPropKind.ornnPillar ||
            p.kind == ArenaPropKind.jarvanCrater) {
          if ((pos - p.position).distance <= p.radius + 95.0) {
            return true;
          }
        }
      }
    }
    return false;
  }

  static HitModificationResult modifyIncomingHit(
    WomboArenaEngine engine,
    ArenaPlayerSlot? casterSlot,
    ActiveCastAbility cast,
    double baseDamage,
    CcType ccType,
    double ccDuration,
  ) {
    double dmg = baseDamage;
    CcType cc = ccType;
    double dur = ccDuration;
    String? popup;

    final String champId = casterSlot?.champion.id ?? '';
    final String abId = cast.ability.id;

    if (abId == 'malph_q' && casterSlot != null) {
      casterSlot.moveSpeedBonus = 0.28;
      casterSlot.moveSpeedTimer = 2.5;
    }

    if (champId == 'darius') {
      if (abId == 'dar_r') {
        final int stacks = engine.dummy.dariusStacks;
        if (stacks > 0) {
          dmg = (dmg * (1.0 + stacks * 0.20)).roundToDouble();
          popup = stacks >= 5
              ? '¡GUILLOTINA 5/5 MÁXIMA! (${dmg.round()})'
              : 'GUILLOTINA ($stacks/5 cargas)';
        }
      } else {
        engine.dummy.dariusStacks = math.min(5, engine.dummy.dariusStacks + 1);
        engine.dummy.dariusTimer = 5.0;
        if (engine.dummy.dariusStacks == 5) {
          popup = '¡HEMORRAGIA 5/5 (PODER NOXIANO)!';
        }
      }
    }

    if ((abId == 'gar_r' || abId == 'jnx_r' || abId == 'vei_r') &&
        engine.dummy.totalDamage >= 450) {
      final double execBonus =
          math.min(275.0, engine.dummy.totalDamage * 0.22).roundToDouble();
      dmg += execBonus;
      popup = '¡DAÑO DE EJECUCIÓN! (+${execBonus.round()})';
    }

    if (abId == 'gnar_r') {
      final Offset projected = engine.dummy.position + cast.direction * 220.0;
      if (isNearWallOrTerrain(engine, projected)) {
        dmg = (dmg * 1.35).roundToDouble();
        cc = CcType.stun;
        dur = 1.75;
        popup = '¡CONTRA EL MURO: ATURDIDO!';
      }
    }

    if (abId == 'lil_q' && casterSlot != null) {
      casterSlot.moveSpeedBonus = 0.34;
      casterSlot.moveSpeedTimer = 3.5;
    }

    if (champId == 'hecarim' &&
        cast.ability.id == 'basic_melee_emp' &&
        casterSlot != null) {
      engine.dummy.applyImpulse(cast.direction * 1450.0);
      popup = '¡CARGA DEVASTADORA!';
    }

    if (abId == 'dia_q') {
      engine.dummy.dianaMoonlightTimer = 3.5;
      popup = 'LUZ LUNAR APLICADA';
    } else if (abId == 'dia_e' &&
        casterSlot != null &&
        engine.dummy.dianaMoonlightTimer > 0) {
      engine.dummy.dianaMoonlightTimer = 0.0;
      casterSlot.abilityCooldowns[2] = 0.0;
      popup = '¡LUZ LUNAR: E REINICIADA!';
    }

    if (champId == 'lux') {
      if ((cast.ability.keyLabel == 'AA' || abId == 'lux_r') &&
          engine.dummy.luxIlluminationTimer > 0) {
        engine.dummy.luxIlluminationTimer = abId == 'lux_r' ? 4.5 : 0.0;
        dmg += 140.0;
        popup = '¡ILUMINACIÓN DETONADA! (+140)';
      } else if (cast.ability.keyLabel != 'AA') {
        engine.dummy.luxIlluminationTimer = 4.5;
      }
    }

    if (champId == 'brand' && cast.ability.keyLabel != 'AA') {
      final bool wasAblaze = engine.dummy.brandAblazeTimer > 0;
      if (abId == 'bra_w' && wasAblaze) {
        dmg = (dmg * 1.25).roundToDouble();
        popup = '¡PILAR POTENCIADO (+25%)!';
      } else if (abId == 'bra_q' && wasAblaze) {
        cc = CcType.stun;
        dur = 1.5;
        popup = '¡ABRASAR EN LLAMAS: ATURDIDO!';
      }
      engine.dummy.brandAblazeTimer = 4.0;
      engine.dummy.brandOwnerSlotId = casterSlot?.slotId;
      if (engine.dummy.brandExplosionTimer <= 0) {
        engine.dummy.brandStacks = math.min(3, engine.dummy.brandStacks + 1);
        if (engine.dummy.brandStacks >= 3) {
          engine.dummy.brandExplosionTimer = 1.25;
          popup ??= '¡LLAMARADA 3/3 CARGANDO EXPLOSIÓN!';
        }
      }
    }

    // Ezreal: Q reembolsa 1.2s a todas las habilidades; W deja anillo que el siguiente impacto detona (+185)
    if (champId == 'ezreal' && casterSlot != null) {
      if (abId == 'ez_w') {
        engine.dummy.ezrealFluxTimer = 4.0;
        popup = 'FLUJO DE ESENCIA APLICADO';
      } else if (engine.dummy.ezrealFluxTimer > 0) {
        engine.dummy.ezrealFluxTimer = 0.0;
        dmg += 185.0;
        popup = '¡FLUJO DETONADO! (+185)';
      }
      if (abId == 'ez_q') {
        for (int i = 0; i < 4; i++) {
          casterSlot.abilityCooldowns[i] =
              math.max(0.0, casterSlot.abilityCooldowns[i] - 1.2);
        }
      }
    }

    // Varus: Básicos acumulan Infección (1..3); Q y E detonan todas las marcas (+85 c/u)
    if (champId == 'varus') {
      if (cast.ability.keyLabel == 'AA') {
        engine.dummy.varusBlightStacks =
            math.min(3, engine.dummy.varusBlightStacks + 1);
        engine.dummy.varusBlightTimer = 5.0;
      } else if (abId == 'var_r') {
        engine.dummy.varusBlightStacks = 3;
        engine.dummy.varusBlightTimer = 5.0;
      } else if ((abId == 'var_q' || abId == 'var_e') &&
          engine.dummy.varusBlightStacks > 0) {
        final int n = engine.dummy.varusBlightStacks;
        engine.dummy.varusBlightStacks = 0;
        dmg += n * 85.0;
        popup = '¡INFECCIÓN DETONADA ($n/3: +${n * 85})!';
      }
    }

    // Jhin W: Florecer Mortal inmoviliza 1.75s si el maniquí fue dañado recientemente por el equipo
    if (abId == 'jhi_w') {
      if (engine.dummy.recentlyDamagedTimer > 0) {
        cc = CcType.root;
        dur = 1.75;
        popup = '¡FLORECER MORTAL: INMOVILIZADO!';
      } else {
        cc = CcType.slow;
        dur = 1.0;
      }
    }

    // Seraphine E: escalado fiel a Wild Rift (Sin CC -> Slow | Slow -> Root | Hard CC -> Stun)
    if (abId == 'ser_e') {
      if (engine.dummy.activeCcRemaining > 0 &&
          engine.dummy.activeCcType.isHardCc) {
        cc = CcType.stun;
        dur = 1.35;
        popup = '¡BEAT DROP: ATURDIDO!';
      } else if (engine.dummy.slowRemaining > 0) {
        cc = CcType.root;
        dur = 1.35;
        popup = '¡BEAT DROP: INMOVILIZADO!';
      }
    }

    return HitModificationResult(
      damage: dmg,
      ccType: cc,
      ccDuration: dur,
      popup: popup,
    );
  }

  static void onHitLandedPostDamage(
    WomboArenaEngine engine,
    ArenaPlayerSlot casterSlot,
    ActiveCastAbility cast,
    double finalDamage,
  ) {
    if (casterSlot.champion.id == 'yone') {
      for (final p in engine.props) {
        if (p.ownerSlotId == casterSlot.slotId &&
            p.kind == ArenaPropKind.yoneAnchor) {
          p.storedValue += finalDamage;
        }
      }
    }

    // Samira: alternar fuentes distintas (AA vs Q vs W vs E) sube el Rango de Estilo (E -> D -> C -> B -> A -> S)
    if (casterSlot.champion.id == 'samira' && cast.ability.id != 'sam_r') {
      final String key = cast.ability.keyLabel;
      if (key != casterSlot.lastSamiraHitKey) {
        casterSlot.lastSamiraHitKey = key;
        casterSlot.samiraStyleTimer = 6.0;
        if (casterSlot.samiraStyleRank < 6) {
          casterSlot.samiraStyleRank++;
          casterSlot.moveSpeedBonus = casterSlot.samiraStyleRank * 0.04;
          casterSlot.moveSpeedTimer = 4.0;
          if (casterSlot.samiraStyleRank == 6) {
            engine.floatingTexts.add(
              ArenaFloatingText(
                text: '¡ESTILO S: GATILLO INFERNAL LISTO!',
                position: casterSlot.position + const Offset(0, -64),
                color: const Color(0xFFFACC15),
                fontSize: 16.5,
              ),
            );
          }
        }
      }
    }
  }

  static ArenaProp _ensureOriannaBall(
    WomboArenaEngine engine,
    ArenaPlayerSlot slot,
  ) {
    for (final p in engine.props) {
      if (p.ownerSlotId == slot.slotId && p.kind == ArenaPropKind.oriannaBall) {
        return p;
      }
    }
    final ball = ArenaProp(
      id: engine.nextPropId('ori_ball'),
      ownerSlotId: slot.slotId,
      kind: ArenaPropKind.oriannaBall,
      position: slot.position + slot.facingDir * 48.0,
      radius: 42.0,
      remainingDuration: 999999.0,
      storedValue: engine.slots.indexOf(slot).clamp(0, 4).toDouble(),
      triggered: true,
      color: const Color(0xFFD8B4FE),
    );
    engine.props.add(ball);
    return ball;
  }

  static void _snapBackYoneSpirit(
    WomboArenaEngine engine,
    ArenaPlayerSlot slot,
    ArenaProp anchor,
  ) {
    slot.position = engine.clampToWorld(anchor.position);
    final double repeatDmg = (anchor.storedValue * 0.30).roundToDouble();
    if (repeatDmg >= 15.0) {
      engine.dummy.totalDamage += repeatDmg;
      slot.totalDamageDealt += repeatDmg;
      engine.dummy.hitFlashTimer = 0.22;
      engine.floatingTexts.add(
        ArenaFloatingText(
          text: '¡MARCA ESPIRITUAL YONE! (-${repeatDmg.round()})',
          position: engine.dummy.position + const Offset(0, -114),
          color: const Color(0xFFEF4444),
          fontSize: 18,
          duration: 1.1,
        ),
      );
    }
  }
}
