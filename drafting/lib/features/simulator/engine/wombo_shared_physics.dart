import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../models/wombo_models.dart';
import 'wombo_arena_engine.dart';

/// Librería de Funciones Físicas Compartidas (Fases 2 y 3).
/// Centraliza la matemática y colisiones reutilizables por el ~85% del catálogo sin duplicar código.
class WomboSharedPhysics {
  WomboSharedPhysics._();

  // ===========================================================================
  // FASE 2: BÁSICOS EMPODERADOS, SWEETSPOTS Y AURAS / GIROS MÓVILES
  // ===========================================================================

  /// Función única reutilizable para habilidades tipo Garen Q, Sett Q, Darius W, Leona Q, Blitz E, Wukong Q.
  /// Otorga velocidad de movimiento + reinicio del básico (AA-reset) + N golpes básicos modificados.
  static void activateEmpoweredAutoBuff(
    WomboArenaEngine engine,
    ArenaPlayerSlot slot,
    int abilityIdx,
    WomboAbilityDef def,
  ) {
    final EmpoweredAutoSpec spec = def.empoweredAuto ??
        EmpoweredAutoSpec(
          charges: 1,
          bonusDamage: def.damage,
          onHitCc: def.ccType,
          onHitCcDuration: def.ccDuration,
        );

    if (!engine.zeroCooldownMode) {
      slot.abilityCooldowns[abilityIdx] = def.cooldown;
    }

    // Reinicio real del temporizador de ataque básico (AA-Reset fiel a Wild Rift)
    slot.basicAttackCooldown = 0.0;
    slot.buffVfxTimer = 0.55;

    slot.empoweredAutoCharges = spec.charges;
    slot.empoweredAutoTimer = spec.duration;
    slot.activeEmpoweredAuto = spec;

    if (spec.moveSpeedBonus > 0) {
      slot.moveSpeedBonus = spec.moveSpeedBonus;
      slot.moveSpeedTimer = spec.duration;
      slot.moveSpeedTowardDummyOnly = spec.speedTowardDummyOnly;
    }

    final String label = spec.charges > 1
        ? '${def.keyLabel} VELOCIDAD + GOLPES x${spec.charges}'
        : '${def.keyLabel} GOLPE EMPODERADO LISTO';

    engine.floatingTexts.add(
      ArenaFloatingText(
        text: label,
        position: slot.position + const Offset(0, -60),
        color: def.primaryColor,
        fontSize: 15,
      ),
    );
  }

  /// Permite reposicionar en tiempo real un ataque con Sweetspot durante su animación al usar un Dash
  /// (ej. el combo clásico `Q + E` de Aatrox en Wild Rift).
  static void shiftActiveSweetspotOnDash(
    WomboArenaEngine engine,
    ArenaPlayerSlot slot,
    Offset deltaMove,
  ) {
    for (final cast in engine.activeAbilities) {
      if (cast.casterSlotId == slot.slotId &&
          cast.ability.physicsKind == AbilityPhysicsKind.sweetspotAttack &&
          !cast.hasImpacted) {
        cast.origin += deltaMove;
        cast.target += deltaMove;
      }
    }
  }

