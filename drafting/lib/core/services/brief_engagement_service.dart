import 'dart:async';
import 'package:flutter/foundation.dart';
import 'native_service.dart';

/// Tipo de reto de Brief para generar tendencia (jugadas in-game o vida real de jugador).
enum BriefChallengeCategory {
  gameplay,
  lifestyle,
  community,
}

/// Reto variable diario/semanal de Brief.
class BriefChallenge {
  final String id;
  final int weekNumber; // 1..4 (rota cada semana del mes)
  final int dayOfWeek; // 1 (Lunes) .. 7 (Domingo)
  final String emoji;
  final String title;
  final String subtitle;
  final String hashtag;
  final String suggestedTitle;
  final BriefChallengeCategory category;

  const BriefChallenge({
    required this.id,
    required this.weekNumber,
    required this.dayOfWeek,
    required this.emoji,
    required this.title,
    required this.subtitle,
    required this.hashtag,
    required this.suggestedTitle,
    required this.category,
  });

  bool get prefersCamera => category == BriefChallengeCategory.lifestyle;
}

/// Tipo de notificación de engagement para Brief.
enum BriefNotificationKind {
  /// Notificación fija que se repite todos los meses (monetización, tráfico a redes, viralidad).
  monthlyRecurring,

  /// Notificación variable según el reto de la semana/día para generar tendencia.
  weeklyChallenge,
}

/// Modelo de notificación de Brief (usado tanto por el modo mock cada 10s como por deep-links).
class BriefNotificationItem {
  final String id;
  final BriefNotificationKind kind;
  final String badge;
  final String title;
  final String body;
  final BriefChallenge? challenge;
  final DateTime dispatchedAt;

  const BriefNotificationItem({
    required this.id,
    required this.kind,
    required this.badge,
    required this.title,
    required this.body,
    this.challenge,
    required this.dispatchedAt,
  });
}

/// Motor de retos diarios/semanales y notificaciones psicológicas de Brief.
///
/// Incluye:
/// 1. Retos variables por semana (4 semanas × 7 días = 28 retos distintos) para generar tendencia.
/// 2. Notificaciones recurrentes mensuales (viralidad, tráfico a redes, $1.00 USD por cada 1,000 vistas).
/// 3. Modo de pruebas MOCK que dispara una notificación real + banner in-app cada 10 segundos.
class BriefEngagementService {
  BriefEngagementService._();
  static final BriefEngagementService instance = BriefEngagementService._();

  /// Flag de pruebas MOCK: cuando es `true`, dispara una notificación cada 10 segundos
  /// alternando entre retos semanales y notificaciones recurrentes mensuales.
  /// Cambiar a `false` antes de compilar para producción.
  static const bool enableMockNotificationsEvery10s = true;
  static const Duration mockInterval = Duration(seconds: 10);

  final StreamController<BriefNotificationItem> _notifStreamCtrl =
      StreamController<BriefNotificationItem>.broadcast();

  Stream<BriefNotificationItem> get onNotification => _notifStreamCtrl.stream;

  Timer? _mockTimer;
  int _mockCursor = 0;
  bool _isMockRunning = false;

  bool get isMockRunning => _isMockRunning;

