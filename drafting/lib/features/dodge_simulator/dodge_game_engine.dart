part of '../../screens/dodge_simulator_screen.dart';

/// Motor del juego desacoplado del árbol de Widgets (Zero-Rebuild Game Loop).
class DodgeGameEngine extends ChangeNotifier {
  DodgeDifficulty difficulty = DodgeDifficulty.easy;

  // Filtro de campeones activos (todos activos por defecto)
  final Set<SimChampion> enabledChampions = {
    SimChampion.lux,
    SimChampion.ezreal,
    SimChampion.chogath,
    SimChampion.ziggs,
    SimChampion.malphite,
  };

  // Modo Práctica Infinita (Inmortal: la vida no baja de 50 HP)
  bool immortalPracticeMode = false;

  // Sensibilidad del Joystick
  double joystickSensitivity = 1.0;

  // Conservamos el campo amplio y estético que te gustó (2800 x 1750, cámara en 2150)
  static const double worldWidth = 2800.0;
  static const double worldHeight = 1750.0;

  // Tamaño compacto del jugador (44u)
  static const double playerHitboxRadius = 44.0;
  static const double baseMoveSpeed = 344.25;

  Offset playerPos = Offset.zero;
  Offset joystickVector = Offset.zero;
  Offset lastFacingDir = const Offset(1, 0);

  double maxHp = 1000.0;
  double currentHp = 1000.0;

  // Estados alterados
  double knockupTimer = 0.0;
  double slowTimer = 0.0;
  double sprintTimer = 0.0;
  double hitFlashTimer = 0.0;

  // Cooldown del FLASH (Destello): 10.0 segundos o 5 habilidades esquivadas
  static const double flashMaxCooldown = 10.0;
  static const double sprintMaxCooldown = 7.5;
  double flashCooldown = 0.0;
  double sprintCooldown = 0.0;
  int dodgesSinceLastFlash = 0;

  int _totalSpawnedCount = 0;

  // Efecto visual de Flash
  Offset? lastFlashOrigin;
  double flashVfxTimer = 0.0;

  // Métricas de la partida actual
  double survivalTime = 0.0;
  int dodgedCount = 0;
  int hitsTaken = 0;
  int currentStreak = 0;
  int bestStreak = 0;
  final List<double> reactionTimesMs = [];

  // Récords históricos guardados en SharedPreferences por dificultad
  double recordSurvivalTime = 0.0;
  int recordDodgedCount = 0;
  int recordBestStreak = 0;
  int recordBestReactionMs = 0;
  bool achievedNewRecord = false;

  // Control del Spawner
  double spawnTimer = 0.45;
  bool isRunning = true;
  bool isPaused = false;
  bool isGameOver = false;

  final List<ActiveSkillshot> skillshots = [];
  final List<QueuedComboAttack> _comboQueue = [];
  final List<FloatingCombatText> floatingTexts = [];
  final math.Random _rng = math.Random();

  Offset _prevJoystickDir = Offset.zero;

  /// Notificador separado para la UI del HUD (~10 Hz y eventos discretos),
  /// evitando reconstruir widgets 60 veces por segundo mientras el Canvas corre fluido.
  final ValueNotifier<int> hudNotifier = ValueNotifier<int>(0);
  double _hudSyncAccum = 0.0;

  void _notifyHud() {
    hudNotifier.value++;
  }

  @override
  void dispose() {
    hudNotifier.dispose();
    super.dispose();
  }

  /// Intervalo entre apariciones de ataques (emocionante y constante):
  double get spawnInterval {
    switch (difficulty) {
      case DodgeDifficulty.easy:
        return 1.85; // Cada 1.85s un ataque preciso buscando al jugador
      case DodgeDifficulty.medium:
        return 1.35; // Más rápido + Combos Dobles
      case DodgeDifficulty.hard:
        return 0.95; // Intenso + Crossfire
    }
  }

  /// Multiplicador de velocidad de proyectiles (rápidos y peligrosos si no reaccionas)
  double get projectileSpeedMultiplier {
    switch (difficulty) {
      case DodgeDifficulty.easy:
        return 1.02;
      case DodgeDifficulty.medium:
        return 1.15;
      case DodgeDifficulty.hard:
        return 1.28;
    }
  }

  int get averageReactionMs {
    if (reactionTimesMs.isEmpty) return 0;
    final sum = reactionTimesMs.fold<double>(0.0, (a, b) => a + b);
    return (sum / reactionTimesMs.length).round();
  }