  /// Resuelve geometrías con Punto Dulce (`outerRing` de Darius Q / Lillia Q,
  /// `centerLineCone` de Sett W, y `tipBox` progresivo Q1/Q2/Q3 de Aatrox).
  static bool updateSweetspotAttack(
    WomboArenaEngine engine,
    ActiveCastAbility cast,
    double dt,
  ) {
    final WomboAbilityDef def = cast.ability;
    final ArenaPlayerSlot? caster = engine.findSlotById(cast.casterSlotId);

    // En anillos móviles (Darius Q, Lillia Q), el área acompaña al campeón mientras carga
    if (def.sweetspotKind == SweetspotKind.outerRing && caster != null) {
      cast.origin = caster.position;
      cast.target = caster.position;
    }

    if (cast.isCasting) return false;

    if (!cast.hasImpacted) {
      cast.hasImpacted = true;
      final Offset dummyPos = engine.dummy.position;
      const double hb = PracticeDummyState.hitboxRadius;

      switch (def.sweetspotKind) {
        case SweetspotKind.outerRing:
          final double dist = (dummyPos - cast.origin).distance;
          if (dist <= def.radius + hb * 0.75) {
            final double innerCut =
                def.innerRadius > 0 ? def.innerRadius : def.radius * 0.54;
            if (dist >= innerCut - hb * 0.25) {
              final double sweetDmg =
                  (def.damage * def.sweetspotMultiplier).roundToDouble();
              engine.applyHitToDummy(
                cast,
                sweetDmg,
                def.ccType,
                def.ccDuration,
                bonusLabel: def.sweetspotTrueDamage
                    ? '¡BORDE: DAÑO VERDADERO!'
                    : '¡FILO EXTERIOR!',
              );
            } else {
              // Golpe con el mango interior: daño reducido al 45%
              engine.applyHitToDummy(
                cast,
                (def.damage * 0.45).roundToDouble(),
                CcType.none,
                0.0,
              );
            }
          }
          break;

        case SweetspotKind.centerLineCone:
          if (engine.isDummyInsideCone(
            cast.origin,
            cast.direction,
            def.range,
            def.coneAngleRad,
          )) {
            final Offset endLine = cast.origin + cast.direction * def.range;
            final double perp =
                engine.distancePointToSegment(dummyPos, cast.origin, endLine);
            if (perp <= 52.0 + hb * 0.45) {
              final double trueDmg =
                  (def.damage * def.sweetspotMultiplier).roundToDouble();
              engine.applyHitToDummy(
                cast,
                trueDmg,
                def.ccType,
                def.ccDuration,
                bonusLabel: '¡CENTRO: DAÑO VERDADERO!',
              );
            } else {
              engine.applyHitToDummy(cast, def.damage, CcType.none, 0.0);
            }
          }
          break;

        case SweetspotKind.tipBox:
          _resolveProgressiveBladeStage(engine, cast);
          break;

        case SweetspotKind.none:
          final double dist = (dummyPos - cast.target).distance;
          if (dist <= def.radius + hb * 0.7) {
            engine.applyHitToDummy(cast, def.damage, def.ccType, def.ccDuration);
          }
          break;
      }
    }

    return cast.activeElapsed >= def.lingerDuration;
  }

