import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import 'reels_service.dart';

/// Estadísticas actuales del caché offline de Reels.
class ReelsOfflineStats {
  final int cachedCount;
  final int totalBytes;
  final int maxVideos;
  final int maxBytes;

  const ReelsOfflineStats({
    required this.cachedCount,
    required this.totalBytes,
    required this.maxVideos,
    required this.maxBytes,
  });

  double get totalMb => totalBytes / (1024 * 1024);
  double get maxMb => maxBytes / (1024 * 1024);
}

class _CachedReelEntry {
  final String id;
  final String fileName;
  final int sizeBytes;
  final int cachedAtMs;
  final Map<String, dynamic> reelJson;

  _CachedReelEntry({
    required this.id,
    required this.fileName,
    required this.sizeBytes,
    required this.cachedAtMs,
    required this.reelJson,
  });

  factory _CachedReelEntry.fromJson(Map<String, dynamic> json) {
    return _CachedReelEntry(
      id: (json['id'] ?? '').toString(),
      fileName: (json['file_name'] ?? '').toString(),
      sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
      cachedAtMs: (json['cached_at_ms'] as num?)?.toInt() ?? 0,
      reelJson: (json['reel'] is Map<String, dynamic>)
          ? Map<String, dynamic>.from(json['reel'] as Map<String, dynamic>)
          : <String, dynamic>{},
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'file_name': fileName,
        'size_bytes': sizeBytes,
        'cached_at_ms': cachedAtMs,
        'reel': reelJson,
      };
}

/// Gestor de caché offline FIFO (First-In, First-Out) para Reels — Exclusivo Drafting Pass.
///
/// Métrica sana de almacenamiento:
///  - Máximo 100 videos almacenados localmente.
///  - Techo duro de seguridad de 400 MB para no llenar teléfonos de gama media.
///  - Cuando entra un video nuevo y se supera cualquiera de los dos límites,
///    se elimina automáticamente el video más viejo del disco y del índice.
class ReelsOfflineCacheService {
  ReelsOfflineCacheService._();
  static final ReelsOfflineCacheService instance = ReelsOfflineCacheService._();

  static const int maxCachedVideos = 100;
  static const int maxCacheBytes = 400 * 1024 * 1024; // 400 MB
  static const String _prefOfflineEnabled = 'reels_offline_enabled';

  final List<_CachedReelEntry> _entries = [];
  final List<ReelModel> _downloadQueue = [];
  final Set<String> _queuedOrActiveIds = {};

  bool _initialized = false;
  bool _isDownloading = false;
  Directory? _cacheDir;

  Future<Directory> _ensureCacheDir() async {
    if (_cacheDir != null && await _cacheDir!.exists()) {
      return _cacheDir!;
    }
    final dir = Directory('${Directory.systemTemp.path}/drafting_reels_offline');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cacheDir = dir;
    return dir;
  }

  File _indexFile(Directory dir) => File('${dir.path}/index.json');

