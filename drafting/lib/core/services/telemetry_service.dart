import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'api_client.dart';
import 'session_service.dart';

/// Servicio silencioso de telemetría en lote (cero impacto visual ni bloqueos).
/// Acumula cambios de pantalla y tiempo de permanencia y los envía en bloque
/// a `/api/v1/telemetry/batch` cada 60 s o al pasar la app a segundo plano.
class TelemetryService with WidgetsBindingObserver {
  TelemetryService._();
  static final TelemetryService instance = TelemetryService._();

  static const int _maxQueueSize = 20;
  static const Duration _flushInterval = Duration(seconds: 60);

  final List<Map<String, dynamic>> _queue = [];
  Timer? _flushTimer;
  bool _initialized = false;
  bool _flushing = false;

  String? _activeScreen;
  DateTime? _activeScreenStartedAt;

  void initialize() {
    if (_initialized || kIsWeb) return;
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    _flushTimer = Timer.periodic(_flushInterval, (_) {
      unawaited(flush());
    });
  }

  void trackScreen(String screenName) {
    if (kIsWeb) return;
    final clean = screenName.trim().toLowerCase();
    if (clean.isEmpty) return;

    final now = DateTime.now().toUtc();
    if (_activeScreen == clean) return;

    _closeCurrentScreen(now);
    _activeScreen = clean;
    _activeScreenStartedAt = now;

    _enqueue({
      'event_name': 'screen_view',
      'screen_name': clean,
      'duration_sec': 0,
      'occurred_at': now.toIso8601String(),
    });
  }

  void trackEvent(
    String eventName, {
    String? screenName,
    Map<String, dynamic>? metadata,
  }) {
    if (kIsWeb) return;
    final cleanEvent = eventName.trim().toLowerCase();
    if (cleanEvent.isEmpty) return;

    _enqueue({
      'event_name': cleanEvent,
      'screen_name': (screenName ?? _activeScreen ?? '').trim().toLowerCase(),
      'duration_sec': 0,
      if (metadata != null && metadata.isNotEmpty) 'metadata': metadata,
      'occurred_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  void _closeCurrentScreen(DateTime now) {
    final prev = _activeScreen;
    final started = _activeScreenStartedAt;
    if (prev == null || started == null) return;

    final elapsedSec = now.difference(started).inSeconds;
    if (elapsedSec >= 2) {
      _enqueue({
        'event_name': 'screen_time',
        'screen_name': prev,
        'duration_sec': elapsedSec.clamp(0, 7200),
        'occurred_at': now.toIso8601String(),
      });
    }
  }

  void _enqueue(Map<String, dynamic> event) {
    if (_queue.length >= _maxQueueSize) {
      _queue.removeAt(0);
    }
    _queue.add(event);
    if (_queue.length >= _maxQueueSize) {
      unawaited(flush());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      final now = DateTime.now().toUtc();
      _closeCurrentScreen(now);
      _activeScreenStartedAt = null;
      unawaited(flush());
    } else if (state == AppLifecycleState.resumed && _activeScreen != null) {
      _activeScreenStartedAt = DateTime.now().toUtc();
    }
  }

  Future<void> flush() async {
    if (kIsWeb || _flushing || _queue.isEmpty) return;
    _flushing = true;

    final batch = List<Map<String, dynamic>>.from(_queue);
    _queue.clear();

    try {
      final token = await SessionService.getSessionToken();
      if (token == null || token.isEmpty) {
        return;
      }
      await ApiClient.post(
        '/api/v1/telemetry/batch',
        authenticated: true,
        sessionToken: token,
        body: {'events': batch},
      );
    } catch (_) {
      // Silencioso: nunca interrumpir la UX por telemetría
    } finally {
      _flushing = false;
    }
  }
}