  /// Secuencia progresiva Q1 (larga) -> Q2 (trapecio ancho) -> Q3 (impacto circular cercano) de Aatrox.
  static void _resolveProgressiveBladeStage(
    WomboArenaEngine engine,
    ActiveCastAbility cast,
  ) {
    final WomboAbilityDef def = cast.ability;
    final Offset dummyPos = engine.dummy.position;
    const double hb = PracticeDummyState.hitboxRadius;
    final int stage = cast.castStage; // 0=Q1, 1=Q2, 2=Q3

    if (stage == 0) {
      // Q1: Hoja larga y estrecha; punto dulce en la punta lejana
      final Offset tipEnd = cast.origin + cast.direction * def.range;
      final double perp =
          engine.distancePointToSegment(dummyPos, cast.origin, tipEnd);
      final double forwardDist = (dummyPos - cast.origin).distance;
      if (perp <= 68.0 + hb * 0.5 && forwardDist <= def.range + hb * 0.6) {
        final bool isTip = forwardDist >= def.range * 0.64;
        engine.applyHitToDummy(
          cast,
          isTip
              ? (def.damage * def.sweetspotMultiplier).roundToDouble()
              : def.damage,
          isTip ? def.ccType : CcType.none,
          isTip ? def.ccDuration : 0.0,
          bonusLabel: isTip ? '¡Q1 PUNTO DULCE!' : null,
        );
      }
    } else if (stage == 1) {
      // Q2: Barrido trapezoidal ancho; punto dulce en el borde frontal
      final double q2Range = def.range * 0.86;
      if (engine.isDummyInsideCone(
        cast.origin,
        cast.direction,
        q2Range,
        1.22,
      )) {
        final double dist = (dummyPos - cast.origin).distance;
        final bool isEdge = dist >= q2Range * 0.58;
        final double baseQ2 = def.damage * 1.20;
        engine.applyHitToDummy(
          cast,
          (isEdge ? baseQ2 * def.sweetspotMultiplier : baseQ2).roundToDouble(),
          isEdge ? def.ccType : CcType.none,
          isEdge ? def.ccDuration : 0.0,
          bonusLabel: isEdge ? '¡Q2 PUNTO DULCE!' : null,
        );
      }
    } else {
      // Q3: Golpe descendente circular cercano; punto dulce justo en el centro
      final Offset slamCenter = cast.origin + cast.direction * 185.0;
      cast.target = slamCenter;
      final double dist = (dummyPos - slamCenter).distance;
      if (dist <= 185.0 + hb * 0.65) {
        final bool isBullseye = dist <= 95.0 + hb * 0.45;
        final double baseQ3 = def.damage * 1.45;
        engine.applyHitToDummy(
          cast,
          (isBullseye ? baseQ3 * def.sweetspotMultiplier : baseQ3)
              .roundToDouble(),
          isBullseye ? def.ccType : CcType.none,
          isBullseye ? def.ccDuration * 1.2 : 0.0,
          bonusLabel: isBullseye ? '¡Q3 IMPACTO CENTRAL!' : null,
        );
      }
    }
  }

  /// Giro o aura continua por ticks que acompaña al campeón en movimiento
  /// (Garen E, Wukong R, Kennen R, Samira R, Katarina R, Amumu W, Alistar E, Morgana R).
  static bool updateMobileSpinAura(
    WomboArenaEngine engine,
    ActiveCastAbility cast,
    double dt,
  ) {
    final WomboAbilityDef def = cast.ability;
    final ArenaPlayerSlot? caster = engine.findSlotById(cast.casterSlotId);

    if (caster != null && def.allowMoveWhileSpinning) {
      cast.origin = caster.position;
      cast.target = caster.position;
    }

    if (cast.isCasting) return false;

    final double activeTime = cast.activeElapsed;
    final int totalTicks = math.max(2, def.channelTicks);
    final double tickInterval = def.lingerDuration / totalTicks;
    final int expectedTicks =
        ((activeTime / tickInterval).floor() + 1).clamp(0, totalTicks);

    while (cast.ticksApplied < expectedTicks) {
      cast.ticksApplied++;
      final double dist = (engine.dummy.position - cast.origin).distance;
      if (dist <= def.radius + PracticeDummyState.hitboxRadius * 0.75) {
        final double tickDmg = (def.damage / totalTicks).roundToDouble();
        final bool isFirstTick = cast.ticksApplied == 1;
        final bool isFinalTick = cast.ticksApplied == totalTicks;

        CcType tickCc = isFirstTick ? def.ccType : CcType.none;
        double tickCcDur = isFirstTick ? def.ccDuration : 0.0;
        String? endLabel;

        // Cadenas/Auras que aturden al completar los ticks en rango (Morgana R, Alistar E)
        if (isFinalTick && def.tetherEndStunDuration > 0) {
          tickCc = CcType.stun;
          tickCcDur = def.tetherEndStunDuration;
          endLabel = '¡CADENA COMPLETADA: ATURDIDO!';
        }

        engine.applyHitToDummy(
          cast,
          tickDmg,
          tickCc,
          tickCcDur,
          bonusLabel: endLabel,
        );
      }
    }

    return activeTime >= def.lingerDuration;
  }

  // ===========================================================================
  // FASE 3: PROYECTILES BUMERÁN, GANCHOS, DESPLAZAMIENTOS Y ZONAS DETONABLES
  // ===========================================================================

