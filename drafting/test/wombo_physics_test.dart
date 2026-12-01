import 'package:flutter_test/flutter_test.dart';

import 'package:drafting/features/simulator/data/wombo_champion_catalog.dart';
import 'package:drafting/features/simulator/engine/wombo_arena_engine.dart';
import 'package:drafting/features/simulator/models/wombo_models.dart';

void _simulate(WomboArenaEngine engine, double totalSeconds, {double step = 0.02}) {
  double acc = 0.0;
  while (acc < totalSeconds) {
    engine.update(step);
    acc += step;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Wombo Arena v2 — Físicas Compartidas y Kits Únicos de Wild Rift', () {
    test('Catálogo completo de 52 campeones válido y sin duplicados', () {
      expect(WomboChampionCatalog.champions.length, 52);
      final ids = <String>{};
      for (final c in WomboChampionCatalog.champions) {
        expect(ids.add(c.id), isTrue, reason: 'ID duplicado: ${c.id}');
        expect(c.abilities.length, 4, reason: '${c.name} debe tener Q, W, E, R');
      }
    });

    test('Garen Q y Sett Q reutilizan empoweredAutoBuff con distinto desenlace', () {
      final garen = WomboChampionCatalog.byId('garen');
      final sett = WomboChampionCatalog.byId('sett');

      expect(garen.q.physicsKind, AbilityPhysicsKind.empoweredAutoBuff);
      expect(sett.q.physicsKind, AbilityPhysicsKind.empoweredAutoBuff);

      final engine = WomboArenaEngine(initialSquad: [garen, sett]);

      // 1. Garen: acerca al maniquí, activa Q -> +35% velocidad + 1 carga -> Básico aplica SILENCIO
      engine.slots[0].position = const Offset(-130, 0);
      expect(engine.castAbility(abilityIndex: 0, slotIndex: 0), isTrue);
      expect(engine.slots[0].moveSpeedBonus, closeTo(0.35, 0.01));
      expect(engine.slots[0].empoweredAutoCharges, 1);

      expect(engine.castBasicAttack(slotIndex: 0), isTrue);
      _simulate(engine, 0.15);
      expect(engine.slots[0].empoweredAutoCharges, 0);
      expect(engine.dummy.silenceRemaining, greaterThan(1.0));

      // 2. Sett: reinicia, activa Q -> velocidad hacia maniquí + 2 cargas rápidas sin silencio
      engine.resetDummyAndStats();
      engine.slots[1].position = const Offset(-130, 0);
      expect(engine.castAbility(abilityIndex: 0, slotIndex: 1), isTrue);
      expect(engine.slots[1].moveSpeedTowardDummyOnly, isTrue);
      expect(engine.slots[1].empoweredAutoCharges, 2);

      expect(engine.castBasicAttack(slotIndex: 1), isTrue);
      expect(engine.slots[1].empoweredAutoCharges, 1);
      _simulate(engine, 0.40);
      expect(engine.castBasicAttack(slotIndex: 1), isTrue);
      _simulate(engine, 0.15);
      expect(engine.slots[1].empoweredAutoCharges, 0);
      expect(engine.dummy.silenceRemaining, 0.0);
      expect(engine.dummy.comboHitCount, 2);
    });

    test('Kit Único de Ornn: Q crea Pilar, W aplica Quebradizo, E choca y levanta, R1->R2 cabecea', () {
      final ornn = WomboChampionCatalog.byId('ornn');
      final engine = WomboArenaEngine(initialSquad: [ornn]);
      engine.slots[0].position = const Offset(-260, 0);

      // Q: Fisura que levanta Pilar Volcánico detrás del maniquí
      expect(engine.castAbility(abilityIndex: 0), isTrue);
      _simulate(engine, 0.45);
      expect(
        engine.props.any((p) => p.kind == ArenaPropKind.ornnPillar),
        isTrue,
      );

      // W: Avanza imparable y aplica Quebradizo (Brittle)
      engine.slots[0].position = const Offset(-210, 0);
      expect(engine.castAbility(abilityIndex: 1), isTrue);
      _simulate(engine, 0.85);
      expect(engine.dummy.isBrittle, isTrue);

      // E: Carga contra el Pilar -> destruye el pilar, detona Quebradizo (+30% CC) y aplica Knockup
      expect(engine.castAbility(abilityIndex: 2), isTrue);
      _simulate(engine, 0.45);
      expect(
        engine.props.any((p) => p.kind == ArenaPropKind.ornnPillar),
        isFalse,
      );
      expect(engine.dummy.activeCcType, CcType.knockup);
      expect(engine.dummy.activeCcRemaining, greaterThan(1.1));

      // R1 -> R2: Invoca Carnero y lo redirige de cabezazo al acercarse a Ornn
      engine.resetDummyAndStats();
      engine.slots[0].position = const Offset(-260, 0);
      expect(engine.castAbility(abilityIndex: 3), isTrue); // R1
      expect(engine.slots[0].recastStages[3], 1);
      expect(engine.props.any((p) => p.kind == ArenaPropKind.ornnRam), isTrue);

      // Avanzar hasta que el Carnero pase por el maniquí y llegue cerca de Ornn
      _simulate(engine, 0.95);
      expect(engine.dummy.isBrittle, isTrue);

      // R2: Cabezazo
      expect(engine.castAbility(abilityIndex: 3), isTrue);
      _simulate(engine, 0.45);
      expect(engine.dummy.activeCcType, CcType.knockup);
    });

    test('Yasuo Q1->Q2->Q3 y Último Aliento (R) exigiendo Derribo Aéreo aliado', () {
      final yasuo = WomboChampionCatalog.byId('yasuo');
      final malphite = WomboChampionCatalog.byId('malphite');
      final engine = WomboArenaEngine(initialSquad: [yasuo, malphite]);
      engine.toggleZeroCooldown();
      engine.slots[0].position = const Offset(-160, 0);

      // Sin Knockup activo, Yasuo R NO se activa
      expect(engine.castAbility(abilityIndex: 3, slotIndex: 0), isFalse);

      // Malphite lanza R -> pone al maniquí en Derribo Aéreo -> Yasuo R ahora SÍ conecta
      expect(engine.castAbility(abilityIndex: 3, slotIndex: 1), isTrue);
      _simulate(engine, 0.35);
      expect(engine.dummy.activeCcType, CcType.knockup);
      expect(engine.castAbility(abilityIndex: 3, slotIndex: 0), isTrue);
      expect(engine.dummy.totalDamage, greaterThan(650));
    });

    test('Orianna Bola persistente + Xayah Plumas (E Root) + Alistar Combo W+Q + Braum 4 Golpes', () {
      final orianna = WomboChampionCatalog.byId('orianna');
      final xayah = WomboChampionCatalog.byId('xayah');
      final alistar = WomboChampionCatalog.byId('alistar');
      final braum = WomboChampionCatalog.byId('braum');
      final engine = WomboArenaEngine(
        initialSquad: [orianna, xayah, alistar, braum],
      );

      // 1. Orianna empieza con su Bola persistente; Q la posiciona sobre el maniquí y R lo succiona
      expect(
        engine.props.any((p) => p.kind == ArenaPropKind.oriannaBall),
        isTrue,
      );
      expect(engine.castAbility(abilityIndex: 0, slotIndex: 0), isTrue);
      expect(engine.castAbility(abilityIndex: 3, slotIndex: 0), isTrue);
      _simulate(engine, 0.55);
      expect(engine.dummy.activeCcType, CcType.knockup);

      // 2. Xayah: Q (2 plumas) + AA (1 pluma) = 3 plumas -> E inmoviliza (Root)
      engine.resetDummyAndStats();
      engine.slots[1].position = const Offset(-320, 0);
      expect(engine.castAbility(abilityIndex: 0, slotIndex: 1), isTrue);
      expect(engine.castBasicAttack(slotIndex: 1), isTrue);
      _simulate(engine, 0.30);
      expect(
        engine.props.where((p) => p.kind == ArenaPropKind.xayahFeather).length,
        greaterThanOrEqualTo(3),
      );
      expect(engine.castAbility(abilityIndex: 2, slotIndex: 1), isTrue);
      expect(engine.dummy.activeCcType, CcType.root);

      // 3. Alistar: W seguido inmediatamente por Q en vuelo hace Pulverizar sin empujar lejos
      engine.resetDummyAndStats();
      engine.slots[2].position = const Offset(-380, 0);
      expect(engine.castAbility(abilityIndex: 1, slotIndex: 2), isTrue); // W
      _simulate(engine, 0.06);
      expect(engine.castAbility(abilityIndex: 0, slotIndex: 2), isTrue); // Q en vuelo
      _simulate(engine, 0.35);
      expect(engine.dummy.activeCcType, CcType.knockup);
      expect(engine.dummy.position.distance, lessThan(80.0));

      // 4. Braum: Q aplica marca 1/4, y 3 ataques básicos de aliados completan 4/4 para Aturdir
      engine.resetDummyAndStats();
      engine.slots[3].position = const Offset(-300, 0);
      engine.slots[0].position = const Offset(-300, 80);
      engine.slots[1].position = const Offset(-300, -80);
      engine.slots[2].position = const Offset(-130, 0);
      expect(engine.castAbility(abilityIndex: 0, slotIndex: 3), isTrue); // Braum Q -> 1/4
      _simulate(engine, 0.35);
      expect(engine.dummy.braumStacks, 1);
      expect(engine.castBasicAttack(slotIndex: 0), isTrue);
      expect(engine.castBasicAttack(slotIndex: 1), isTrue);
      expect(engine.castBasicAttack(slotIndex: 2), isTrue);
      _simulate(engine, 0.35);
      expect(engine.dummy.activeCcType, CcType.stun);
    });
  });
}
