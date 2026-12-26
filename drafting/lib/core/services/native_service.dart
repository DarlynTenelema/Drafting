import 'package:flutter/services.dart';
import '../config/app_config.dart';
import 'package:flutter/foundation.dart';

class NativeService {
  NativeService._();

  static const MethodChannel _channel = MethodChannel('com.drafting.app/capture');
  static const EventChannel _eventChannel = EventChannel('com.drafting.app/events');
  static Stream<Map<dynamic, dynamic>>? _cachedEventStream;

  static Stream<Map<dynamic, dynamic>> get onEvent {
    return _cachedEventStream ??= _eventChannel
        .receiveBroadcastStream()
        .where((dynamic event) => event is Map<dynamic, dynamic>)
        .cast<Map<dynamic, dynamic>>();
  }

  static Future<bool> startCaptureService({
    required String baseUrl,
    required String sessionToken,
    required String mainRole,
    required String secondaryRole,
    required String autofillRole,
    required bool isPremium,
    required String planTier,
    required String otpChampions,
    required String? activeCreatorId,
    String language = 'es',
    String gameMode = 'wild_rift',
    String modelTier = 'classic',
  }) async {
    try {
      final bool result = await _channel.invokeMethod('startService', {
        'baseUrl': baseUrl,
        'sessionToken': sessionToken,
        'mainRole': mainRole,
        'secondaryRole': secondaryRole,
        'autofillRole': autofillRole,
        'isPremium': isPremium,
        'planTier': planTier,
        'otpChampions': otpChampions,
        'activeCreatorId': activeCreatorId ?? '',
        'language': language,
        'gameMode': gameMode,
        'modelTier': modelTier,
      });
      return result;
    } on PlatformException catch (e) {
      debugPrint("Failed to start service: '${e.message}'.");
      return false;
    }
  }

  /// Sincroniza el modelo de IA activo (classic, flake, aureon) con la burbuja flotante
  static Future<void> setNativeModelTier(String modelTier) async {
    try {
      await _channel.invokeMethod('setModelTier', {
        'modelTier': modelTier,
      });
    } catch (e) {
      debugPrint("Failed to set native model tier: $e");
    }
  }

  static Future<void> stopCaptureService() async {
    try {
      await _channel.invokeMethod('stopService');
    } on PlatformException catch (e) {
      debugPrint("Failed to stop service: '${e.message}'.");
    }
  }

  static Future<bool> isIgnoringBatteryOptimizations() async {
    try {
      final bool? isIgnoring = await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations');
      return isIgnoring ?? true;
    } on PlatformException catch (e) {
      debugPrint("Failed to check battery optimization: '${e.message}'.");
      return true;
    }
  }

  static Future<bool> requestIgnoreBatteryOptimizations() async {
    try {
      final bool? requested = await _channel.invokeMethod<bool>('requestIgnoreBatteryOptimizations');
      return requested ?? false;
    } on PlatformException catch (e) {
      debugPrint("Failed to request battery optimization exemption: '${e.message}'.");
      return false;
    }
  }

  /// Obtiene la versión instalada del paquete directamente desde Android PackageManager
  static Future<Map<String, dynamic>> getAppVersion() async {
    try {
      final Map<dynamic, dynamic>? res = await _channel.invokeMethod('getAppVersion');
      if (res != null) {
        return {
          'versionCode': (res['versionCode'] is int) ? res['versionCode'] as int : 38,
          'versionName': (res['versionName'] ?? '1.0.6').toString(),
          'packageName': (res['packageName'] ?? 'com.drafting.app').toString(),
        };
      }
    } catch (e) {
      debugPrint("Failed to get app version: $e");
    }
    return {
      'versionCode': 38,
      'versionName': '1.0.6',
      'packageName': 'com.drafting.app',
    };
  }