  // ============================================================================
  // 1. NOTIFICACIONES RECURRENTES MENSUALES (SE REPITEN TODOS LOS MESES)
  // ============================================================================
  static const List<Map<String, String>> monthlyRecurringTemplates = [
    {
      'id': 'monthly_first_video',
      'badge': 'MENSUAL · INICIO',
      'title': '🚀 Sube tu primer video en Drafting',
      'body': 'Comparte una jugada corta o un momento de tu día en Brief y empieza a hacerte notar.',
    },
    {
      'id': 'monthly_grow_socials',
      'badge': 'MENSUAL · REDES',
      'title': '📣 Haz que más gente te conozca',
      'body': 'Vincula tu TikTok, Twitch o YouTube: ponemos un botón directo a tu canal en cada Brief.',
    },
    {
      'id': 'monthly_cpm_payout',
      'badge': 'MENSUAL · INGRESOS',
      'title': '💰 Gana \$1.00 USD por cada 1,000 visualizaciones en Brief',
      'body': 'Tus jugadas cortas pueden hacerse virales y generar dinero real dentro de Drafting.',
    },
    {
      'id': 'monthly_go_viral',
      'badge': 'MENSUAL · VIRALIDAD',
      'title': '🔥 ¿Tu jugada puede ser tendencia hoy?',
      'body': 'Miles de invocadores ven Brief cada semana. Sube un clip de 5 a 60s y destaca.',
    },
    {
      'id': 'monthly_audience_bridge',
      'badge': 'MENSUAL · CREADORES',
      'title': '🎯 Lleva seguidores nuevos a tus redes desde Drafting',
      'body': 'Convierte tus partidas de LoL y Wild Rift en audiencia real para tu Twitch, Kick o TikTok.',
    },
    {
      'id': 'monthly_weekly_spark',
      'badge': 'MENSUAL · COMUNIDAD',
      'title': '🏆 ¿Tienes una jugada mejor que las de hoy?',
      'body': 'Sube tu clip a Brief, hazte viral en la comunidad y gana \$1.00 USD por cada 1,000 vistas.',
    },
  ];