  /// Proyectil de ida y vuelta que regresa dinámicamente hacia la posición actual del campeón
  /// (Ahri Q, Gnar Q, Ekko Q). Permite reposicionarse para asegurar el golpe de retorno.
  static bool updateBoomerangProjectile(
    WomboArenaEngine engine,
    ActiveCastAbility cast,
    double dt,
  ) {
    if (cast.isCasting) return false;
    final WomboAbilityDef def = cast.ability;
    final double speed = math.max(650.0, def.travelSpeed);
    final ArenaPlayerSlot? caster = engine.findSlotById(cast.casterSlotId);

    if (!cast.returning) {
      cast.currentPos += cast.direction * (speed * dt);
      final double outDist = (cast.currentPos - cast.origin).distance;

      if (!cast.hasImpacted) {
        final double dDummy = (engine.dummy.position - cast.currentPos).distance;
        if (dDummy <= def.radius + PracticeDummyState.hitboxRadius * 0.7) {
          cast.hasImpacted = true;
          engine.applyHitToDummy(
            cast,
            (def.damage * 0.48).roundToDouble(),
            def.ccType,
            def.ccDuration,
          );
        }
      }

      if (outDist >= cast.actualFlightDistance) {
        cast.returning = true;
      }
      return false;
    } else {
      final Offset returnGoal = caster?.position ?? cast.origin;
      final Offset toCaster = returnGoal - cast.currentPos;
      final double remDist = toCaster.distance;
      final Offset retDir = engine.normalizeVec(toCaster);
      cast.direction = retDir;

      final double step = speed * 1.15 * dt;
      if (remDist <= step + 28.0) {
        return true;
      }
      cast.currentPos += retDir * step;

      if (!cast.returnImpacted) {
        final double dDummy = (engine.dummy.position - cast.currentPos).distance;
        if (dDummy <= def.radius + PracticeDummyState.hitboxRadius * 0.75) {
          cast.returnImpacted = true;
          final double retDmg = (def.damage * 0.56).roundToDouble();
          engine.applyHitToDummy(
            cast,
            retDmg,
            CcType.none,
            0.0,
            bonusLabel: def.sweetspotTrueDamage
                ? '¡RETORNO: DAÑO VERDADERO!'
                : '¡IMPACTO DE VUELTA!',
          );
        }
      }
      return false;
    }
  }