  /// Consulta directamente a Google Play In-App Updates API si hay actualización o descarga en segundo plano
  static Future<Map<String, dynamic>> checkPlayInAppUpdate() async {
    try {
      final Map<dynamic, dynamic>? res = await _channel.invokeMethod('checkPlayInAppUpdate');
      if (res != null) {
        return {
          'updateAvailable': res['updateAvailable'] == true,
          'availableVersionCode': (res['availableVersionCode'] is int) ? res['availableVersionCode'] as int : 0,
          'flexibleAllowed': res['flexibleAllowed'] == true,
          'immediateAllowed': res['immediateAllowed'] == true,
          'installStatus': (res['installStatus'] is int) ? res['installStatus'] as int : 0,
          'isDownloaded': res['isDownloaded'] == true,
        };
      }
    } catch (e) {
      debugPrint("Failed to check Play In-App Update: $e");
    }
    return {
      'updateAvailable': false,
      'availableVersionCode': 0,
      'flexibleAllowed': false,
      'immediateAllowed': false,
      'installStatus': 0,
      'isDownloaded': false,
    };
  }

  /// Inicia la actualización nativa dentro de la app (Google Play In-App Updates: Flexible en 2do plano o Immediate)
  static Future<Map<String, dynamic>> startInAppUpdate({
    String mode = 'flexible',
    bool openStoreFallback = true,
    String? fallbackUrl,
  }) async {
    try {
      final Map<dynamic, dynamic>? res = await _channel.invokeMethod('startInAppUpdate', {
        'mode': mode,
        'openStoreFallback': openStoreFallback,
        'url': fallbackUrl ?? AppConfig.playStoreUrl,
      });
      if (res != null) {
        return {
          'started': res['started'] == true,
          'method': (res['method'] ?? 'none').toString(),
        };
      }
    } catch (e) {
      debugPrint("Failed to start In-App Update: $e");
    }
    return {'started': false, 'method': 'none'};
  }

  /// Aplica e instala de inmediato la actualización ya descargada en segundo plano por Google Play
  static Future<bool> completeInAppUpdate() async {
    try {
      final bool? completed = await _channel.invokeMethod<bool>('completeInAppUpdate');
      return completed ?? false;
    } catch (e) {
      debugPrint("Failed to complete In-App Update: $e");
      return false;
    }
  }

  /// Abre directamente la ficha de actualización de Drafting en Google Play Store (con 1 clic)
  static Future<bool> openPlayStoreUpdate({String? fallbackUrl}) async {
    try {
      final bool? opened = await _channel.invokeMethod<bool>('openPlayStoreUpdate', {
        'url': fallbackUrl ?? AppConfig.playStoreUrl,
      });
      return opened ?? false;
    } catch (e) {
      debugPrint("Failed to open Play Store update: $e");
      return false;
    }
  }

  /// Abre cualquier URL de redes sociales, transmisión en vivo o evento en la app nativa correspondiente
  static Future<bool> openExternalUrl(String url) async {
    try {
      final bool? launched = await _channel.invokeMethod<bool>('openExternalUrl', {
        'url': url,
      });
      return launched ?? false;
    } catch (e) {
      debugPrint("Failed to open external URL ($url): $e");
      return false;
    }
  }

  /// Verifica si las notificaciones del sistema están activas para la app
  static Future<bool> areNotificationsEnabled() async {
    try {
      final bool? enabled = await _channel.invokeMethod<bool>('areNotificationsEnabled');
      return enabled ?? false;
    } catch (e) {
      debugPrint("Failed to check notification status: $e");
      return false;
    }
  }

  /// Solicita permiso de notificaciones con 1 clic en Android 13+ o abre el ajuste directo de la app
  static Future<bool> requestNotificationPermission() async {
    try {
      final bool? requested = await _channel.invokeMethod<bool>('requestNotificationPermission');
      return requested ?? false;
    } catch (e) {
      debugPrint("Failed to request notification permission: $e");
      return false;
    }
  }