  // ============================================================================
  // 2. RETOS VARIABLES POR SEMANA (4 SEMANAS × 7 DÍAS = 28 RETOS PARA TENDENCIA)
  // ============================================================================
  static const List<BriefChallenge> weeklyChallengesCatalog = [
    // --- SEMANA 1 ---
    BriefChallenge(
      id: 'w1_d1_baron',
      weekNumber: 1,
      dayOfWeek: DateTime.monday,
      emoji: '🐉',
      title: 'La mejor robada de Barón que has tenido',
      subtitle: 'Sube ese smite imposible o robo a ciegas que dio vuelta la partida.',
      hashtag: 'robodebaron',
      suggestedTitle: 'Así me robé el Barón 🔥',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w1_d2_comeback',
      weekNumber: 1,
      dayOfWeek: DateTime.tuesday,
      emoji: '🔄',
      title: '¿Remontada épica?',
      subtitle: 'Cuando el nexo estaba a 1 golpe y aun así ganaron. Muéstrala en Brief.',
      hashtag: 'remontada',
      suggestedTitle: 'Remontada imposible con el nexo abierto',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w1_d3_day_in_life',
      weekNumber: 1,
      dayOfWeek: DateTime.wednesday,
      emoji: '🎥',
      title: 'Un día como jugador de LoL',
      subtitle: 'Grábate 15s: tu rutina, tus partidas o cómo vives el día jugando.',
      hashtag: 'undiacomololero',
      suggestedTitle: 'Un día en mi vida como jugador de LoL',
      category: BriefChallengeCategory.lifestyle,
    ),
    BriefChallenge(
      id: 'w1_d4_outplay',
      weekNumber: 1,
      dayOfWeek: DateTime.thursday,
      emoji: '⚡',
      title: 'Tu mejor outplay 1v2 o 1v3',
      subtitle: 'Presume tus mecánicas cuando te gankearon y saliste vivo.',
      hashtag: 'outplay',
      suggestedTitle: 'Me gankearon y salió doble kill ⚡',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w1_d5_fail',
      weekNumber: 1,
      dayOfWeek: DateTime.friday,
      emoji: '💀',
      title: 'El fail más doloroso de tu semana',
      subtitle: 'Flash contra el muro o ulti al aire: los fails también se hacen virales.',
      hashtag: 'fail',
      suggestedTitle: 'No puedo creer que fallé esto 💀',
      category: BriefChallengeCategory.community,
    ),
    BriefChallenge(
      id: 'w1_d6_setup',
      weekNumber: 1,
      dayOfWeek: DateTime.saturday,
      emoji: '🖥️',
      title: '¿Dónde juegas? Muestra tu setup',
      subtitle: 'Celular en la cama, escritorio gamer o café: muestra tu rincón de ranked.',
      hashtag: 'misetup',
      suggestedTitle: 'Aquí es donde subo elo 🖥️',
      category: BriefChallengeCategory.lifestyle,
    ),
    BriefChallenge(
      id: 'w1_d7_pentakill',
      weekNumber: 1,
      dayOfWeek: DateTime.sunday,
      emoji: '🏆',
      title: 'Pentakill o jugada de la semana',
      subtitle: 'Cierra la semana con el clip del que más orgulloso estés.',
      hashtag: 'pentakill',
      suggestedTitle: 'Mi jugada de la semana 🏆',
      category: BriefChallengeCategory.gameplay,
    ),

    // --- SEMANA 2 ---
    BriefChallenge(
      id: 'w2_d1_escape',
      weekNumber: 2,
      dayOfWeek: DateTime.monday,
      emoji: '🏃',
      title: 'Escape a 1 HP que nadie creyó',
      subtitle: 'Salir vivo con un píxel de vida merece volverse viral.',
      hashtag: '1hp',
      suggestedTitle: 'Sobreviví a 1 HP literalmente 🏃',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w2_d2_promo_reaction',
      weekNumber: 2,
      dayOfWeek: DateTime.tuesday,
      emoji: '😤',
      title: 'Mi reacción real en partida de promo',
      subtitle: 'Graba tu cara o cuenta cómo viviste tu última promoción.',
      hashtag: 'promo',
      suggestedTitle: 'Así vivo mis partidas de promo 😤',
      category: BriefChallengeCategory.lifestyle,
    ),
    BriefChallenge(
      id: 'w2_d3_combo',
      weekNumber: 2,
      dayOfWeek: DateTime.wednesday,
      emoji: '✨',
      title: 'El combo más limpio con tu main',
      subtitle: 'Enseña en 10 segundos por qué dominas a tu campeón favorito.',
      hashtag: 'combo',
      suggestedTitle: 'Combo perfecto con mi main ✨',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w2_d4_support_save',
      weekNumber: 2,
      dayOfWeek: DateTime.thursday,
      emoji: '🛡️',
      title: 'La salvada imposible de tu support',
      subtitle: 'Esos supports que te salvan la vida merecen reconocimiento.',
      hashtag: 'support',
      suggestedTitle: 'El mejor support de la partida 🛡️',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w2_d5_soloq_life',
      weekNumber: 2,
      dayOfWeek: DateTime.friday,
      emoji: '🎭',
      title: 'Cosas que solo pasan en SoloQ',
      subtitle: 'Humor, anécdotas o clips de esas partidas que parecen de película.',
      hashtag: 'soloq',
      suggestedTitle: 'Solo en SoloQ pasa esto 🎭',
      category: BriefChallengeCategory.community,
    ),
    BriefChallenge(
      id: 'w2_d6_duo_moment',
      weekNumber: 2,
      dayOfWeek: DateTime.saturday,
      emoji: '🤝',
      title: 'Jugada sincronizada con tu dúo',
      subtitle: 'Muestra la química con tu amigo o etiqueta a tu dúo.',
      hashtag: 'duo',
      suggestedTitle: 'Conexión mental con mi dúo 🤝',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w2_d7_main_pitch',
      weekNumber: 2,
      dayOfWeek: DateTime.sunday,
      emoji: '🎙️',
      title: 'Convénceme de jugar tu main en 15s',
      subtitle: 'Habla a cámara o muestra un clip explicando por qué tu main está roto.',
      hashtag: 'mimain',
      suggestedTitle: 'Por esto deberías jugar mi main 🎙️',
      category: BriefChallengeCategory.lifestyle,
    ),

    // --- SEMANA 3 ---
    BriefChallenge(
      id: 'w3_d1_dragon_steal',
      weekNumber: 3,
      dayOfWeek: DateTime.monday,
      emoji: '🔥',
      title: 'Robo de Dragón Ancestral decisivo',
      subtitle: 'El objetivo que definió toda la partida en un solo segundo.',
      hashtag: 'robodedragon',
      suggestedTitle: 'Robo de Dragón para ganar la partida 🔥',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w3_d2_backdoor',
      weekNumber: 3,
      dayOfWeek: DateTime.tuesday,
      emoji: '🚪',
      title: 'Backdoor silencioso al nexo',
      subtitle: 'Mientras todos peleaban, tú cerraste la partida solo.',
      hashtag: 'backdoor',
      suggestedTitle: 'Backdoor limpio y a dormir 🚪',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w3_d3_night_rankeds',
      weekNumber: 3,
      dayOfWeek: DateTime.wednesday,
      emoji: '🌙',
      title: 'Jugando rankeds de madrugada',
      subtitle: 'Graba un clip rápido de tu mood jugando a las 2 AM.',
      hashtag: 'rankedsdenoche',
      suggestedTitle: 'Mood de rankeds de madrugada 🌙',
      category: BriefChallengeCategory.lifestyle,
    ),
    BriefChallenge(
      id: 'w3_d4_teamfight',
      weekNumber: 3,
      dayOfWeek: DateTime.thursday,
      emoji: '💥',
      title: 'La teamfight perfecta (Wombo Combo)',
      subtitle: 'Una definitiva bien tirada que borró a los 5 enemigos.',
      hashtag: 'wombocombo',
      suggestedTitle: 'Wombo combo de 5 personas 💥',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w3_d5_hot_take',
      weekNumber: 3,
      dayOfWeek: DateTime.friday,
      emoji: '🗣️',
      title: 'Opinión impopular de LoL / Wild Rift',
      subtitle: 'Di frente a cámara o en texto qué campeón borrarías del juego.',
      hashtag: 'opinionlol',
      suggestedTitle: 'Mi opinión impopular de LoL 🗣️',
      category: BriefChallengeCategory.lifestyle,
    ),
    BriefChallenge(
      id: 'w3_d6_1v1_duel',
      weekNumber: 3,
      dayOfWeek: DateTime.saturday,
      emoji: '⚔️',
      title: 'Duelo 1v1 de infarto',
      subtitle: 'Pura habilidad mecánica mano a mano sin ayuda de nadie.',
      hashtag: '1v1',
      suggestedTitle: '1v1 puro de mecánicas ⚔️',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w3_d7_highlight',
      weekNumber: 3,
      dayOfWeek: DateTime.sunday,
      emoji: '🌟',
      title: 'Tu clip más viral del mes',
      subtitle: 'Sube tu mejor jugada y lleva tráfico directo a tus redes.',
      hashtag: 'tendencia',
      suggestedTitle: 'Mi mejor clip del mes 🌟',
      category: BriefChallengeCategory.gameplay,
    ),

    // --- SEMANA 4 ---
    BriefChallenge(
      id: 'w4_d1_oneshot',
      weekNumber: 4,
      dayOfWeek: DateTime.monday,
      emoji: '💣',
      title: 'One-shot en menos de 1 segundo',
      subtitle: 'Desaparece al ADC enemigo antes de que pueda reaccionar.',
      hashtag: 'oneshot',
      suggestedTitle: 'Lo borré del mapa en 0.5s 💣',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w4_d2_tilt_story',
      weekNumber: 4,
      dayOfWeek: DateTime.tuesday,
      emoji: '😅',
      title: 'Cómo pasé de tilteado a ganar',
      subtitle: 'Cuenta o muestra ese momento en el que casi te rindes y ganaste.',
      hashtag: 'nuncaterindas',
      suggestedTitle: 'Casi tiramos FF y terminamos ganando 😅',
      category: BriefChallengeCategory.community,
    ),
    BriefChallenge(
      id: 'w4_d3_real_life_lol',
      weekNumber: 4,
      dayOfWeek: DateTime.wednesday,
      emoji: '🎬',
      title: 'Mi vida fuera y dentro de la Grieta',
      subtitle: 'Muestra en 15s tu día real mezclado con tu partida favorita.',
      hashtag: 'vidagamer',
      suggestedTitle: 'Mi día real + una ranked rápida 🎬',
      category: BriefChallengeCategory.lifestyle,
    ),
    BriefChallenge(
      id: 'w4_d4_predict',
      weekNumber: 4,
      dayOfWeek: DateTime.thursday,
      emoji: '🔮',
      title: 'El predict más loco que acertaste',
      subtitle: 'Gancho, Q o definitiva justo a donde iba a flashear el rival.',
      hashtag: 'predict',
      suggestedTitle: 'Le leí la mente con este predict 🔮',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w4_d5_tip_15s',
      weekNumber: 4,
      dayOfWeek: DateTime.friday,
      emoji: '🧠',
      title: 'Un consejo rápido para subir de liga',
      subtitle: 'Comparte un tip de 15s que realmente te ayudó a ganar más.',
      hashtag: 'consejolol',
      suggestedTitle: 'Consejo rápido para subir de elo 🧠',
      category: BriefChallengeCategory.lifestyle,
    ),
    BriefChallenge(
      id: 'w4_d6_quadra_penta',
      weekNumber: 4,
      dayOfWeek: DateTime.saturday,
      emoji: '👑',
      title: 'Carreando la partida 1v9',
      subtitle: 'Cuando te pusiste el equipo al hombro y cerraste el juego.',
      hashtag: '1v9',
      suggestedTitle: 'Modo 1v9 activado 👑',
      category: BriefChallengeCategory.gameplay,
    ),
    BriefChallenge(
      id: 'w4_d7_showcase',
      weekNumber: 4,
      dayOfWeek: DateTime.sunday,
      emoji: '🚀',
      title: 'Preséntate a la comunidad de Drafting',
      subtitle: 'Di qué rol juegas, vincula tu canal y suma nuevos seguidores hoy.',
      hashtag: 'comunidad',
      suggestedTitle: '¡Hola Drafting! Así juego yo 🚀',
      category: BriefChallengeCategory.lifestyle,
    ),
  ];