  String _safeFileName(String reelId) {
    final cleaned = reelId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    return '${cleaned.isEmpty ? DateTime.now().millisecondsSinceEpoch : cleaned}.mp4';
  }

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final dir = await _ensureCacheDir();
      final idxFile = _indexFile(dir);
      if (await idxFile.exists()) {
        final raw = await idxFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _entries.clear();
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              final entry = _CachedReelEntry.fromJson(item);
              final videoFile = File('${dir.path}/${entry.fileName}');
              if (entry.id.isNotEmpty && await videoFile.exists()) {
                _entries.add(entry);
              }
            }
          }
          _entries.sort((a, b) => a.cachedAtMs.compareTo(b.cachedAtMs));
        }
      }
      await _enforceLimits();
    } catch (e) {
      debugPrint('[ReelsOfflineCache] Error inicializando índice: $e');
    }
  }

  /// Verifica si el usuario tiene Drafting Pass activo (funciona 100% offline vía SharedPreferences).
  /// Durante el lanzamiento MVP libre (`!AppConfig.enablePaymentPlans`), el acceso es gratuito.
  Future<bool> hasActivePass() async {
    if (!AppConfig.enablePaymentPlans) return true;
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('has_active_pass') == true ||
        prefs.getBool('is_subscribed') == true;
  }

  Future<bool> isOfflineCachingEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefOfflineEnabled) ?? true;
  }

  Future<void> setOfflineCachingEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefOfflineEnabled, enabled);
    if (!enabled) {
      _downloadQueue.clear();
      _queuedOrActiveIds.clear();
    }
  }

  /// Devuelve el archivo MP4 local si el Reel ya está en caché (reproducción instantánea).
  Future<File?> getLocalVideoFile(String reelId) async {
    await initialize();
    final dir = await _ensureCacheDir();
    for (final entry in _entries) {
      if (entry.id == reelId) {
        final f = File('${dir.path}/${entry.fileName}');
        if (await f.exists()) {
          return f;
        }
      }
    }
    return null;
  }

  /// Devuelve el feed completo guardado en disco (ordenado del más nuevo al más viejo).
  Future<List<ReelModel>> loadOfflineFeed() async {
    await initialize();
    final dir = await _ensureCacheDir();
    final valid = <ReelModel>[];
    for (final entry in _entries.reversed) {
      final f = File('${dir.path}/${entry.fileName}');
      if (await f.exists() && entry.reelJson.isNotEmpty) {
        try {
          valid.add(ReelModel.fromJson(entry.reelJson));
        } catch (_) {}
      }
    }
    return valid;
  }

  /// Encola un Reel para descargarse en segundo plano si el usuario tiene Drafting Pass activo.
  Future<void> enqueueReelForCache(ReelModel reel) async {
    if (reel.id.isEmpty || reel.videoUrl.isEmpty) return;
    if (!await hasActivePass()) return;
    if (!await isOfflineCachingEnabled()) return;

    await initialize();
    if (_entries.any((e) => e.id == reel.id)) return;
    if (_queuedOrActiveIds.contains(reel.id)) return;

    _queuedOrActiveIds.add(reel.id);
    _downloadQueue.add(reel);
    _pumpQueue();
  }

  /// Encola varios Reels del feed reciente (limitado a un lote ligero para no saturar la red).
  Future<void> enqueueBatch(List<ReelModel> reels, {int maxBatch = 8}) async {
    if (reels.isEmpty) return;
    if (!await hasActivePass()) return;
    if (!await isOfflineCachingEnabled()) return;

    int count = 0;
    for (final reel in reels) {
      if (count >= maxBatch) break;
      await enqueueReelForCache(reel);
      count++;
    }
  }

  Future<void> _pumpQueue() async {
    if (_isDownloading || _downloadQueue.isEmpty) return;
    _isDownloading = true;

    while (_downloadQueue.isNotEmpty) {
      final reel = _downloadQueue.removeAt(0);
      try {
        if (!await isOfflineCachingEnabled() || !await hasActivePass()) {
          _queuedOrActiveIds.remove(reel.id);
          continue;
        }
        await _downloadSingleReel(reel);
      } catch (e) {
        debugPrint('[ReelsOfflineCache] Falló descarga offline de ${reel.id}: $e');
      } finally {
        _queuedOrActiveIds.remove(reel.id);
      }
    }

    _isDownloading = false;
  }

  Future<void> _downloadSingleReel(ReelModel reel) async {
    final dir = await _ensureCacheDir();
    final fileName = _safeFileName(reel.id);
    final finalFile = File('${dir.path}/$fileName');
    final tempFile = File('${dir.path}/$fileName.tmp');

    if (await finalFile.exists()) {
      return;
    }

    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(reel.videoUrl));
      final response = await client.send(request).timeout(const Duration(seconds: 25));
      if (response.statusCode != 200) return;

      final sink = tempFile.openWrite();
      int totalBytes = 0;
      await for (final chunk in response.stream) {
        totalBytes += chunk.length;
        // Protección: ignorar archivos anómalos > 25 MB
        if (totalBytes > 25 * 1024 * 1024) {
          await sink.close();
          if (await tempFile.exists()) await tempFile.delete();
          return;
        }
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();

      if (totalBytes <= 0) {
        if (await tempFile.exists()) await tempFile.delete();
        return;
      }

      await tempFile.rename(finalFile.path);

      _entries.removeWhere((e) => e.id == reel.id);
      _entries.add(
        _CachedReelEntry(
          id: reel.id,
          fileName: fileName,
          sizeBytes: totalBytes,
          cachedAtMs: DateTime.now().millisecondsSinceEpoch,
          reelJson: reel.toJson(),
        ),
      );

      await _enforceLimits();
      await _persistIndex();
    } finally {
      client.close();
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
    }
  }

  /// Aplica rotación FIFO: si se exceden 100 videos o 400 MB, elimina los videos más viejos.
  Future<void> _enforceLimits() async {
    final dir = await _ensureCacheDir();
    int totalBytes = _entries.fold<int>(0, (acc, e) => acc + e.sizeBytes);
    bool removedAny = false;

    while (_entries.length > maxCachedVideos ||
        (totalBytes > maxCacheBytes && _entries.length > 1)) {
      final oldest = _entries.removeAt(0);
      totalBytes -= oldest.sizeBytes;
      removedAny = true;
      try {
        final f = File('${dir.path}/${oldest.fileName}');
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }

    if (removedAny) {
      await _persistIndex();
    }
  }

  Future<void> _persistIndex() async {
    try {
      final dir = await _ensureCacheDir();
      final idxFile = _indexFile(dir);
      final encoded = jsonEncode(_entries.map((e) => e.toJson()).toList());
      await idxFile.writeAsString(encoded, flush: true);
    } catch (e) {
      debugPrint('[ReelsOfflineCache] Error guardando index.json: $e');
    }
  }

  Future<ReelsOfflineStats> getStats() async {
    await initialize();
    final totalBytes = _entries.fold<int>(0, (acc, e) => acc + e.sizeBytes);
    return ReelsOfflineStats(
      cachedCount: _entries.length,
      totalBytes: totalBytes,
      maxVideos: maxCachedVideos,
      maxBytes: maxCacheBytes,
    );
  }

  Future<void> clearCache() async {
    _downloadQueue.clear();
    _queuedOrActiveIds.clear();
    _entries.clear();
    try {
      final dir = await _ensureCacheDir();
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          try {
            await entity.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (e) {
      debugPrint('[ReelsOfflineCache] Error limpiando caché: $e');
    }
  }
}
