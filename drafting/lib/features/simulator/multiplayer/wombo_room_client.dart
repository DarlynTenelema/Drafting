import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../core/config/app_config.dart';

/// Estado sincronizado de un jugador remoto dentro de la sala Wombo Combo.
class RemoteRoomPlayer {
  final String slotId;
  final String name;
  final String championId;
  final double x;
  final double y;
  final double fx;
  final double fy;
  final bool isHost;

  const RemoteRoomPlayer({
    required this.slotId,
    required this.name,
    required this.championId,
    required this.x,
    required this.y,
    required this.fx,
    required this.fy,
    required this.isHost,
  });

  factory RemoteRoomPlayer.fromJson(Map<String, dynamic> json) {
    return RemoteRoomPlayer(
      slotId: (json['slotId'] ?? '').toString(),
      name: (json['name'] ?? 'Invocador').toString(),
      championId: (json['championId'] ?? 'malphite').toString(),
      x: (json['x'] as num?)?.toDouble() ?? 0.0,
      y: (json['y'] as num?)?.toDouble() ?? 0.0,
      fx: (json['fx'] as num?)?.toDouble() ?? 1.0,
      fy: (json['fy'] as num?)?.toDouble() ?? 0.0,
      isHost: json['isHost'] == true,
    );
  }
}

enum WomboConnectionStatus {
  disconnected,
  connecting,
  connected,
  error,
}

/// Cliente WebSocket ultraligero (usa `dart:io` WebSocket nativo, 0 dependencias extra)
/// para conectar hasta 5 jugadores en una misma Arena del Maniquí.
class WomboRoomClient {
  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;

  WomboConnectionStatus status = WomboConnectionStatus.disconnected;
  String? roomCode;
  String? selfSlotId;
  String? lastError;

  final void Function(WomboConnectionStatus status, String? error)? onStatusChanged;
  final void Function(
    String selfSlotId,
    List<RemoteRoomPlayer> players,
    bool zeroCooldown,
    bool roomLocked,
  )? onRoomState;
  final void Function(String slotId, double x, double y, double fx, double fy)? onRemoteMove;
  final void Function(
    String slotId,
    int abilityIndex,
    double? x,
    double? y,
    double? fx,
    double? fy,
  )? onRemoteCast;
  final void Function(String slotId, double x, double y)? onRemoteFlash;
  final void Function()? onRemoteResetDummy;
  final void Function(bool enabled)? onRemoteZeroCooldown;

  WomboRoomClient({
    this.onStatusChanged,
    this.onRoomState,
    this.onRemoteMove,
    this.onRemoteCast,
    this.onRemoteFlash,
    this.onRemoteResetDummy,
    this.onRemoteZeroCooldown,
  });

  /// Solicita al backend Go la creación de una sala nueva en memoria y devuelve su código corto.
  static Future<String> createRoom() async {
    final uri = AppConfig.apiUri('/wombo/rooms');
    http.Response? response;
    Object? lastErr;

    // 1 reintento automático para tolerar cold-starts del servidor en Railway
    for (int attempt = 0; attempt < 2; attempt++) {
      try {
        response = await http.post(uri).timeout(const Duration(seconds: 15));
        break;
      } on TimeoutException catch (e) {
        lastErr = e;
      } on SocketException catch (e) {
        lastErr = e;
      }
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    }

    if (response == null) {
      throw Exception('Sin conexión o el servidor tardó demasiado ($lastErr)');
    }
    if (response.statusCode != 200) {
      throw Exception('Error del servidor (${response.statusCode})');
    }
    final Map<String, dynamic> decoded =
        jsonDecode(response.body) as Map<String, dynamic>;
    final String code = (decoded['roomCode'] ?? '').toString().trim();
    if (code.isEmpty) {
      throw Exception('Respuesta inválida del servidor al crear la sala');
    }
    return code;
  }

  int _connectEpoch = 0;

  Future<void> connect({
    required String code,
    required String playerName,
    required String championId,
  }) async {
    await disconnect();
    final int epoch = ++_connectEpoch;
    roomCode = code.trim().toUpperCase();
    _setStatus(WomboConnectionStatus.connecting, null);

    try {
      final Uri uri = AppConfig.wsUri(
        '/ws/wombo/$roomCode',
        queryParameters: {
          'name': playerName,
          'champ': championId,
        },
      );

      final WebSocket ws = await WebSocket.connect(uri.toString())
          .timeout(const Duration(seconds: 8));
      // Si se llamó a disconnect() o a otro connect() mientras esperábamos, cerrar el socket sin fugas.
      if (epoch != _connectEpoch) {
        try {
          await ws.close();
        } catch (_) {}
        return;
      }
      ws.pingInterval = const Duration(seconds: 20);
      _socket = ws;

      _subscription = ws.listen(
        _handleMessage,
        onError: (Object err) {
          if (epoch != _connectEpoch) return;
          _setStatus(WomboConnectionStatus.error, 'Conexión interrumpida');
        },
        onDone: () {
          if (epoch != _connectEpoch) return;
          if (status != WomboConnectionStatus.error) {
            _setStatus(WomboConnectionStatus.disconnected, null);
          }
        },
        cancelOnError: false,
      );

      _setStatus(WomboConnectionStatus.connected, null);
    } catch (e) {
      if (epoch != _connectEpoch) return;
      debugPrint('Error conectando a sala Wombo $roomCode: $e');
      _setStatus(
        WomboConnectionStatus.error,
        'No se pudo conectar a la sala $roomCode',
      );
    }
  }