  /// Motor unificado de ganchos, agarres con transporte (`Sett R`, `Vi R`) y tracciones.
  static bool updateHookAndPull(
    WomboArenaEngine engine,
    ActiveCastAbility cast,
    double dt,
  ) {
    if (cast.isCasting) return false;
    final WomboAbilityDef def = cast.ability;
    final ArenaPlayerSlot? caster = engine.findSlotById(cast.casterSlotId);

    // Caso 1: Agarre y Transporte Aéreo (Sett R, Vi R)
    if (def.displacementMode == DisplacementMode.carryAndSlam) {
      if (caster == null) return true;
      final double speed = math.max(1350.0, def.travelSpeed);

      if (!cast.carryingDummy) {
        final Offset toDummy = engine.dummy.position - caster.position;
        final double d = toDummy.distance;
        final Offset stepDir = engine.normalizeVec(toDummy);
        final double step = speed * dt;
        if (d <= step + 72.0) {
          caster.position = engine.dummy.position;
          cast.carryingDummy = true;
          engine.dummy.carriedBySlotId = caster.slotId;
          engine.applyDirectCcToDummy(
            CcType.suppression,
            0.45,
            casterSlotId: caster.slotId,
          );
          final double slamTravel =
              def.displacementDistance > 0 ? def.displacementDistance : 260.0;
          cast.target =
              engine.clampToWorld(caster.position + cast.direction * slamTravel);
        } else {
          caster.position = engine.clampToWorld(caster.position + stepDir * step);
          cast.currentPos = caster.position;
        }
        return false;
      } else {
        final Offset toSlam = cast.target - caster.position;
        final double rem = toSlam.distance;
        final double step = speed * 1.05 * dt;
        if (rem <= step + 18.0) {
          caster.position = cast.target;
          cast.currentPos = cast.target;
          engine.dummy.carriedBySlotId = null;
          engine.dummy.position =
              engine.clampToWorld(cast.target + cast.direction * 48.0);
          cast.carryingDummy = false;
          if (!cast.hasImpacted) {
            cast.hasImpacted = true;
            engine.applyHitToDummy(
              cast,
              def.damage,
              def.ccType,
              def.ccDuration,
              bonusLabel: '¡IMPACTO DE AGARRE!',
            );
          }
          return true;
        } else {
          caster.position =
              engine.clampToWorld(caster.position + engine.normalizeVec(toSlam) * step);
          cast.currentPos = caster.position;
          return false;
        }
      }
    }

    // Caso 2: Tracción inmediata en cono o área cercana (Darius E, Sett E, Thresh E)
    if (def.travelSpeed <= 0) {
      if (!cast.hasImpacted) {
        cast.hasImpacted = true;
        final bool hit = def.coneAngleRad >= 2.8
            ? (engine.dummy.position - cast.origin).distance <=
                def.range + PracticeDummyState.hitboxRadius * 0.75
            : engine.isDummyInsideCone(
                cast.origin,
                cast.direction,
                def.range,
                def.coneAngleRad,
              );
        if (hit) {
          applyDisplacementEffect(
            engine,
            cast,
            def.displacementMode,
            def.displacementDistance,
            centerOverride: cast.origin,
          );
          engine.applyHitToDummy(cast, def.damage, def.ccType, def.ccDuration);
        }
      }
      return cast.activeElapsed >= def.lingerDuration;
    }

    // Caso 3: Gancho / Proyectil con cadena (Blitz Q, Amumu Q, Leona E, Nautilus Q)
    final double travelled = def.travelSpeed * cast.activeElapsed;
    cast.currentPos = cast.origin + cast.direction * travelled;
    if (!cast.hasImpacted) {
      final double dist = (engine.dummy.position - cast.currentPos).distance;
      if (dist <= def.radius + PracticeDummyState.hitboxRadius * 0.75) {
        cast.hasImpacted = true;
        applyDisplacementEffect(
          engine,
          cast,
          def.displacementMode,
          def.displacementDistance,
          centerOverride: caster?.position ?? cast.origin,
        );
        engine.applyHitToDummy(cast, def.damage, def.ccType, def.ccDuration);
        return true;
      }
    }
    return travelled >= cast.actualFlightDistance;
  }