  /// Número de semana rotativa (1..4) basado en la semana ISO aproximada del año.
  int currentRotationWeek([DateTime? now]) {
    final dt = now ?? DateTime.now();
    final dayOfYear = dt.difference(DateTime(dt.year, 1, 1)).inDays + 1;
    final weekOfYear = ((dayOfYear - 1) ~/ 7);
    return (weekOfYear % 4) + 1;
  }

  /// Devuelve el reto activo de HOY (cambia todos los días y rota entre 4 semanas).
  BriefChallenge getTodayChallenge([DateTime? now]) {
    final dt = now ?? DateTime.now();
    final week = currentRotationWeek(dt);
    final dow = dt.weekday; // 1..7
    return weeklyChallengesCatalog.firstWhere(
      (c) => c.weekNumber == week && c.dayOfWeek == dow,
      orElse: () => weeklyChallengesCatalog.first,
    );
  }

  /// Devuelve los 7 retos de la semana actual (para vista semanal o previews).
  List<BriefChallenge> getCurrentWeekChallenges([DateTime? now]) {
    final week = currentRotationWeek(now);
    return weeklyChallengesCatalog.where((c) => c.weekNumber == week).toList();
  }

  /// Busca un reto por su ID o hashtag (útil al abrir un deep-link de notificación).
  BriefChallenge? findChallenge({String? id, String? hashtag}) {
    final cleanId = (id ?? '').trim().toLowerCase();
    final cleanTag = (hashtag ?? '').trim().toLowerCase().replaceAll('#', '');
    for (final c in weeklyChallengesCatalog) {
      if (cleanId.isNotEmpty && c.id.toLowerCase() == cleanId) return c;
      if (cleanTag.isNotEmpty && c.hashtag.toLowerCase() == cleanTag) return c;
    }
    return null;
  }

