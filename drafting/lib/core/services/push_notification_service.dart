import 'dart:async';
import '../config/app_config.dart';
import '../../core/constants/storage_keys.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'native_service.dart';
import 'voice_service.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}

  // Si la notificación contiene una invitación de voz o un evento y no vino con display automático
  final data = message.data;
  final msgType = (data['type'] ?? '').toString();
  if (message.notification == null && (msgType == 'voice_invite' || msgType == 'voice_draft_ping')) {
    await NativeService.showVoiceDraftPing(
      hostNickname: (data['host_nickname'] ?? 'Un aliado').toString(),
      hostCardColor: (data['host_card_color'] ?? 'blue').toString(),
    );
    return;
  }

  final title = message.notification?.title ?? data['title'] ?? '🔴 ¡Drafting está en Directo!';
  final body = message.notification?.body ?? data['subtitle'] ?? data['body'] ?? 'Toca para unirte ahora mismo.';
  final actionUrl = (data['action_url'] ?? data['url'] ?? '').toString();

  if (message.notification == null && (title.isNotEmpty || body.isNotEmpty)) {
    await NativeService.showEventNotification(
      title: title,
      body: body,
      url: actionUrl,
    );
  }
}

class PushNotificationService {
  PushNotificationService._();
  static final PushNotificationService instance = PushNotificationService._();

  static const String topicLiveEvents = 'live_events';
  static const String topicAllUsers = 'all_users';
  static const String topicIosLaunch = 'ios_launch_campaign';

  bool _initialized = false;
  bool _pendingOpenVoiceHub = false;
  VoidCallback? _onOpenVoiceHub;
  bool _pendingOpenIosLaunch = false;
  VoidCallback? _onOpenIosLaunch;
  Map<String, dynamic>? _pendingBriefPayload;
  void Function({String? challengeId, String? challengeTag, bool openUpload})? _onOpenBrief;
  Map<String, dynamic>? _pendingBriefInteractionPayload;
  void Function({String? reelId})? _onOpenBriefInteraction;
  VoidCallback? _onBriefInteractionForeground;

  void setBriefInteractionHandlers({
    required void Function({String? reelId}) onOpen,
    required VoidCallback onForegroundReceived,
  }) {
    _onOpenBriefInteraction = onOpen;
    _onBriefInteractionForeground = onForegroundReceived;
    if (_pendingBriefInteractionPayload != null) {
      final p = _pendingBriefInteractionPayload!;
      _pendingBriefInteractionPayload = null;
      onOpen(reelId: p['reel_id']?.toString());
    }
  }

  void setBriefHandler(
    void Function({String? challengeId, String? challengeTag, bool openUpload}) handler,
  ) {
    _onOpenBrief = handler;
    if (_pendingBriefPayload != null) {
      final p = _pendingBriefPayload!;
      _pendingBriefPayload = null;
      handler(
        challengeId: p['challenge_id']?.toString(),
        challengeTag: p['challenge_tag']?.toString(),
        openUpload: p['open_upload'] == true,
      );
    }
  }

  void setVoiceHubHandler(VoidCallback handler) {
    _onOpenVoiceHub = handler;
    if (_pendingOpenVoiceHub) {
      _pendingOpenVoiceHub = false;
      handler();
    }
  }

  void setIosLaunchHandler(VoidCallback handler) {
    _onOpenIosLaunch = handler;
    if (_pendingOpenIosLaunch) {
      _pendingOpenIosLaunch = false;
      handler();
    }
  }