  /// Aplica desplazamientos físicos deterministas sobre el Maniquí o el Campeón.
  static void applyDisplacementEffect(
    WomboArenaEngine engine,
    ActiveCastAbility cast,
    DisplacementMode mode,
    double distance, {
    Offset? centerOverride,
  }) {
    final ArenaPlayerSlot? caster = engine.findSlotById(cast.casterSlotId);
    final Offset anchor = centerOverride ?? caster?.position ?? cast.origin;

    switch (mode) {
      case DisplacementMode.none:
      case DisplacementMode.recoilCasterBack:
        break;

      case DisplacementMode.pullToCaster:
        // Trae al maniquí justo frente al lanzador (Blitz Q, Darius E)
        final Offset casterPos = caster?.position ?? anchor;
        final Offset fromCaster =
            engine.normalizeVec(engine.dummy.position - casterPos);
        final Offset stopFront = casterPos + fromCaster * 92.0;
        final Offset pullVec = stopFront - engine.dummy.position;
        engine.dummy.applyImpulse(pullVec * 6.8);
        break;

      case DisplacementMode.dashToTarget:
        // Lleva al campeón hasta el maniquí (Amumu Q, Leona E)
        if (caster != null) {
          final Offset toDummy =
              engine.normalizeVec(engine.dummy.position - caster.position);
          caster.position =
              engine.clampToWorld(engine.dummy.position - toDummy * 68.0);
        }
        break;

      case DisplacementMode.pullTogether:
        // Encuentro en el punto medio o frente a frente (Nautilus Q, Sett E)
        if (caster != null) {
          final Offset mid = (caster.position + engine.dummy.position) * 0.5;
          final Offset dir =
              engine.normalizeVec(engine.dummy.position - caster.position);
          if (cast.ability.travelSpeed > 0) {
            caster.position = engine.clampToWorld(mid - dir * 42.0);
            engine.dummy.applyImpulse((mid + dir * 42.0 - engine.dummy.position) * 6.5);
          } else {
            final Offset front = caster.position + dir * 96.0;
            engine.dummy.applyImpulse((front - engine.dummy.position) * 7.2);
          }
        }
        break;

      case DisplacementMode.knockback:
        // Empujón direccional (Lee Sin R, Alistar W) o radial desde explosión (Gragas R, Ziggs W)
        final double pushDist = distance > 0 ? distance : 300.0;
        Offset pushDir;
        if (cast.ability.physicsKind == AbilityPhysicsKind.zoneProjectile ||
            cast.ability.physicsKind == AbilityPhysicsKind.groundAoe) {
          final Offset radial = engine.dummy.position - anchor;
          pushDir = radial.distance > 4.0
              ? engine.normalizeVec(radial)
              : cast.direction;
        } else {
          pushDir = cast.direction;
        }
        engine.dummy.applyImpulse(pushDir * (pushDist * 6.5));
        break;

      case DisplacementMode.vortexCenter:
        // Succiona al maniquí al centro del vórtice (Orianna R, Diana R)
        final Offset toCenter = anchor - engine.dummy.position;
        engine.dummy.applyImpulse(toCenter * 6.8);
        break;

      case DisplacementMode.carryAndSlam:
        break;
    }
  }

  /// Despliega una zona interactiva que puede detonarse volviendo a pulsar la habilidad (Lux E, Gragas Q, Ziggs W).
  static void spawnDetonableZoneProp(
    WomboArenaEngine engine,
    ArenaPlayerSlot slot,
    int abilityIdx,
    WomboAbilityDef def,
    Offset targetPos,
  ) {
    ArenaPropKind kind = ArenaPropKind.luxSingularity;
    if (def.id == 'gra_q') {
      kind = ArenaPropKind.gragasBarrel;
    } else if (def.id == 'zig_w') {
      kind = ArenaPropKind.ziggsSatchel;
    }

    // Reemplazar zona previa del mismo tipo si existía
    engine.props.removeWhere(
      (p) => p.ownerSlotId == slot.slotId && p.kind == kind,
    );

    const double maxWait = 3.2;
    engine.props.add(
      ArenaProp(
        id: engine.nextPropId(def.id),
        ownerSlotId: slot.slotId,
        kind: kind,
        position: targetPos,
        radius: def.radius,
        remainingDuration: maxWait,
        storedValue: abilityIdx.toDouble(),
        color: def.primaryColor,
      ),
    );

    // Ralentización inmediata mientras Lux E está en el suelo
    if (kind == ArenaPropKind.luxSingularity) {
      final double d = (engine.dummy.position - targetPos).distance;
      if (d <= def.radius + PracticeDummyState.hitboxRadius * 0.7) {
        engine.applyDirectCcToDummy(
          CcType.slow,
          1.5,
          casterSlotId: slot.slotId,
        );
      }
    }

    // Habilita ventana de Recast (E2 / Q2 / W2) antes de poner el enfriamiento real
    slot.recastStages[abilityIdx] = 1;
    slot.recastTimers[abilityIdx] = maxWait;
    slot.pendingCooldowns[abilityIdx] = def.cooldown;
    slot.abilityCooldowns[abilityIdx] = 0.22;
  }