  /// Verifica si un video (por título o descripción) pertenece al reto de hoy.
  bool matchesTodayChallenge({required String title, required String description}) {
    final today = getTodayChallenge();
    final haystack = '${title.toLowerCase()} ${description.toLowerCase()}';
    return haystack.contains('#${today.hashtag.toLowerCase()}') ||
        haystack.contains(today.hashtag.toLowerCase());
  }

  /// Construye la cola intercalada de pruebas MOCK:
  /// alterna 1 reto variable de la semana con 1 notificación recurrente mensual.
  BriefNotificationItem _buildNextMockNotification() {
    final weekChallenges = getCurrentWeekChallenges();
    // Priorizar los 3 retos clave del usuario al inicio de las pruebas mock
    final featuredTestChallenges = <BriefChallenge>[
      weeklyChallengesCatalog[0], // La mejor robada de Barón
      weeklyChallengesCatalog[1], // ¿Remontada épica?
      weeklyChallengesCatalog[2], // Un día como jugador de LoL
      ...weekChallenges.where(
        (c) => c.id != 'w1_d1_baron' && c.id != 'w1_d2_comeback' && c.id != 'w1_d3_day_in_life',
      ),
    ];

    final idx = _mockCursor++;
    final isChallengeTurn = idx.isEven;

    if (isChallengeTurn) {
      final challengeIdx = (idx ~/ 2) % featuredTestChallenges.length;
      final ch = featuredTestChallenges[challengeIdx];
      return BriefNotificationItem(
        id: 'mock_ch_${ch.id}_$idx',
        kind: BriefNotificationKind.weeklyChallenge,
        badge: 'RETO SEMANAL · TENDENCIA',
        title: '${ch.emoji} Reto de hoy: ${ch.title}',
        body: '${ch.subtitle} Súbelo a Brief y hazte viral.',
        challenge: ch,
        dispatchedAt: DateTime.now(),
      );
    } else {
      final monthlyIdx = (idx ~/ 2) % monthlyRecurringTemplates.length;
      final tpl = monthlyRecurringTemplates[monthlyIdx];
      return BriefNotificationItem(
        id: 'mock_m_${tpl['id']}_$idx',
        kind: BriefNotificationKind.monthlyRecurring,
        badge: tpl['badge'] ?? 'MENSUAL',
        title: tpl['title'] ?? 'Sube tu primer video en Drafting',
        body: tpl['body'] ?? 'Haz que más gente te conozca en Brief.',
        challenge: getTodayChallenge(),
        dispatchedAt: DateTime.now(),
      );
    }
  }

