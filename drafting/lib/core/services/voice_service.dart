import 'dart:convert';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../models/voice_models.dart';
import 'api_client.dart';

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
    String? wrTag,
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
      if (wrTag != null) 'wr_tag': wrTag.trim(),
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
}