  /// Detona manualmente (Recast) una zona desplegada de Lux E, Gragas Q o Ziggs W.
  static bool tryDetonateDeployedZone(
    WomboArenaEngine engine,
    ArenaPlayerSlot slot,
    int abilityIdx,
    WomboAbilityDef def,
  ) {
    final int propIdx = engine.props.indexWhere(
      (p) =>
          p.ownerSlotId == slot.slotId &&
          (p.kind == ArenaPropKind.luxSingularity ||
              p.kind == ArenaPropKind.gragasBarrel ||
              p.kind == ArenaPropKind.ziggsSatchel) &&
          p.storedValue.round() == abilityIdx,
    );
    if (propIdx < 0) return false;

    final ArenaProp prop = engine.props.removeAt(propIdx);
    detonateZonePropImpact(engine, slot, def, prop);

    slot.recastStages[abilityIdx] = 0;
    slot.recastTimers[abilityIdx] = 0.0;
    slot.abilityCooldowns[abilityIdx] =
        engine.zeroCooldownMode ? 0.0 : def.cooldown;
    return true;
  }

  static void detonateZonePropImpact(
    WomboArenaEngine engine,
    ArenaPlayerSlot slot,
    WomboAbilityDef def,
    ArenaProp prop,
  ) {
    final double dist = (engine.dummy.position - prop.position).distance;
    double dmg = def.damage;
    String? bonus;

    // Barril de Gragas Q fermenta hasta +50% daño tras 1.4s
    if (prop.kind == ArenaPropKind.gragasBarrel) {
      final double ferment = (1.0 + (prop.elapsed / 1.4) * 0.50).clamp(1.0, 1.50);
      dmg = (dmg * ferment).roundToDouble();
      if (ferment >= 1.35) {
        bonus = '¡BARRIL FERMENTADO!';
      }
    }

    // Carga concentrada de Ziggs W también impulsa a Ziggs si está encima
    if (prop.kind == ArenaPropKind.ziggsSatchel) {
      final Offset ziggsDelta = slot.position - prop.position;
      if (ziggsDelta.distance <= prop.radius + 45.0) {
        final Offset jumpDir = ziggsDelta.distance > 4.0
            ? engine.normalizeVec(ziggsDelta)
            : slot.facingDir;
        slot.position = engine.clampToWorld(slot.position + jumpDir * 280.0);
      }
    }

    if (dist <= prop.radius + PracticeDummyState.hitboxRadius * 0.75) {
      final cast = ActiveCastAbility(
        casterSlotId: slot.slotId,
        casterName: slot.champion.name,
        champion: slot.champion,
        ability: def,
        origin: prop.position,
        target: prop.position,
        direction: slot.facingDir,
        actualFlightDistance: 0.0,
      )..hasImpacted = true;

      if (prop.kind == ArenaPropKind.ziggsSatchel) {
        applyDisplacementEffect(
          engine,
          cast,
          DisplacementMode.knockback,
          250.0,
          centerOverride: prop.position,
        );
      }

      engine.applyHitToDummy(
        cast,
        dmg,
        def.ccType,
        def.ccDuration,
        bonusLabel: bonus,
      );
    }

    // Pulso visual corto de explosión
    engine.activeAbilities.add(
      ActiveCastAbility(
        casterSlotId: slot.slotId,
        casterName: slot.champion.name,
        champion: slot.champion,
        ability: WomboAbilityDef(
          id: '${def.id}_boom',
          keyLabel: def.keyLabel,
          name: def.name,
          physicsKind: AbilityPhysicsKind.groundAoe,
          primaryColor: def.primaryColor,
          accentColor: Colors.white,
          cooldown: 0,
          castDuration: 0,
          range: 0,
          radius: prop.radius,
          lingerDuration: 0.25,
          damage: 0,
        ),
        origin: prop.position,
        target: prop.position,
        direction: slot.facingDir,
        actualFlightDistance: 0,
      )..hasImpacted = true,
    );
  }
}