  /// Inicia el temporizador MOCK cada 10 segundos si está habilitado.
  /// Solicita permiso de notificaciones en Android 13+ y activa también el AlarmManager nativo
  /// para que las notificaciones aparezcan incluso fuera de la app.
  Future<void> startMockTimerIfEnabled({bool fireImmediately = false}) async {
    if (!enableMockNotificationsEvery10s) return;
    if (_isMockRunning) return;

    _isMockRunning = true;

    // Asegurar permiso de notificaciones en Android 13+
    try {
      final enabled = await NativeService.areNotificationsEnabled();
      if (!enabled) {
        await NativeService.requestNotificationPermission();
      }
      await NativeService.startBriefMockAlarm();
    } catch (_) {}

    if (fireImmediately) {
      _dispatchMockNotification();
    }
    _mockTimer = Timer.periodic(mockInterval, (_) {
      _dispatchMockNotification();
    });
    debugPrint('🔔 BriefEngagementService: Modo MOCK activo (1 notificación cada ${mockInterval.inSeconds}s)');
  }

  /// Detiene el temporizador MOCK (in-app y alarma nativa en segundo plano).
  void stopMockTimer() {
    _mockTimer?.cancel();
    _mockTimer = null;
    _isMockRunning = false;
    NativeService.stopBriefMockAlarm();
    debugPrint('🔕 BriefEngagementService: Modo MOCK pausado');
  }

  /// Alterna el estado del modo MOCK (útil para el botón de pruebas en Brief).
  bool toggleMockTimer() {
    if (_isMockRunning) {
      stopMockTimer();
    } else {
      _isMockRunning = true;
      NativeService.startBriefMockAlarm();
      _dispatchMockNotification();
      _mockTimer = Timer.periodic(mockInterval, (_) {
        _dispatchMockNotification();
      });
    }
    return _isMockRunning;
  }

  /// Dispara manualmente una notificación de prueba inmediata.
  Future<void> triggerTestNotificationNow() async {
    await _dispatchMockNotification();
  }

  Future<void> _dispatchMockNotification() async {
    final item = _buildNextMockNotification();
    if (!_notifStreamCtrl.isClosed) {
      _notifStreamCtrl.add(item);
    }
    // En Android, BriefMockNotificationReceiver (AlarmManager) ya dispara la notificación
    // heads-up nativa cada 10s tanto dentro como fuera de la app sin duplicarla.
    if (defaultTargetPlatform != TargetPlatform.android) {
      try {
        await NativeService.showEventNotification(
          title: item.title,
          body: item.body,
          url: '',
        );
      } catch (e) {
        debugPrint('⚠️ Error disparando notificación nativa mock de Brief: $e');
      }
    }
  }
}
