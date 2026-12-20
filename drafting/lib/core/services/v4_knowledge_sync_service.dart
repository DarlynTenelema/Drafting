import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import 'native_service.dart';

/// Sincronizador OTA en disco para el árbol de conocimiento V4 (`website/data/v4/`).
///
/// Características clave:
///  - Guarda todos los archivos en `filesDir/v4_knowledge/` (compartido entre Flutter y Android Kotlin),
///    nunca en `SharedPreferences`, evitando lag por JSONs grandes.
///  - Chequea `manifest.json` (~2 KB) y descarga ÚNICAMENTE los archivos cuyo `sha256` cambió
///    (incluyendo `vision/wr_champ_embeddings.bin` para bans/hovers de campeones nuevos).
///  - Pre-descarga en disco cualquier ícono nuevo declarado en `media.icon_url` para uso 100% offline.
///  - Escritura atómica (`.tmp` -> rename) para nunca corromper la base local si se corta internet.
class V4KnowledgeSyncService {
  V4KnowledgeSyncService._();
  static final V4KnowledgeSyncService instance = V4KnowledgeSyncService._();

  static const String _lastCheckMsKey = 'v4_knowledge_last_check_ms';
  static const Duration _checkInterval = Duration(hours: 6);

  final ValueNotifier<int> syncRevision = ValueNotifier<int>(0);

  String? _rootDirPath;
  bool _syncInFlight = false;
  String _activePatch = '';
  Map<String, dynamic>? _localManifest;

  String get activePatch => _activePatch;
  String? get rootDirPath => _rootDirPath;

  Future<String?> ensureRootDir() async {
    if (_rootDirPath != null && _rootDirPath!.isNotEmpty) {
      return _rootDirPath;
    }
    final dir = await NativeService.getV4KnowledgeDir();
    if (dir != null && dir.isNotEmpty) {
      _rootDirPath = dir;
      await _loadLocalManifest();
    }
    return _rootDirPath;
  }

  Future<void> _loadLocalManifest() async {
    final root = _rootDirPath;
    if (root == null) return;
    try {
      final f = File('$root/manifest.json');
      if (await f.exists()) {
        final raw = await f.readAsString();
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        _localManifest = decoded;
        _activePatch = (decoded['patch'] ?? '').toString();
      }
    } catch (_) {}
  }

  /// Devuelve el archivo local de un ícono V4 pre-descargado en disco (0 ms, 100% offline).
  File? localIconFileSync(String category, String slug) {
    final root = _rootDirPath;
    if (root == null || root.isEmpty || slug.isEmpty) return null;
    for (final ext in const ['webp', 'png', 'jpg']) {
      final f = File('$root/icons/$category/$slug.$ext');
      if (f.existsSync() && f.lengthSync() > 16) {
        return f;
      }
    }
    return null;
  }

