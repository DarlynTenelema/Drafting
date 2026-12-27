/// Llaves centralizadas de `SharedPreferences` para toda la aplicación.
/// Elimina strings sueltos y previene errores de tipeo entre servicios y pantallas.
class StorageKeys {
  StorageKeys._();

  // Sesión y dispositivo
  static const String sessionToken = 'session_token';
  static const String appDeviceId = 'app_device_id';

  // Usuario y suscripción / Pass
  static const String userId = 'user_id';
  static const String userEmail = 'user_email';
  static const String isSubscribed = 'is_subscribed';
  static const String subscriptionPlan = 'subscription_plan';
  static const String hasUsedFreeTrial = 'has_used_free_trial';
  static const String hasActivePass = 'has_active_pass';
  static const String hasPaidPass = 'has_paid_pass';
  static const String passPlan = 'pass_plan';
  static const String passStatus = 'pass_status';
  static const String passDaysRemaining = 'pass_days_remaining';
  static const String hasDonatedIosLaunch = 'has_donated_ios_launch';

  // Cuotas y consultas
  static const String availableQueries = 'available_queries';
  static const String dailyQueries = 'daily_queries';
  static const String bonusQueries = 'bonus_queries';
  static const String adQueries = 'ad_queries';
  static const String purchasedQueries = 'purchased_queries';
  static const String subscriptionQueries = 'subscription_queries';

  static const String classicQueries = 'classic_queries';
  static const String classicDaily = 'classic_daily';
  static const String classicAd = 'classic_ad';
  static const String classicPurchased = 'classic_purchased';

  static const String flakeQueries = 'flake_queries';
  static const String flakeAd = 'flake_ad';
  static const String flakePurchased = 'flake_purchased';
  static const String flakeAdsRemaining = 'flake_ads_remaining';

  static const String aureonQueries = 'aureon_queries';
  static const String aureonAd = 'aureon_ad';
  static const String aureonPurchased = 'aureon_purchased';
  static const String aureonAdsRemaining = 'aureon_ads_remaining';

  // Preferencias del asistente / Home
  static const String gameMode = 'game_mode';
  static const String selectedMainRole = 'selected_main_role';
  static const String selectedOtpChampion = 'selected_otp_champion';

  // Onboarding, permisos y notificaciones
  static const String tutorialSeenV1 = 'tutorial_seen_v1';
  static const String iosLaunchPopupShown = 'ios_launch_popup_shown';
  static const String hasAcceptedDisclosure = 'hasAcceptedDisclosure';
  static const String hasAskedBatteryOptimization = 'hasAskedBatteryOptimization';
  static const String notificationsPushEnabled = 'notifications_push_enabled';
  static const String hasShownEventsNotifModal = 'has_shown_events_notif_modal';
  static const String lastNotifiedLiveEvent = 'last_notified_live_event';

  // Simulador de esquivos (por dificultad)
  static String dodgeBestDodges(String diffKey) => 'dodge_best_dodges_$diffKey';
  static String dodgeBestMs(String diffKey) => 'dodge_best_ms_$diffKey';
  static String dodgeBestStreak(String diffKey) => 'dodge_best_streak_$diffKey';
  static String dodgeBestTime(String diffKey) => 'dodge_best_time_$diffKey';

  // Chat Coach Aureon (historial de conversaciones)
  static const String coachConversationsV3 = 'aureon_coach_conversations_v3';
  static const String coachLegacyHistoryV2 = 'aureon_coach_chat_history_v2';
  static const String coachAutoSpeakV1 = 'aureon_auto_speak_v1';
}