  Future<void> initialize() async {
    if (_initialized) return;
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

      // Manejar mensajes en primer plano (foreground)
      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        final data = message.data;
        final msgType = (data['type'] ?? '').toString();
        if (msgType == 'voice_invite' || msgType == 'voice_draft_ping') {
          NativeService.showVoiceDraftPing(
            hostNickname: (data['host_nickname'] ?? 'Un aliado').toString(),
            hostCardColor: (data['host_card_color'] ?? 'blue').toString(),
          );
          return;
        }
        // Las notificaciones de Brief NUNCA molestan al usuario cuando ya está dentro de la app.
        if (msgType == 'brief_challenge' || msgType == 'brief_upload') {
          return;
        }
        if (msgType == 'brief_interaction') {
          // Solo actualizar silenciosamente el contador de la campanita dentro de Brief
          _onBriefInteractionForeground?.call();
          return;
        }
        final title = message.notification?.title ?? data['title'] ?? '🔴 ¡Drafting está en Directo!';
        final body = message.notification?.body ?? data['subtitle'] ?? data['body'] ?? 'Toca para unirte a la transmisión.';
        final actionUrl = (data['action_url'] ?? data['url'] ?? '').toString();

        NativeService.showEventNotification(
          title: title,
          body: body,
          url: actionUrl,
        );
      });

      // Manejar clic en la notificación cuando la app estaba en segundo plano
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        _handleNotificationClick(message);
      });

      // Manejar apertura si la app estaba completamente terminada (arranque en frío)
      final initialMessage = await FirebaseMessaging.instance.getInitialMessage();
      if (initialMessage != null) {
        _handleNotificationClick(initialMessage);
      }

      // Si el usuario ya tenía las notificaciones habilitadas, asegurar suscripción a tópicos
      final prefs = await SharedPreferences.getInstance();
      final hasEnabled = prefs.getBool(StorageKeys.notificationsPushEnabled) ?? true;
      if (hasEnabled) {
        await _subscribeToTopicsSilently();
      }

      // Sincronizar token FCM inicial y mantenerlo actualizado cuando Firebase lo rote
      unawaited(VoiceService.instance.syncFcmTokenSilently());
      FirebaseMessaging.instance.onTokenRefresh.listen((newToken) {
        unawaited(VoiceService.instance.syncFcmTokenSilently(token: newToken));
      });

      _initialized = true;
    } catch (e) {
      debugPrint('⚠️ PushNotificationService initialize: $e');
    }
  }

  void _handleNotificationClick(RemoteMessage message) {
    final data = message.data;
    final msgType = (data['type'] ?? '').toString();
    if (msgType == 'voice_invite' || msgType == 'voice_draft_ping') {
      if (_onOpenVoiceHub != null) {
        _onOpenVoiceHub!.call();
      } else {
        _pendingOpenVoiceHub = true;
      }
      return;
    }
    if (msgType == 'ios_launch_campaign') {
      if (_onOpenIosLaunch != null) {
        _onOpenIosLaunch!.call();
      } else {
        _pendingOpenIosLaunch = true;
      }
      return;
    }
    if (msgType == 'brief_challenge' || msgType == 'brief_upload') {
      final challengeId = (data['challenge_id'] ?? '').toString().trim();
      final challengeTag = (data['challenge_tag'] ?? '').toString().trim();
      final openUpload = (data['open_upload'] ?? 'true').toString().toLowerCase() != 'false';
      if (_onOpenBrief != null) {
        _onOpenBrief!.call(
          challengeId: challengeId.isEmpty ? null : challengeId,
          challengeTag: challengeTag.isEmpty ? null : challengeTag,
          openUpload: openUpload,
        );
      } else {
        _pendingBriefPayload = {
          'challenge_id': challengeId,
          'challenge_tag': challengeTag,
          'open_upload': openUpload,
        };
      }
      return;
    }
    if (msgType == 'brief_interaction') {
      final reelId = (data['reel_id'] ?? '').toString().trim();
      if (_onOpenBriefInteraction != null) {
        _onOpenBriefInteraction!.call(reelId: reelId.isEmpty ? null : reelId);
      } else {
        _pendingBriefInteractionPayload = {'reel_id': reelId};
      }
      return;
    }
    final actionUrl = (data['action_url'] ?? data['url'] ?? '').toString().trim();
    if (actionUrl.isNotEmpty) {
      NativeService.openExternalUrl(actionUrl);
    }
  }

  Future<void> _subscribeToTopicsSilently() async {
    try {
      await FirebaseMessaging.instance.subscribeToTopic(topicLiveEvents);
      await FirebaseMessaging.instance.subscribeToTopic(topicAllUsers);
      final prefs = await SharedPreferences.getInstance();
      final hasDonated = prefs.getBool(StorageKeys.hasDonatedIosLaunch) ?? false;
      if (AppConfig.showIosLaunchCampaign && !hasDonated) {
        await FirebaseMessaging.instance.subscribeToTopic(topicIosLaunch);
      } else {
        await FirebaseMessaging.instance.unsubscribeFromTopic(topicIosLaunch);
      }
    } catch (_) {}
  }

  Future<void> unsubscribeFromIosLaunchCampaign() async {
    try {
      await FirebaseMessaging.instance.unsubscribeFromTopic(topicIosLaunch);
    } catch (_) {}
  }

  /// Activa las notificaciones con 1 clic solicitando permisos y suscribiendo al tópico de directos
  Future<bool> enableLiveNotifications() async {
    try {
      await Firebase.initializeApp();
      // Solicitar permiso en Android 13+ y iOS
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );

      final isAuthorized = settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional;

      // También invocar el permiso nativo por si Android necesita activar canales del sistema
      await NativeService.requestNotificationPermission();

      await FirebaseMessaging.instance.subscribeToTopic(topicLiveEvents);
      await FirebaseMessaging.instance.subscribeToTopic(topicAllUsers);

      final prefs = await SharedPreferences.getInstance();
      final hasDonated = prefs.getBool(StorageKeys.hasDonatedIosLaunch) ?? false;
      if (AppConfig.showIosLaunchCampaign && !hasDonated) {
        await FirebaseMessaging.instance.subscribeToTopic(topicIosLaunch);
      } else {
        await FirebaseMessaging.instance.unsubscribeFromTopic(topicIosLaunch);
      }
      await prefs.setBool(StorageKeys.notificationsPushEnabled, true);
      await prefs.setBool(StorageKeys.hasShownEventsNotifModal, true);

      return isAuthorized;
    } catch (e) {
      debugPrint('Error habilitando notificaciones push: $e');
      return false;
    }
  }

  Future<void> disableLiveNotifications() async {
    try {
      await FirebaseMessaging.instance.unsubscribeFromTopic(topicLiveEvents);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(StorageKeys.notificationsPushEnabled, false);
    } catch (_) {}
  }

  Future<bool> isLiveNotificationEnabled() async {
    try {
      final nativeEnabled = await NativeService.areNotificationsEnabled();
      if (!nativeEnabled) return false;
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(StorageKeys.notificationsPushEnabled) ?? true;
    } catch (_) {
      return true;
    }
  }
}