  String get _diffKey => difficulty.name;

  Future<void> loadRecords() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      recordSurvivalTime = prefs.getDouble(StorageKeys.dodgeBestTime(_diffKey)) ?? 0.0;
      recordDodgedCount = prefs.getInt(StorageKeys.dodgeBestDodges(_diffKey)) ?? 0;
      recordBestStreak = prefs.getInt(StorageKeys.dodgeBestStreak(_diffKey)) ?? 0;
      recordBestReactionMs = prefs.getInt(StorageKeys.dodgeBestMs(_diffKey)) ?? 0;
      _notifyHud();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveRecordsIfNeeded() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      bool isNew = false;

      if (survivalTime > recordSurvivalTime) {
        recordSurvivalTime = survivalTime;
        await prefs.setDouble(StorageKeys.dodgeBestTime(_diffKey), recordSurvivalTime);
        isNew = true;
      }
      if (dodgedCount > recordDodgedCount) {
        recordDodgedCount = dodgedCount;
        await prefs.setInt(StorageKeys.dodgeBestDodges(_diffKey), recordDodgedCount);
        isNew = true;
      }
      if (bestStreak > recordBestStreak) {
        recordBestStreak = bestStreak;
        await prefs.setInt(StorageKeys.dodgeBestStreak(_diffKey), recordBestStreak);
      }
      final int avgMs = averageReactionMs;
      if (avgMs > 0 && (recordBestReactionMs == 0 || avgMs < recordBestReactionMs)) {
        recordBestReactionMs = avgMs;
        await prefs.setInt(StorageKeys.dodgeBestMs(_diffKey), recordBestReactionMs);
      }
      if (isNew) {
        achievedNewRecord = true;
        _notifyHud();
        notifyListeners();
      }
    } catch (_) {}
  }

  void togglePause() {
    if (isGameOver) return;
    isPaused = !isPaused;
    _notifyHud();
    notifyListeners();
  }

  void toggleChampionFilter(SimChampion champ) {
    if (enabledChampions.contains(champ)) {
      if (enabledChampions.length > 1) {
        enabledChampions.remove(champ);
      }
    } else {
      enabledChampions.add(champ);
    }
    _notifyHud();
    notifyListeners();
  }

  void resetGame({DodgeDifficulty? newDifficulty}) {
    if (newDifficulty != null) {
      difficulty = newDifficulty;
      loadRecords();
    }
    playerPos = Offset.zero;
    joystickVector = Offset.zero;
    lastFacingDir = const Offset(1, 0);
    currentHp = maxHp;
    knockupTimer = 0.0;
    slowTimer = 0.0;
    sprintTimer = 0.0;
    hitFlashTimer = 0.0;
    flashCooldown = 0.0;
    sprintCooldown = 0.0;
    dodgesSinceLastFlash = 0;
    _totalSpawnedCount = 0;
    lastFlashOrigin = null;
    flashVfxTimer = 0.0;

    survivalTime = 0.0;
    dodgedCount = 0;
    hitsTaken = 0;
    currentStreak = 0;
    bestStreak = 0;
    achievedNewRecord = false;
    reactionTimesMs.clear();

    skillshots.clear();
    _comboQueue.clear();
    floatingTexts.clear();
    spawnTimer = 0.45;
    _hudSyncAccum = 0.0;
    isGameOver = false;
    isPaused = false;
    isRunning = true;
    _notifyHud();
    notifyListeners();
  }

  void setJoystick(Offset deltaNormalized) {
    final Offset scaled = Offset(
      (deltaNormalized.dx * joystickSensitivity).clamp(-1.0, 1.0),
      (deltaNormalized.dy * joystickSensitivity).clamp(-1.0, 1.0),
    );
    final double mag = scaled.distance;

    // Velocidad 100% constante: superada una pequeña zona muerta (0.12),
    // siempre normalizamos el vector a magnitud 1.0 para que el personaje nunca
    // pierda velocidad al girar o cambiar de dirección cerca de un bot.
    if (mag > 0.12) {
      final Offset dir = scaled / mag;
      final double dot = dir.dx * _prevJoystickDir.dx + dir.dy * _prevJoystickDir.dy;
      if (_prevJoystickDir == Offset.zero || dot < 0.7) {
        for (final s in skillshots) {
          if (!s.isApproaching &&
              s.playerReactionMs == null &&
              s.activeAbilityElapsed > 0.04 &&
              s.activeAbilityElapsed < 0.95) {
            s.playerReactionMs = s.activeAbilityElapsed * 1000.0;
            reactionTimesMs.add(s.playerReactionMs!);
            if (reactionTimesMs.length > 35) {
              reactionTimesMs.removeAt(0);
            }
          }
        }
        _prevJoystickDir = dir;
      }
      lastFacingDir = dir;
      joystickVector = dir;
    } else {
      _prevJoystickDir = Offset.zero;
      joystickVector = Offset.zero;
    }
  }

  /// Hechizo Principal: FLASH (Destello) - Enfriamiento de 10 segundos o 5 habilidades esquivadas.
  bool castFlash() {
    if (isGameOver || isPaused || !isRunning || flashCooldown > 0 || knockupTimer > 0) {
      return false;
    }
    HapticFeedback.lightImpact();
    flashCooldown = flashMaxCooldown;
    dodgesSinceLastFlash = 0;
    lastFlashOrigin = playerPos;
    flashVfxTimer = 0.45;

    final Offset dir = joystickVector.distance > 0.15
        ? (joystickVector / joystickVector.distance)
        : lastFacingDir;

    const double flashDistance = 350.0;
    final Offset next = playerPos + dir * flashDistance;
    playerPos = Offset(
      next.dx.clamp(-worldWidth / 2 + 80, worldWidth / 2 - 80),
      next.dy.clamp(-worldHeight / 2 + 80, worldHeight / 2 - 80),
    );

    for (final s in skillshots) {
      if (!s.isApproaching && s.playerReactionMs == null && s.activeAbilityElapsed > 0.03) {
        s.playerReactionMs = s.activeAbilityElapsed * 1000.0;
        reactionTimesMs.add(s.playerReactionMs!);
      }
    }

    floatingTexts.add(
      FloatingCombatText(
        text: '¡FLASH!',
        position: playerPos + const Offset(0, -65),
        color: AppColors.hextechYellowLight,
      ),
    );
    _notifyHud();
    notifyListeners();
    return true;
  }

  /// Hechizo 2: Sprint (+35% Velocidad por 3s)
  bool castSprint() {
    if (isGameOver || isPaused || !isRunning || sprintCooldown > 0) {
      return false;
    }
    HapticFeedback.selectionClick();
    sprintCooldown = sprintMaxCooldown;
    sprintTimer = 3.0;
    floatingTexts.add(
      FloatingCombatText(
        text: '+35% VELOCIDAD',
        position: playerPos + const Offset(0, -65),
        color: AppColors.accent,
      ),
    );
    _notifyHud();
    notifyListeners();
    return true;
  }

  void update(double dt) {
    if (!isRunning || isPaused || isGameOver) return;

    final double safeDt = dt.clamp(0.0, 0.05);
    survivalTime += safeDt;

    // 1. Actualizar temporizadores de estado y cooldowns
    if (knockupTimer > 0) knockupTimer = math.max(0.0, knockupTimer - safeDt);
    slowTimer = 0.0;
    if (sprintTimer > 0) sprintTimer = math.max(0.0, sprintTimer - safeDt);
    if (hitFlashTimer > 0) hitFlashTimer = math.max(0.0, hitFlashTimer - safeDt);
    if (flashVfxTimer > 0) flashVfxTimer = math.max(0.0, flashVfxTimer - safeDt);
    if (flashCooldown > 0) flashCooldown = math.max(0.0, flashCooldown - safeDt);
    if (sprintCooldown > 0) sprintCooldown = math.max(0.0, sprintCooldown - safeDt);

    // 2. Movimiento del jugador a velocidad base constante (sin ralentizaciones ocultas cerca de bots)
    double currentMoveSpeed = baseMoveSpeed;
    if (sprintTimer > 0) currentMoveSpeed *= 1.35;

    if (knockupTimer <= 0 && joystickVector != Offset.zero) {
      final Offset velocity = joystickVector * currentMoveSpeed;
      final Offset nextPos = playerPos + velocity * safeDt;
      playerPos = Offset(
        nextPos.dx.clamp(-worldWidth / 2 + 70, worldWidth / 2 - 70),
        nextPos.dy.clamp(-worldHeight / 2 + 70, worldHeight / 2 - 70),
      );
    }

    // 3. Cola de ataques secundarios en combo (para Medio y Difícil)
    for (int i = _comboQueue.length - 1; i >= 0; i--) {
      final q = _comboQueue[i];
      q.delayRemaining -= safeDt;
      if (q.delayRemaining <= 0) {
        _spawnSingleAttack(
          currentMoveSpeed,
          forcedType: q.forcedType,
          angleOffsetRad: q.angleOffsetRad,
        );
        _comboQueue.removeAt(i);
      }
    }

    // 4. Spawner principal de campeones enemigos
    spawnTimer -= safeDt;
    if (spawnTimer <= 0) {
      spawnTimer = spawnInterval;
      _triggerAttackWave(currentMoveSpeed);
    }

    // 5. Actualizar cada habilidad activa
    for (int i = skillshots.length - 1; i >= 0; i--) {
      final s = skillshots[i];
      s.elapsed += safeDt;

      // FASE 1: PERSECUCIÓN ACTIVA
      // Mientras el campeón se acerca, NO se queda atrás donde estabas antes:
      // se mueve activamente persiguiendo tu posición actual (`playerPos`) hasta ponerse a rango (`engageDistance`).
      if (s.isApproaching) {
        _updateActiveChase(s, safeDt);
        continue;
      }

      // Al terminar el acercamiento, el campeón ya está encima/cerca de ti y dispara de inmediato
      // calculando hacia dónde te estás moviendo (con límite fijo `maxCastRange`).
      if (!s.hasLockedAim) {
        s.hasLockedAim = true;
        _lockPrecisionAimWithFixedMaxRange(s, currentMoveSpeed);
      }

      final bool shouldRemove = _updateAndCheckActiveSkillshot(s, safeDt);
      if (shouldRemove) {
        if (!s.hasDealtDamage && !s.countedAsDodged) {
          s.countedAsDodged = true;
          dodgedCount++;
          currentStreak++;
          if (currentStreak > bestStreak) bestStreak = currentStreak;

          if (flashCooldown > 0) {
            dodgesSinceLastFlash++;
            if (dodgesSinceLastFlash >= 5) {
              flashCooldown = 0.0;
              dodgesSinceLastFlash = 0;
              floatingTexts.add(
                FloatingCombatText(
                  text: '¡FLASH LISTO!',
                  position: playerPos + const Offset(0, -90),
                  color: AppColors.hextechYellow,
                ),
              );
            }
          }

          floatingTexts.add(
            FloatingCombatText(
              text: currentStreak > 2 ? '¡ESQUIVADO x$currentStreak!' : '¡ESQUIVADO!',
              position: playerPos + const Offset(0, -60),
              color: AppColors.hextechEmerald,
            ),
          );
          _notifyHud();
        }
        skillshots.removeAt(i);
      }
    }

    // 6. Actualizar textos flotantes
    for (int i = floatingTexts.length - 1; i >= 0; i--) {
      final ft = floatingTexts[i];
      ft.elapsed += safeDt;
      ft.position = ft.position.translate(0, -45 * safeDt);
      if (ft.elapsed >= ft.duration) {
        floatingTexts.removeAt(i);
      }
    }

    // 7. Regeneración moderada de vida
    if (currentHp < maxHp && currentHp > 0) {
      final double regenPerSec = difficulty == DodgeDifficulty.easy
          ? 8.0
          : (difficulty == DodgeDifficulty.medium ? 4.5 : 2.0);
      currentHp = math.min(maxHp, currentHp + regenPerSec * safeDt);
    }

    // Sincronizar el HUD a ~10 Hz (el tiempo y cooldowns se muestran con 1 decimal)
    _hudSyncAccum += safeDt;
    if (_hudSyncAccum >= 0.1) {
      _hudSyncAccum = 0.0;
      _notifyHud();
    }

    notifyListeners();
  }

  /// Hace que el campeón enemigo (ej. Malphite o Cho'Gath) o el Pin de Ubicación
  /// persiga activamente al jugador durante la fase de acercamiento para que nunca dispare lejos.
  void _updateActiveChase(ActiveSkillshot s, double dt) {
    final Offset toPlayer = playerPos - s.casterPos;
    final double dist = toPlayer.distance;
    if (dist <= 0.001) return;

    final Offset dirToPlayer = toPlayer / dist;

    if (dist > s.engageDistance) {
      // El campeón corre hacia el jugador más rápido que la velocidad base del jugador
      // para recortarle distancia y ponerse en rango real de ataque.
      final double step = math.min(dist - s.engageDistance, s.chaseSpeed * dt);
      s.casterPos = _clampToWorld(s.casterPos + dirToPlayer * step);
    } else if (!s.walksInDuringApproach && dist < s.engageDistance * 0.75) {
      // Si es un campeón de rango lejano (Ziggs/Lux R), mantiene su distancia táctica
      final double stepBack = (s.engageDistance * 0.75 - dist).clamp(0.0, s.chaseSpeed * dt);
      s.casterPos = _clampToWorld(s.casterPos - dirToPlayer * stepBack);
    }

    s.origin = s.casterPos;
    s.currentPos = s.casterPos;
    s.direction = _normalize(playerPos - s.casterPos);
  }

  List<SkillshotType> _getNonMalphitePool() {
    final List<SkillshotType> pool = [];
    if (enabledChampions.contains(SimChampion.lux)) {
      pool.addAll([SkillshotType.luxQ, SkillshotType.luxE, SkillshotType.luxR]);
    }
    if (enabledChampions.contains(SimChampion.ezreal)) {
      pool.addAll([SkillshotType.ezrealQ, SkillshotType.ezrealR]);
    }
    if (enabledChampions.contains(SimChampion.chogath)) {
      pool.add(SkillshotType.chogathQ);
    }
    if (enabledChampions.contains(SimChampion.ziggs)) {
      pool.add(SkillshotType.ziggsR);
    }
    if (pool.isEmpty) {
      pool.add(SkillshotType.malphiteR);
    }
    return pool;
  }

  void _triggerAttackWave(double playerSpeed) {
    _spawnSingleAttack(playerSpeed);

    // En Medio y Difícil, probabilidad de lanzar un segundo campeón en combo
    if (difficulty == DodgeDifficulty.easy) return;

    final double comboChance =
        difficulty == DodgeDifficulty.medium ? 0.35 : 0.55;
    if (_rng.nextDouble() < comboChance) {
      _comboQueue.add(
        QueuedComboAttack(
          delayRemaining: difficulty == DodgeDifficulty.medium ? 0.30 : 0.18,
          angleOffsetRad: math.pi / 2.2, // Ataque cruzado a ~80°
        ),
      );
    }
  }

  /// Spawnea un campeón que persigue al jugador y se lanza rápido sin perder tiempo.
  void _spawnSingleAttack(
    double playerSpeed, {
    SkillshotType? forcedType,
    double angleOffsetRad = 0.0,
  }) {
    _totalSpawnedCount++;

    SkillshotType chosen;
    if (forcedType != null) {
      chosen = forcedType;
    } else if (enabledChampions.contains(SimChampion.malphite) &&
        (_totalSpawnedCount % 5 == 0 ||
            _getNonMalphitePool().first == SkillshotType.malphiteR)) {
      chosen = SkillshotType.malphiteR;
    } else {
      final pool = _getNonMalphitePool();
      chosen = pool[_rng.nextInt(pool.length)];
    }

    // Si el jugador se está moviendo, hacemos que los campeones aparezcan preferentemente
    // por delante o en diagonal a su camino (para cortarle el paso y obligarlo a esquivar).
    double baseAngle;
    if (joystickVector.distance > 0.15) {
      final double moveAngle = math.atan2(joystickVector.dy, joystickVector.dx);
      baseAngle = moveAngle + (_rng.nextDouble() - 0.5) * 2.2;
    } else {
      baseAngle = _rng.nextDouble() * 2 * math.pi;
    }
    final double angle = baseAngle + angleOffsetRad;
    final Offset dirFromPlayer = Offset(math.cos(angle), math.sin(angle));

    skillshots.add(
      SkillshotFactory.create(
        type: chosen,
        playerPos: playerPos,
        dirFromPlayer: dirFromPlayer,
        difficulty: difficulty,
        speedMult: projectileSpeedMultiplier,
        clampToWorld: _clampToWorld,
        normalize: _normalize,
      ),
    );
  }

  /// Calcula la puntería con predicción inteligente (*Smart Lead Intercept*) en el instante
  /// en que el campeón termina de acercarse, manteniendo el límite de alcance fijo (`maxCastRange`).
  void _lockPrecisionAimWithFixedMaxRange(ActiveSkillshot s, double playerSpeed) {
    final Offset playerVel =
        joystickVector.distance > 0.05 ? joystickVector * playerSpeed : Offset.zero;
    final double currentDist = (playerPos - s.casterPos).distance;

    // Tiempo estimado en el que el golpe llegará a la posición del jugador
    double estimatedArrivalTime;
    if (s.travelSpeed > 0) {
      estimatedArrivalTime = s.castDuration + (currentDist / s.travelSpeed);
    } else {
      estimatedArrivalTime = s.castDuration;
    }

    // Factor de precisión: entre 0.45 y 0.95 del movimiento futuro del jugador,
    // de modo que si el jugador sigue caminando en línea recta o se queda quieto, ¡LE PEGA!
    // Tiene que reaccionar cambiando de dirección o usando Flash.
    final double minLead = difficulty == DodgeDifficulty.easy ? 0.35 : 0.55;
    final double maxLead = difficulty == DodgeDifficulty.easy
        ? 0.82
        : (difficulty == DodgeDifficulty.medium ? 0.96 : 1.05);
    final double leadFactor = minLead + _rng.nextDouble() * (maxLead - minLead);

    final Offset predictedPos = _clampToWorld(
      playerPos + playerVel * (estimatedArrivalTime * leadFactor),
    );

    final Offset vecToAim = predictedPos - s.casterPos;
    final double distToAim = vecToAim.distance;
    final Offset dir = _normalize(vecToAim);

    // Límite estricto del alcance máximo fijo (`maxCastRange`) desde donde el campeón se detuvo (`casterPos`)
    final double clampedDist = math.min(distToAim, s.maxCastRange);
    final Offset clampedTarget = _clampToWorld(s.casterPos + dir * clampedDist);

    s.origin = s.casterPos;
    s.currentPos = s.casterPos;
    s.direction = dir;
    s.lockAimTarget(clampedTarget, dir);
  }

  /// Actualiza polimórficamente la habilidad una vez que ya terminó la Fase 1 (acercamiento)
  bool _updateAndCheckActiveSkillshot(ActiveSkillshot s, double dt) {
    return s.updateAndCheckCollision(
      playerPos: playerPos,
      playerHitboxRadius: playerHitboxRadius,
      onApplyDamage: _applyDamageToPlayer,
      // Velocidad constante: no aplicamos ralentizaciones silenciosas cerca de bots o zonas
      onApplySlow: (_) {},
      distancePointToSegment: _distancePointToSegment,
    );
  }

  void _applyDamageToPlayer(ActiveSkillshot s, double dmg) {
    if (s.hasDealtDamage) return;
    s.hasDealtDamage = true;
    hitsTaken++;
    currentStreak = 0;

    if (immortalPracticeMode) {
      currentHp = math.max(50.0, currentHp - dmg);
    } else {
      currentHp = math.max(0.0, currentHp - dmg);
    }

    hitFlashTimer = 0.28;
    HapticFeedback.heavyImpact();

    if (s.appliesKnockup) {
      knockupTimer = 0.38;
    }

    floatingTexts.add(
      FloatingCombatText(
        text: '-${dmg.round()} (${s.championName} ${s.abilityKey})',
        position: playerPos + const Offset(0, -65),
        color: AppColors.hextechCrimson,
      ),
    );

    if (currentHp <= 0 && !immortalPracticeMode) {
      isGameOver = true;
      isRunning = false;
      _saveRecordsIfNeeded();
    }
    _notifyHud();
  }

  Offset _clampToWorld(Offset p) {
    return Offset(
      p.dx.clamp(-worldWidth / 2 + 120, worldWidth / 2 - 120),
      p.dy.clamp(-worldHeight / 2 + 120, worldHeight / 2 - 120),
    );
  }

  Offset _normalize(Offset v) {
    final double d = v.distance;
    if (d < 0.0001) return const Offset(1, 0);
    return v / d;
  }

  double _distancePointToSegment(Offset p, Offset a, Offset b) {
    final Offset ab = b - a;
    final double lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lenSq == 0) return (p - a).distance;
    final double t =
        (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lenSq).clamp(0.0, 1.0);
    final Offset projection = Offset(a.dx + t * ab.dx, a.dy + t * ab.dy);
    return (p - projection).distance;
  }
}

/// Pantalla del Simulador de Esquivo de Habilidades (Wild Rift Reflex Trainer).
