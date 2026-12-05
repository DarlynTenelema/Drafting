import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:drafting/features/simulator/data/wombo_champion_catalog.dart';
import 'package:drafting/features/simulator/screens/champion_select_screen.dart';
import 'package:drafting/features/simulator/screens/simulator_hub_screen.dart';
import 'package:drafting/features/simulator/screens/wombo_arena_screen.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('SimulatorHubScreen renders without error on 360x780', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      const MaterialApp(
        home: SimulatorHubScreen(userName: 'Tester'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Crear Sala y Elegir Campeón'), findsOneWidget);
  });

  testWidgets('ChampionSelectScreen (online room) renders without error on 360x780', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      const MaterialApp(
        home: ChampionSelectScreen(userName: 'Tester', roomCode: 'WR4829'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Confirmar Campeón y Entrar a la Sala'), findsOneWidget);
  });

  testWidgets('ChampionSelectScreen (local 5-pick) renders without error on 360x780', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      const MaterialApp(
        home: ChampionSelectScreen(userName: 'Tester'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Confirmar Equipo'), findsOneWidget);
  });

  testWidgets('WomboArenaScreen (local squad) renders without error on 800x360', (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final squad = [
      WomboChampionCatalog.byId('malphite'),
      WomboChampionCatalog.byId('amumu'),
      WomboChampionCatalog.byId('yasuo'),
      WomboChampionCatalog.byId('orianna'),
      WomboChampionCatalog.byId('missfortune'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: WomboArenaScreen(
          userName: 'Tester',
          initialSquad: squad,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(WomboArenaScreen), findsOneWidget);
  });
}