  /// Sincroniza el idioma activo con las preferencias nativas de la burbuja flotante
  static Future<void> setNativeLanguage(String languageCode) async {
    try {
      await _channel.invokeMethod('setLanguage', {
        'language': languageCode,
      });
    } catch (e) {
      debugPrint("Failed to set native language: $e");
    }
  }

  /// Muestra una notificación nativa de alta prioridad cuando hay un nuevo directo o evento activo
  static Future<void> showEventNotification({
    required String title,
    required String body,
    String url = '',
  }) async {
    try {
      await _channel.invokeMethod('showEventNotification', {
        'title': title,
        'body': body,
        'url': url,
      });
    } catch (e) {
      debugPrint("Failed to show native event notification: $e");
    }
  }

  /// Activa el programador nativo de notificaciones de Brief (Lunes/Miércoles/Viernes, 1/día, solo fuera de la app)
  static Future<void> enableBriefNotificationSchedule() async {
    try {
      await _channel.invokeMethod('enableBriefNotificationSchedule');
    } catch (e) {
      debugPrint("Failed to enable Brief notification schedule: $e");
    }
  }

  /// Desactiva el programador nativo de notificaciones de Brief
  static Future<void> disableBriefNotificationSchedule() async {
    try {
      await _channel.invokeMethod('disableBriefNotificationSchedule');
    } catch (e) {
      debugPrint("Failed to disable Brief notification schedule: $e");
    }
  }

  /// Ejecuta el análisis de Draft 100% local (Motor Matemático + SLM GGUF si está descargado)
  static Future<Map<String, dynamic>> analyzeLocalDraft({
    required String role,
    List<String> bans = const [],
    List<String> allies = const [],
    List<String> enemies = const [],
    String otp = '',
    List<String> exclude = const [],
    String language = 'es',
  }) async {
    final Map<dynamic, dynamic>? res = await _channel.invokeMethod('analyzeLocalDraft', {
      'role': role,
      'bans': bans,
      'allies': allies,
      'enemies': enemies,
      'otp': otp,
      'exclude': exclude,
      'language': language,
    });
    if (res == null) {
      throw Exception('Sin respuesta del motor local.');
    }
    return Map<String, dynamic>.from(res);
  }

  /// Consulta si el archivo GGUF local está descargado en el dispositivo
  static Future<Map<String, dynamic>> getLocalModelStatus() async {
    try {
      final Map<dynamic, dynamic>? res = await _channel.invokeMethod('getLocalModelStatus');
      if (res != null) return Map<String, dynamic>.from(res);
    } catch (e) {
      debugPrint("Failed to get local model status: $e");
    }
    return {'isDownloaded': false, 'isDownloading': false, 'sizeMb': 0.0};
  }

  /// Devuelve el directorio interno compartido en disco (`filesDir/v4_knowledge/`) para OTA V4.
  static Future<String?> getV4KnowledgeDir() async {
    try {
      return await _channel.invokeMethod<String>('getV4KnowledgeDir');
    } catch (e) {
      debugPrint("Failed to get V4 knowledge dir: $e");
      return null;
    }
  }

  /// Notifica a los motores nativos (V4KnowledgeStore, DraftBuildVisualRenderer, LocalBanVisionEngine)
  /// que hay archivos OTA nuevos en `filesDir/v4_knowledge/`.
  static Future<bool> reloadV4Knowledge() async {
    try {
      final ok = await _channel.invokeMethod<bool>('reloadV4Knowledge');
      return ok ?? false;
    } catch (e) {
      debugPrint("Failed to reload V4 knowledge: $e");
      return false;
    }
  }

