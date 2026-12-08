import 'dart:convert';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../models/voice_models.dart';
import 'api_client.dart';
import 'session_service.dart';

/// Cliente de API para el Chat de Voz de Wild Rift:
/// perfil Wild Rift, sincronización mutua por captura de draft, reputación y moderación.
class VoiceService {
  VoiceService._();
  static final VoiceService instance = VoiceService._();

  Future<VoiceProfile> getProfile() async {
    final res = await ApiClient.get('/voice/profile', authenticated: true);
    if (res.statusCode != 200) {
      throw ApiException('No se pudo cargar tu perfil de voz (${res.statusCode})', statusCode: res.statusCode);
    }
    final map = jsonDecode(res.body) as Map<String, dynamic>;
    return VoiceProfile.fromJson(map);
  }

  Future<void> updateProfile({
    String? wrNickname,
    String? wrAlias,
    bool? voiceOptIn,
    bool syncFcmToken = true,
  }) async {
    String? fcmToken;
    if (syncFcmToken) {
      try {
        fcmToken = await FirebaseMessaging.instance.getToken();
      } catch (e) {
        debugPrint('FCM token no disponible aún: $e');
      }
    }

    final body = <String, dynamic>{
      if (wrNickname != null) 'wr_nickname': wrNickname.trim(),
      if (wrAlias != null) 'wr_alias': wrAlias.trim(),
      if (voiceOptIn != null) 'voice_opt_in': voiceOptIn,
      if (fcmToken != null && fcmToken.isNotEmpty) 'fcm_token': fcmToken,
    };

    final res = await ApiClient.put('/voice/profile', body: body, authenticated: true);
    if (res.statusCode != 200) {
      final msg = res.body.trim().isNotEmpty ? res.body.trim() : 'Error actualizando perfil de voz';
      throw ApiException(msg, statusCode: res.statusCode);
    }
  }

  /// Sincronización mutua por captura de draft (hasta 5 jugadores).
  Future<VoiceDraftSyncResult> syncDraftPlayers(List<String> players) async {
    final clean = players.map((e) => e.trim()).where((e) => e.length >= 2).toList();
    if (clean.length < 2) {
      throw ApiException('Se necesitan al menos 2 nicknames del draft para sincronizar.');
    }

    final res = await ApiClient.post(
      '/voice/sync-draft',
      body: {'players': clean},
      authenticated: true,
    );
    if (res.statusCode != 200) {
      final msg = res.body.trim().isNotEmpty ? res.body.trim() : 'Error sincronizando draft';
      throw ApiException(msg, statusCode: res.statusCode);
    }
    final map = jsonDecode(res.body) as Map<String, dynamic>;
    return VoiceDraftSyncResult.fromJson(map);
  }

  /// Envía el recorte 1:1 (PNG sin pérdida) de la columna izquierda a Gemini 2.5 Flash en el backend.
  Future<VoiceDraftSyncResult> syncDraftCrop(
    String cropImageBase64, {
    String imageMime = 'image/png',
  }) async {
    final res = await ApiClient.post(
      '/voice/sync-draft',
      body: {
        'crop_image_base64': cropImageBase64,
        'image_mime': imageMime,
      },
      authenticated: true,
    );
    if (res.statusCode != 200) {
      final msg = res.body.trim().isNotEmpty ? res.body.trim() : 'Error leyendo nombres con Gemini 2.5 Flash';
      throw ApiException(msg, statusCode: res.statusCode);
    }
    final map = jsonDecode(res.body) as Map<String, dynamic>;
    return VoiceDraftSyncResult.fromJson(map);
  }

  Future<void> leaveRoom(String roomId, {String reason = 'normal', String? targetUserId}) async {
    final body = <String, dynamic>{
      'reason': reason,
      if (targetUserId != null && targetUserId.isNotEmpty) 'target_user_id': targetUserId,
    };
    await ApiClient.post('/voice/rooms/$roomId/leave', body: body, authenticated: true);
  }

  Future<String> ratePeer({
    required String roomId,
    required String targetUserId,
    required String sentiment, // 'positive' | 'negative'
    String reason = '',
  }) async {
    final res = await ApiClient.post(
      '/voice/rooms/$roomId/rate',
      body: {
        'target_user_id': targetUserId,
        'sentiment': sentiment,
        'reason': reason,
      },
      authenticated: true,
    );
    if (res.statusCode != 200) {
      throw ApiException('No se pudo enviar la calificación', statusCode: res.statusCode);
    }
    final map = jsonDecode(res.body) as Map<String, dynamic>;
    return (map['target_card_color'] ?? 'blue').toString();
  }

  /// Obtiene invitaciones/pings pendientes (últimos 90s) cuando el usuario abre la app desde una notificación.
  Future<List<VoicePendingPing>> getPendingPings() async {
    try {
      final res = await ApiClient.get('/voice/pending-pings', authenticated: true);
      if (res.statusCode != 200) return const [];
      final map = jsonDecode(res.body) as Map<String, dynamic>;
      final raw = (map['pings'] as List?) ?? const [];
      return raw
          .whereType<Map<String, dynamic>>()
          .map(VoicePendingPing.fromJson)
          .where((p) => p.roomId.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Envía decisión de consentimiento mutuo ('accept' | 'reject') para un compañero específico.
  Future<VoicePairDecisionResult> submitPairDecision({
    required String roomId,
    required String targetUserId,
    required String action,
  }) async {
    final res = await ApiClient.post(
      '/voice/rooms/$roomId/pair-decision',
      body: {
        'target_user_id': targetUserId,
        'action': action,
      },
      authenticated: true,
    );
    if (res.statusCode != 200) {
      final msg = res.body.trim().isNotEmpty ? res.body.trim() : 'No se pudo enviar tu decisión';
      throw ApiException(msg, statusCode: res.statusCode);
    }
    final map = jsonDecode(res.body) as Map<String, dynamic>;
    return VoicePairDecisionResult.fromJson(map, fallbackRoomId: roomId);
  }

  /// Sincroniza el token FCM actual con el backend en segundo plano (si hay sesión activa).
  Future<void> syncFcmTokenSilently({String? token}) async {
    try {
      final session = await SessionService.getSessionToken();
      if (session == null || session.isEmpty) return;
      final fcm = (token != null && token.isNotEmpty)
          ? token
          : await FirebaseMessaging.instance.getToken();
      if (fcm == null || fcm.isEmpty) return;
      await ApiClient.put(
        '/voice/profile',
        body: {'fcm_token': fcm},
        authenticated: true,
      );
    } catch (e) {
      debugPrint('FCM silent sync skipped: $e');
    }
  }
}
