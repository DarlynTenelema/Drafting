import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/api_client.dart';
import '../core/services/language_service.dart';
import '../shared/utils/app_snackbar.dart';
import '../theme/app_theme.dart';

class CoachStatSlotDef {
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;

  const CoachStatSlotDef({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
  });
}

/// Sub-pantalla dentro del Chat Coach donde el usuario sube hasta 10 capturas de sus estadísticas
/// (con bloqueo de 7 días por campo) para que Gemini 2.5 Flash genere su Perfil y Memoria Compacta
/// que luego usa Aureon Local de forma 100% ilimitada.
class CoachProfileScreen extends StatefulWidget {
  const CoachProfileScreen({super.key});

  static const String prefsMemoryKey = 'aureon_player_local_memory_v1';
  static const String prefsSummaryKey = 'aureon_player_visible_summary_v1';
  static const String prefsLockedKey = 'aureon_player_slots_locked_v1';

  static const List<CoachStatSlotDef> allSlots = [
    CoachStatSlotDef(id: 'slot_1', title: 'Captura 1', subtitle: 'Sube cualquier estadística', icon: Icons.add_photo_alternate_rounded),
    CoachStatSlotDef(id: 'slot_2', title: 'Captura 2', subtitle: 'Sube cualquier estadística', icon: Icons.add_photo_alternate_rounded),
    CoachStatSlotDef(id: 'slot_3', title: 'Captura 3', subtitle: 'Sube cualquier estadística', icon: Icons.add_photo_alternate_rounded),
    CoachStatSlotDef(id: 'slot_4', title: 'Captura 4', subtitle: 'Sube cualquier estadística', icon: Icons.add_photo_alternate_rounded),
    CoachStatSlotDef(id: 'slot_5', title: 'Captura 5', subtitle: 'Sube cualquier estadística', icon: Icons.add_photo_alternate_rounded),
    CoachStatSlotDef(id: 'slot_6', title: 'Captura 6', subtitle: 'Sube cualquier estadística', icon: Icons.add_photo_alternate_rounded),
    CoachStatSlotDef(id: 'slot_7', title: 'Captura 7', subtitle: 'Sube cualquier estadística', icon: Icons.add_photo_alternate_rounded),
    CoachStatSlotDef(id: 'slot_8', title: 'Captura 8', subtitle: 'Sube cualquier estadística', icon: Icons.add_photo_alternate_rounded),
    CoachStatSlotDef(id: 'slot_9', title: 'Captura 9', subtitle: 'Sube cualquier estadística', icon: Icons.add_photo_alternate_rounded),
    CoachStatSlotDef(id: 'slot_10', title: 'Captura 10', subtitle: 'Sube cualquier estadística', icon: Icons.add_photo_alternate_rounded),
  ];

  @override
  State<CoachProfileScreen> createState() => _CoachProfileScreenState();
}

class _CoachProfileScreenState extends State<CoachProfileScreen> {
  final ImagePicker _picker = ImagePicker();
  final Map<String, File> _pendingFiles = {};
  Map<String, DateTime> _lockedUntil = {};
  String _visibleSummary = '';
  String _localAiMemory = '';
  bool _loadingRemote = true;
  bool _isAnalyzing = false;

  @override
  void initState() {
    super.initState();
    _loadCachedThenSync();
  }