  /// Puente unificado V4.1 Multi-Modo para `LABORATORIO`, `LIBRO` e `INDEX`.
  ///
  /// Devuelve build adaptativa completa (5 objetos, Botas Nivel 3, Hechizos, swaps de runas
  /// y detección de objetos nuevos del parche) en < 5 ms, más la explicación opcional de la
  /// IA Local V4.1 cuando `includeAiExplanation == true`.
  static Future<Map<String, dynamic>?> analyzeWithV4({
    required String mode, // 'LABORATORIO' | 'LIBRO' | 'INDEX'
    required String champion,
    required String role,
    List<String> allies = const [],
    List<String> enemies = const [],
    String? laneRival,
    String? focusThreat,
    bool includeAiExplanation = false,
    String? language,
  }) async {
    try {
      final Map<dynamic, dynamic>? res = await _channel.invokeMethod('analyzeWithV4', {
        'mode': mode,
        'champion': champion,
        'role': role,
        'allies': allies,
        'enemies': enemies,
        if (laneRival != null && laneRival.isNotEmpty) 'laneRival': laneRival,
        if (focusThreat != null && focusThreat.isNotEmpty) 'focusThreat': focusThreat,
        'includeAiExplanation': includeAiExplanation,
        if (language != null && language.isNotEmpty) 'language': language,
      });
      if (res == null) return null;
      return Map<String, dynamic>.from(res);
    } catch (e) {
      debugPrint("Failed to analyzeWithV4 ($mode, $champion): $e");
      return null;
    }
  }