  void _setStatus(WomboConnectionStatus next, String? err) {
    status = next;
    lastError = err;
    onStatusChanged?.call(next, err);
  }

  void _handleMessage(dynamic raw) {
    if (raw is! String) return;
    try {
      final Map<String, dynamic> msg = jsonDecode(raw) as Map<String, dynamic>;
      final String type = (msg['type'] ?? '').toString();

      switch (type) {
        case 'welcome':
          selfSlotId = (msg['selfSlotId'] ?? '').toString();
          final players = _parsePlayers(msg['players']);
          final zeroCd = msg['zeroCooldown'] == true;
          final locked = msg['locked'] == true;
          if (selfSlotId != null && selfSlotId!.isNotEmpty) {
            onRoomState?.call(selfSlotId!, players, zeroCd, locked);
          }
          break;

        case 'room_state':
          final players = _parsePlayers(msg['players']);
          final zeroCd = msg['zeroCooldown'] == true;
          final locked = msg['locked'] == true;
          if (selfSlotId != null && selfSlotId!.isNotEmpty) {
            onRoomState?.call(selfSlotId!, players, zeroCd, locked);
          }
          break;

        case 'move':
          onRemoteMove?.call(
            (msg['slotId'] ?? '').toString(),
            (msg['x'] as num?)?.toDouble() ?? 0.0,
            (msg['y'] as num?)?.toDouble() ?? 0.0,
            (msg['fx'] as num?)?.toDouble() ?? 1.0,
            (msg['fy'] as num?)?.toDouble() ?? 0.0,
          );
          break;

        case 'cast':
          final int idx = (msg['abilityIndex'] as num?)?.toInt() ??
              (msg['isUltimate'] == true ? 3 : 0);
          onRemoteCast?.call(
            (msg['slotId'] ?? '').toString(),
            idx.clamp(0, 5),
            (msg['x'] as num?)?.toDouble(),
            (msg['y'] as num?)?.toDouble(),
            (msg['fx'] as num?)?.toDouble(),
            (msg['fy'] as num?)?.toDouble(),
          );
          break;

        case 'flash':
          onRemoteFlash?.call(
            (msg['slotId'] ?? '').toString(),
            (msg['x'] as num?)?.toDouble() ?? 0.0,
            (msg['y'] as num?)?.toDouble() ?? 0.0,
          );
          break;

        case 'reset_dummy':
          onRemoteResetDummy?.call();
          break;

        case 'toggle_zero_cd':
          onRemoteZeroCooldown?.call(msg['zeroCooldown'] == true);
          break;

        case 'error':
          _setStatus(
            WomboConnectionStatus.error,
            (msg['error'] ?? 'Error de sala').toString(),
          );
          break;
      }
    } catch (e) {
      debugPrint('Error procesando mensaje WS Wombo: $e');
    }
  }

  List<RemoteRoomPlayer> _parsePlayers(dynamic rawList) {
    if (rawList is! List) return const [];
    return rawList
        .whereType<Map<String, dynamic>>()
        .map(RemoteRoomPlayer.fromJson)
        .toList();
  }

  void _send(Map<String, dynamic> payload) {
    final ws = _socket;
    if (ws == null || ws.readyState != WebSocket.open) return;
    try {
      ws.add(jsonEncode(payload));
    } catch (_) {}
  }

  static double _round1(double v) => (v * 10).round() / 10.0;
  static double _round2(double v) => (v * 100).round() / 100.0;

  void sendMove(double x, double y, double fx, double fy) {
    _send({
      'type': 'move',
      'x': _round1(x),
      'y': _round1(y),
      'fx': _round2(fx),
      'fy': _round2(fy),
    });
  }

  void sendCast({
    required int abilityIndex,
    double? x,
    double? y,
    double? fx,
    double? fy,
  }) {
    final int safeIdx = abilityIndex.clamp(0, 5);
    _send({
      'type': 'cast',
      'abilityIndex': safeIdx,
      'isUltimate': safeIdx == 3,
      if (x != null) 'x': _round1(x),
      if (y != null) 'y': _round1(y),
      if (fx != null) 'fx': _round2(fx),
      if (fy != null) 'fy': _round2(fy),
    });
  }

  void sendFlash(double x, double y) {
    _send({
      'type': 'flash',
      'x': _round1(x),
      'y': _round1(y),
    });
  }

  void sendChangeChampion(String championId) {
    _send({
      'type': 'change_champ',
      'championId': championId,
    });
  }

  void sendResetDummy() {
    _send({'type': 'reset_dummy'});
  }

  void sendToggleZeroCooldown(bool enabled) {
    _send({
      'type': 'toggle_zero_cd',
      'enabled': enabled,
    });
  }

  void sendToggleLock(bool locked) {
    _send({
      'type': 'toggle_lock',
      'enabled': locked,
    });
  }

  Future<void> disconnect() async {
    _connectEpoch++;
    await _subscription?.cancel();
    _subscription = null;
    try {
      await _socket?.close();
    } catch (_) {}
    _socket = null;
    status = WomboConnectionStatus.disconnected;
  }
}