  Future<void> _loadCachedThenSync() async {
    final prefs = await SharedPreferences.getInstance();
    final cachedSummary = prefs.getString(CoachProfileScreen.prefsSummaryKey) ?? '';
    final cachedMemory = prefs.getString(CoachProfileScreen.prefsMemoryKey) ?? '';
    final cachedLockedRaw = prefs.getString(CoachProfileScreen.prefsLockedKey);
    final cachedLocked = _parseLockedMap(cachedLockedRaw);

    if (mounted) {
      setState(() {
        _visibleSummary = cachedSummary;
        _localAiMemory = cachedMemory;
        _lockedUntil = cachedLocked;
      });
    }

    try {
      final res = await ApiClient.get('/api/v1/coach/profile', authenticated: true);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final summary = (data['visible_summary'] ?? '').toString().trim();
        final memory = (data['local_ai_memory'] ?? '').toString().trim();
        final lockedObj = data['slots_locked_until'] as Map<String, dynamic>? ?? {};
        final parsedLocked = <String, DateTime>{};
        lockedObj.forEach((k, v) {
          final dt = DateTime.tryParse(v.toString());
          if (dt != null && dt.isAfter(DateTime.now().toUtc())) {
            parsedLocked[k] = dt;
          }
        });

        await _persistLocally(summary, memory, parsedLocked);
        if (mounted) {
          setState(() {
            _visibleSummary = summary;
            _localAiMemory = memory;
            _lockedUntil = parsedLocked;
          });
        }
      }
    } catch (_) {
      // Si está offline, conserva la caché local
    } finally {
      if (mounted) setState(() => _loadingRemote = false);
    }
  }

  Map<String, DateTime> _parseLockedMap(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final out = <String, DateTime>{};
      final now = DateTime.now().toUtc();
      map.forEach((k, v) {
        final dt = DateTime.tryParse(v.toString());
        if (dt != null && dt.isAfter(now)) out[k] = dt;
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<void> _persistLocally(
    String summary,
    String memory,
    Map<String, DateTime> locked,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(CoachProfileScreen.prefsSummaryKey, summary);
    await prefs.setString(CoachProfileScreen.prefsMemoryKey, memory);
    final strMap = locked.map((k, v) => MapEntry(k, v.toUtc().toIso8601String()));
    await prefs.setString(CoachProfileScreen.prefsLockedKey, jsonEncode(strMap));
  }

  DateTime? _lockForSlot(String slotId) {
    final dt = _lockedUntil[slotId];
    if (dt == null) return null;
    if (dt.isBefore(DateTime.now().toUtc())) return null;
    return dt;
  }

  String _formatRemaining(DateTime unlockAt) {
    final diff = unlockAt.difference(DateTime.now().toUtc());
    if (diff.isNegative) return 'Disponible';
    final days = diff.inDays;
    final hours = diff.inHours % 24;
    if (days > 0) return '${days}d ${hours}h';
    final mins = diff.inMinutes % 60;
    return '${hours}h ${mins}m';
  }

  Future<void> _pickImageForSlot(CoachStatSlotDef slot) async {
    if (_isAnalyzing) return;
    final lock = _lockForSlot(slot.id);
    if (lock != null) {
      AppSnackBar.showError(
        context,
        'Este campo se desbloquea en ${_formatRemaining(lock)} (1 cambio cada 7 días).',
      );
      return;
    }

    HapticFeedback.selectionClick();
    try {
      final XFile? picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1280,
        imageQuality: 78,
      );
      if (picked == null) return;
      if (mounted) {
        setState(() {
          _pendingFiles[slot.id] = File(picked.path);
        });
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, 'No se pudo abrir la galería: $e');
      }
    }
  }

  Future<void> _analyzeSelectedSlots() async {
    if (_isAnalyzing || _pendingFiles.isEmpty) return;
    HapticFeedback.mediumImpact();
    setState(() => _isAnalyzing = true);

    try {
      final slotsPayload = <Map<String, String>>[];
      for (final entry in _pendingFiles.entries) {
        final bytes = await entry.value.readAsBytes();
        slotsPayload.add({
          'slot_id': entry.key,
          'image_base64': base64Encode(bytes),
        });
      }

      final res = await ApiClient.post(
        '/api/v1/coach/analyze-profile',
        authenticated: true,
        body: {
          'slots': slotsPayload,
          'language': LanguageService.instance.currentLanguage,
        },
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final summary = (data['visible_summary'] ?? '').toString().trim();
        final memory = (data['local_ai_memory'] ?? '').toString().trim();
        final lockedObj = data['slots_locked_until'] as Map<String, dynamic>? ?? {};
        final parsedLocked = <String, DateTime>{};
        lockedObj.forEach((k, v) {
          final dt = DateTime.tryParse(v.toString());
          if (dt != null && dt.isAfter(DateTime.now().toUtc())) {
            parsedLocked[k] = dt;
          }
        });

        await _persistLocally(summary, memory, parsedLocked);
        if (mounted) {
          setState(() {
            _visibleSummary = summary;
            _localAiMemory = memory;
            _lockedUntil = parsedLocked;
            _pendingFiles.clear();
          });
          AppSnackBar.showSuccess(
            context,
            '¡Estadísticas analizadas! Aureon Local ya tiene tu contexto actualizado.',
          );
        }
      } else if (res.statusCode == 429) {
        if (mounted) {
          AppSnackBar.showError(context, res.body.trim().isNotEmpty ? res.body.trim() : 'Campo bloqueado por 7 días.');
        }
      } else {
        if (mounted) {
          AppSnackBar.showError(context, 'Error analizando perfil (${res.statusCode}): ${res.body}');
        }
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.showError(context, 'Error de conexión: $e');
      }
    } finally {
      if (mounted) setState(() => _isAnalyzing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pendingCount = _pendingFiles.length;

    return Scaffold(
      backgroundColor: AppTheme.darkScaffold,
      appBar: AppBar(
        backgroundColor: AppTheme.deepDarkBg,
        elevation: 0,
        title: Text(
          'Entrenar a Aureon',
          style: AppTypography.display(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        actions: [
          if (_localAiMemory.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.hextechEmerald.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTheme.hextechEmerald.withValues(alpha: 0.5)),
                  ),
                  child: Text(
                    'Memoria activa ✓',
                    style: AppTypography.body(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.hextechEmerald,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(gradient: AppTheme.screenBackgroundGradient),
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                children: [
                  // Info banner sobre restricción de 7 días y chat ilimitado
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.hextechPurple.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.hextechPurple.withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.auto_awesome, color: AppTheme.hextechPurple, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Sube hasta 10 capturas de Wild Rift en cualquier orden (perfil, campeones, partidas, objetos, daño o runas). El sistema detecta automáticamente qué es cada foto y entrena a Aureon para chatear contigo de forma ilimitada. Cada espacio se renueva cada 7 días.',
                            style: AppTypography.body(fontSize: 12, color: Colors.white.withValues(alpha: 0.88)),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Diagnóstico actual guardado
                  if (_visibleSummary.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTheme.cardDark.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTheme.hextechGold.withValues(alpha: 0.45)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.analytics_rounded, color: AppTheme.hextechGold, size: 18),
                              const SizedBox(width: 8),
                              Text(
                                'TU DIAGNÓSTICO ACTUAL',
                                style: AppTypography.display(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.hextechGold,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _visibleSummary,
                            style: AppTypography.body(fontSize: 12.5, color: Colors.white.withValues(alpha: 0.92)),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '10 ESPACIOS LIBRES (SIN ORDEN)',
                        style: AppTypography.display(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.hextechCyan,
                        ),
                      ),
                      if (_loadingRemote)
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.hextechCyan),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Grilla 2x5 de los 10 campos
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: CoachProfileScreen.allSlots.length,
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: 1.18,
                    ),
                    itemBuilder: (context, idx) {
                      final slot = CoachProfileScreen.allSlots[idx];
                      final lock = _lockForSlot(slot.id);
                      final pendingFile = _pendingFiles[slot.id];
                      final isLocked = lock != null;

                      return InkWell(
                        onTap: () => _pickImageForSlot(slot),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isLocked
                                ? Colors.white.withValues(alpha: 0.04)
                                : pendingFile != null
                                    ? AppTheme.hextechCyan.withValues(alpha: 0.14)
                                    : AppTheme.cardDark.withValues(alpha: 0.88),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isLocked
                                  ? Colors.white12
                                  : pendingFile != null
                                      ? AppTheme.hextechCyan
                                      : Colors.white.withValues(alpha: 0.12),
                              width: pendingFile != null ? 1.5 : 1.0,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    isLocked ? Icons.lock_clock_rounded : slot.icon,
                                    size: 18,
                                    color: isLocked
                                        ? Colors.white38
                                        : pendingFile != null
                                            ? AppTheme.hextechCyan
                                            : AppTheme.hextechGold,
                                  ),
                                  const Spacer(),
                                  if (pendingFile != null)
                                    GestureDetector(
                                      onTap: () => setState(() => _pendingFiles.remove(slot.id)),
                                      child: const Icon(Icons.close_rounded, size: 18, color: Colors.white70),
                                    )
                                  else if (isLocked)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.amber.withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        _formatRemaining(lock),
                                        style: AppTypography.body(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.amberAccent,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              if (pendingFile != null)
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.file(
                                      pendingFile,
                                      width: double.infinity,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                )
                              else ...[
                                Text(
                                  slot.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.display(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: isLocked ? Colors.white54 : Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  isLocked ? 'Actualizado · espera 7 días' : slot.subtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.body(
                                    fontSize: 10,
                                    color: isLocked ? Colors.white38 : Colors.white60,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),

            // Botón inferior fijo para analizar las fotos seleccionadas
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: (pendingCount == 0 || _isAnalyzing) ? null : _analyzeSelectedSlots,
                    icon: _isAnalyzing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                          )
                        : const Icon(Icons.auto_awesome_rounded, size: 19),
                    label: Text(
                      _isAnalyzing
                          ? 'Analizando con Gemini...'
                          : pendingCount == 0
                              ? 'Selecciona al menos 1 campo disponible'
                              : 'Analizar $pendingCount captura${pendingCount > 1 ? 's' : ''} y guardar perfil',
                      style: AppTypography.display(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.black,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.hextechGold,
                      disabledBackgroundColor: Colors.white12,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