  /// Inicia descarga On-Demand del modelo GGUF cuantizado con verificación SHA-256
  static Future<bool> downloadLocalModel({String? url, String? sha256}) async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>('downloadLocalModel', {
        'url': url,
        'sha256': sha256,
      });
      return ok ?? false;
    } catch (e) {
      debugPrint("Failed to download local model: $e");
      return false;
    }
  }

  /// Elimina el modelo GGUF descargado para liberar espacio y RAM
  static Future<bool> deleteLocalModel() async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>('deleteLocalModel');
      return ok ?? false;
    } catch (e) {
      debugPrint("Failed to delete local model: $e");
      return false;
    }
  }

  // ==================== CHAT COACH LOCAL (SEPARADO DEL DRAFT V3) ====================

  static Future<Map<String, dynamic>> getCoachModelStatus() async {
    try {
      final Map<dynamic, dynamic>? res = await _channel.invokeMethod('getCoachModelStatus');
      if (res != null) return Map<String, dynamic>.from(res);
    } catch (e) {
      debugPrint("Failed to get coach model status: $e");
    }
    return {'isDownloaded': false, 'isDownloading': false, 'sizeMb': 0.0};
  }

  static Future<bool> downloadCoachModel({String? url, String? sha256}) async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>('downloadCoachModel', {
        'url': url,
        'sha256': sha256,
      });
      return ok ?? false;
    } catch (e) {
      debugPrint("Failed to download coach model: $e");
      return false;
    }
  }

  static Future<bool> deleteCoachModel() async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>('deleteCoachModel');
      return ok ?? false;
    } catch (e) {
      debugPrint("Failed to delete coach model: $e");
      return false;
    }
  }

  static Future<void> releaseCoachModel() async {
    try {
      await _channel.invokeMethod('releaseCoachModel');
    } catch (e) {
      debugPrint("Failed to release coach model: $e");
    }
  }

  static Future<Map<String, dynamic>> parseCoachScreenshot(String imagePath) async {
    final Map<dynamic, dynamic>? res = await _channel.invokeMethod('parseCoachScreenshot', {
      'imagePath': imagePath,
    });
    if (res == null) {
      throw Exception('No se pudo analizar la captura.');
    }
    return Map<String, dynamic>.from(res);
  }

  static Future<Map<String, dynamic>> sendCoachMessage({
    required String message,
    List<Map<String, String>> history = const [],
    String? screenshotJson,
    String language = 'es',
    String requestId = '',
  }) async {
    final Map<dynamic, dynamic>? res = await _channel.invokeMethod('sendCoachMessage', {
      'message': message,
      'history': history,
      'screenshotJson': screenshotJson,
      'language': language,
      'requestId': requestId,
    });
    if (res == null) {
      throw Exception('Sin respuesta del Coach Local.');
    }
    return Map<String, dynamic>.from(res);
  }

  /// Muestra un banner superior (estilo WhatsApp) cuando un aliado del draft invita a sincronizar voz.
  static Future<void> showVoiceDraftPing({
    required String hostNickname,
    required String hostCardColor,
  }) async {
    try {
      await _channel.invokeMethod('showVoiceDraftPing', {
        'hostNickname': hostNickname,
        'hostCardColor': hostCardColor,
      });
    } catch (e) {
      debugPrint('Failed to show voice draft ping: $e');
    }
  }

  /// Conecta el motor nativo de audio LiveKit (WebRTC) a una sala sincronizada.
  static Future<Map<String, dynamic>> connectVoiceRoom({
    required String livekitUrl,
    required String livekitToken,
    required String roomId,
    required String baseUrl,
    required String sessionToken,
    bool requireMutualAllow = false,
    String? initialAllowedPeerId,
  }) async {
    final Map<dynamic, dynamic>? res = await _channel.invokeMethod('connectVoiceRoom', {
      'livekitUrl': livekitUrl,
      'livekitToken': livekitToken,
      'roomId': roomId,
      'baseUrl': baseUrl,
      'sessionToken': sessionToken,
      'requireMutualAllow': requireMutualAllow,
      if (initialAllowedPeerId != null && initialAllowedPeerId.isNotEmpty)
        'initialAllowedPeerId': initialAllowedPeerId,
    });
    return res == null ? {'ok': false, 'message': 'Sin respuesta nativa'} : Map<String, dynamic>.from(res);
  }

  static Future<bool> toggleVoiceMute() async {
    final bool? muted = await _channel.invokeMethod<bool>('toggleVoiceMute');
    return muted ?? false;
  }

  static Future<void> leaveVoiceRoom({String reason = 'normal', String? targetUserId}) async {
    try {
      await _channel.invokeMethod('leaveVoiceRoom', {
        'reason': reason,
        'targetUserId': ?targetUserId,
      });
    } catch (e) {
      debugPrint('Failed to leave voice room: $e');
    }
  }

  static Future<Map<String, dynamic>> getVoiceCallState() async {
    try {
      final Map<dynamic, dynamic>? res = await _channel.invokeMethod('getVoiceCallState');
      if (res != null) return Map<String, dynamic>.from(res);
    } catch (_) {}
    return {'isConnected': false, 'isMuted': false, 'roomId': '', 'participantCount': 0};
  }

  /// Reproduce texto usando el sistema de voz 100% local (Sherpa-ONNX si está instalado o TTS nativo de Android).
  static Future<bool> speakLocalText({
    required String text,
    String language = 'es',
    double speechRate = 1.05,
    String utteranceId = 'guide_narration',
  }) async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>('speakLocalText', {
        'text': text,
        'language': language,
        'speechRate': speechRate,
        'utteranceId': utteranceId,
      });
      return ok ?? false;
    } catch (e) {
      debugPrint('Failed to speak local text: $e');
      return false;
    }
  }

  /// Detiene inmediatamente la narración del sistema de voz local.
  static Future<void> stopLocalSpeech() async {
    try {
      await _channel.invokeMethod('stopLocalSpeech');
    } catch (e) {
      debugPrint('Failed to stop local speech: $e');
    }
  }

  /// Comparte una tarjeta PNG generada en Flutter mediante el selector nativo (WhatsApp, Facebook, etc.).
  static Future<bool> shareImageBytes({
    required Uint8List bytes,
    String caption = 'Analizado con Drafting',
  }) async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>('shareImageBytes', {
        'bytes': bytes,
        'caption': caption,
      });
      return ok ?? false;
    } catch (e) {
      debugPrint('Failed to share image bytes: $e');
      return false;
    }
  }
}