  /// Lee un archivo JSON del árbol V4 local si ya fue sincronizado.
  Future<Map<String, dynamic>?> readLocalJson(String relPath) async {
    final root = await ensureRootDir();
    if (root == null) return null;
    try {
      final f = File('$root/$relPath');
      if (!await f.exists()) return null;
      return jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Dispara una sincronización OTA si ha pasado el intervalo o si `force == true`.
  Future<bool> syncIfDue({bool force = false}) async {
    if (_syncInFlight) return false;
    final root = await ensureRootDir();
    if (root == null || root.isEmpty) return false;

    try {
      final prefs = await SharedPreferences.getInstance();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final lastMs = prefs.getInt(_lastCheckMsKey) ?? 0;
      if (!force &&
          _localManifest != null &&
          nowMs - lastMs < _checkInterval.inMilliseconds) {
        return false;
      }

      _syncInFlight = true;
      await prefs.setInt(_lastCheckMsKey, nowMs);

      for (final baseUrl in AppConfig.v4DataCandidateBaseUrls) {
        final ok = await _trySyncFromBaseUrl(root, baseUrl);
        if (ok) {
          return true;
        }
      }
    } catch (e) {
      debugPrint('[V4Sync] Error general: $e');
    } finally {
      _syncInFlight = false;
    }
    return false;
  }

  Future<bool> _trySyncFromBaseUrl(String root, String baseUrl) async {
    try {
      final manifestUri = Uri.parse('$baseUrl/manifest.json');
      final res = await http.get(manifestUri).timeout(const Duration(seconds: 6));
      if (res.statusCode != 200 || res.body.length < 40) {
        return false;
      }

      final remoteManifest = jsonDecode(res.body) as Map<String, dynamic>;
      final remoteFiles =
          (remoteManifest['files'] as Map<String, dynamic>?) ?? const {};
      if (remoteFiles.isEmpty) return false;

      final localFiles =
          (_localManifest?['files'] as Map<String, dynamic>?) ?? const {};

      int updatedCount = 0;
      for (final entry in remoteFiles.entries) {
        final relPath = entry.key;
        final meta = entry.value as Map<String, dynamic>? ?? const {};
        final remoteSha = (meta['sha256'] ?? '').toString();
        final localMeta = localFiles[relPath] as Map<String, dynamic>?;
        final localSha = (localMeta?['sha256'] ?? '').toString();
        final targetFile = File('$root/$relPath');

        if (remoteSha.isNotEmpty &&
            remoteSha == localSha &&
            await targetFile.exists() &&
            await targetFile.length() > 0) {
          continue;
        }

        final fileUri = Uri.parse('$baseUrl/$relPath');
        final fileRes =
            await http.get(fileUri).timeout(const Duration(seconds: 12));
        if (fileRes.statusCode != 200 || fileRes.bodyBytes.isEmpty) {
          debugPrint('[V4Sync] Falló descarga de $relPath (${fileRes.statusCode})');
          return false;
        }

        await _atomicWriteBytes(targetFile, fileRes.bodyBytes);
        updatedCount++;
      }

      // Guardar manifest.json solo cuando TODOS los archivos delta bajaron íntegros
      await _atomicWriteBytes(
        File('$root/manifest.json'),
        utf8.encode(res.body),
      );
      _localManifest = remoteManifest;
      _activePatch = (remoteManifest['patch'] ?? '').toString();

      // Pre-descargar íconos nuevos declarados en media.icon_url (para uso 100% offline)
      final newIcons = await _prefetchDeclaredIcons(root, baseUrl);

      if (updatedCount > 0 || newIcons > 0) {
        await NativeService.reloadV4Knowledge();
        syncRevision.value++;
        debugPrint(
          '[V4Sync] Sincronizado parche $_activePatch ($updatedCount archivos, $newIcons íconos nuevos) desde $baseUrl',
        );
      }
      return true;
    } catch (e) {
      debugPrint('[V4Sync] Origen $baseUrl no disponible: $e');
      return false;
    }
  }

  Future<int> _prefetchDeclaredIcons(String root, String baseUrl) async {
    int downloaded = 0;
    try {
      final champsDoc = await readLocalJson('champions/index.json');
      final champs = (champsDoc?['champions'] as Map<String, dynamic>?) ?? const {};
      for (final entry in champs.values) {
        if (entry is! Map<String, dynamic>) continue;
        final media = entry['media'] as Map<String, dynamic>?;
        final slug = (media?['asset_slug'] ?? entry['id'] ?? '').toString();
        final iconUrl = (media?['icon_url'] ?? '').toString().trim();
        if (slug.isEmpty || iconUrl.isEmpty) continue;
        if (localIconFileSync('champions', slug) != null) continue;
        if (await _downloadIcon(root, baseUrl, 'champions', slug, iconUrl)) {
          downloaded++;
        }
      }
    } catch (_) {}
    return downloaded;
  }

  Future<bool> _downloadIcon(
    String root,
    String baseUrl,
    String category,
    String slug,
    String iconUrl,
  ) async {
    try {
      final resolved = iconUrl.startsWith('http')
          ? iconUrl
          : '$baseUrl/${iconUrl.replaceFirst(RegExp(r'^/+'), '')}';
      final ext = resolved.toLowerCase().endsWith('.png')
          ? 'png'
          : (resolved.toLowerCase().endsWith('.jpg') ? 'jpg' : 'webp');
      final res =
          await http.get(Uri.parse(resolved)).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200 && res.bodyBytes.length > 16) {
        await _atomicWriteBytes(
          File('$root/icons/$category/$slug.$ext'),
          res.bodyBytes,
        );
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<void> _atomicWriteBytes(File target, List<int> bytes) async {
    await target.parent.create(recursive: true);
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    if (await target.exists()) {
      await target.delete();
    }
    await tmp.rename(target.path);
  }
}
