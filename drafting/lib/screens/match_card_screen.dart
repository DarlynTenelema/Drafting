import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../core/services/api_client.dart';
import '../core/services/language_service.dart';
import '../core/services/native_service.dart';
import '../shared/utils/app_snackbar.dart';
import '../shared/widgets/notification_permission_dialog.dart';
import '../theme/app_theme.dart';

/// Pantalla MVP ultra-sencilla:
/// 1 toque para elegir captura -> IA valida y analiza -> Tarjeta con SplashArt lista para compartir.
class MatchCardScreen extends StatefulWidget {
  final String? fallbackChampionSlug;
  final VoidCallback? onOpenStore;

  const MatchCardScreen({
    super.key,
    this.fallbackChampionSlug,
    this.onOpenStore,
  });

  @override
  State<MatchCardScreen> createState() => _MatchCardScreenState();
}

class _MatchCardScreenState extends State<MatchCardScreen> {
  final ImagePicker _picker = ImagePicker();
  final GlobalKey _cardBoundaryKey = GlobalKey();

  bool _loadingQuota = true;
  bool _analyzing = false;
  bool _sharing = false;

  int _remaining = 3;
  int _dailyLimit = 3;
  bool _isPro = false;

  String? _errorMessage;
  bool _limitReached = false;
  Map<String, dynamic>? _cardData;

  @override
  void initState() {
    super.initState();
    _loadQuota();
  }

  Future<void> _loadQuota() async {
    try {
      final res = await ApiClient.get('/match-card/quota', authenticated: true);
      if (res.statusCode == 200) {
        final data = ApiClient.decodeJsonMap(res);
        if (!mounted) return;
        setState(() {
          _remaining = (data['remaining'] as num?)?.toInt() ?? 3;
          _dailyLimit = (data['daily_limit'] as num?)?.toInt() ?? 3;
          _isPro = data['is_pro'] == true;
          _limitReached = _remaining <= 0;
          _loadingQuota = false;
        });
        return;
      }
    } catch (_) {}
    if (mounted) {
      setState(() => _loadingQuota = false);
    }
  }

  Future<void> _pickAndAnalyze() async {
    if (_analyzing) return;

    final XFile? picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1280,
      maxHeight: 1280,
      imageQuality: 78,
    );
    if (picked == null) return;

    setState(() {
      _analyzing = true;
      _errorMessage = null;
      _limitReached = false;
    });

    try {
      final bytes = await picked.readAsBytes();
      final b64 = base64Encode(bytes);
      final lower = picked.name.toLowerCase();
      final mime = lower.endsWith('.png') ? 'image/png' : 'image/jpeg';

      final res = await ApiClient.post(
        '/match-card/analyze',
        authenticated: true,
        body: {
          'image_base64': b64,
          'mime_type': mime,
          'language': LanguageService.instance.currentLanguage,
        },
      );

      final data = ApiClient.decodeJsonMap(res);

      if (res.statusCode == 200 && data['valid'] == true && data['card'] is Map) {
        if (!mounted) return;
        setState(() {
          _cardData = Map<String, dynamic>.from(data['card'] as Map);
          _remaining = (data['remaining'] as num?)?.toInt() ?? _remaining;
          _dailyLimit = (data['daily_limit'] as num?)?.toInt() ?? _dailyLimit;
          _isPro = data['is_pro'] == true;
          _limitReached = _remaining <= 0;
          _analyzing = false;
        });

        // Pedir permiso amigable de notificaciones justo tras el momento de valor
        Future.delayed(const Duration(milliseconds: 900), () {
          if (mounted) {
            NotificationPermissionDialog.maybePrompt(context);
          }
        });
        return;
      }

      if (res.statusCode == 429 || data['limit_hit'] == true) {
        if (!mounted) return;
        setState(() {
          _limitReached = true;
          _remaining = 0;
          _errorMessage = (data['error'] ?? 'Ya usaste tus 3 análisis de hoy.').toString();
          _analyzing = false;
        });
        return;
      }

      if (!mounted) return;
      setState(() {
        _errorMessage = (data['error'] ?? 'No se pudo reconocer la imagen').toString();
        _analyzing = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _analyzing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'No se pudo reconocer la imagen';
        _analyzing = false;
      });
    }
  }

  Future<void> _shareCard() async {
    if (_sharing || _cardData == null) return;
    setState(() => _sharing = true);
    try {
      await Future.delayed(const Duration(milliseconds: 50));
      final boundary = _cardBoundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        throw Exception('Card not ready');
      }
      final ui.Image image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw Exception('PNG encoding failed');
      }
      final pngBytes = byteData.buffer.asUint8List();
      final ok = await NativeService.shareImageBytes(
        bytes: pngBytes,
        caption: 'Mi análisis de Wild Rift en Drafting',
      );
      if (!ok && mounted) {
        AppSnackBar.showError(context, 'No se pudo abrir el menú para compartir.');
      }
    } catch (_) {
      if (mounted) {
        AppSnackBar.showError(context, 'No se pudo generar la imagen para compartir.');
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Color _gradeColor(String grade) {
    switch (grade.toUpperCase()) {
      case 'S+':
      case 'S':
        return AppTheme.hextechGold;
      case 'A':
        return AppTheme.hextechCyan;
      case 'B':
        return AppTheme.hextechEmerald;
      default:
        return AppTheme.hextechCrimson;
    }
  }

  String _normalizeChampionAssetSlug(String raw) {
    final cleaned = raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    switch (cleaned) {
      case 'masteryi':
        return 'maestroyi';
      case 'nunu':
      case 'nunuwillump':
      case 'nunuandwillump':
        return 'nunuywillump';
      case 'monkeyking':
        return 'wukong';
      default:
        return cleaned;
    }
  }

  String _resolveSplashAsset() {
    final slug = _normalizeChampionAssetSlug(
      (_cardData?['player_champion_slug'] ?? '').toString(),
    );
    if (slug.isNotEmpty) {
      return 'assets/champions/$slug.webp';
    }
    final fallback = _normalizeChampionAssetSlug(widget.fallbackChampionSlug ?? '');
    if (fallback.isNotEmpty) {
      return 'assets/champions/$fallback.webp';
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.deepDarkBg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          'Analizar Partida',
          style: AppTypography.display(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        actions: [
          if (!_loadingQuota)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                  decoration: BoxDecoration(
                    color: _isPro
                        ? AppTheme.hextechGold.withValues(alpha: 0.16)
                        : AppTheme.hextechCyan.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _isPro
                          ? AppTheme.hextechGold.withValues(alpha: 0.5)
                          : AppTheme.hextechCyan.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    _isPro ? 'PRO' : '$_remaining/$_dailyLimit hoy',
                    style: AppTypography.display(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: _isPro ? AppTheme.hextechGold : AppTheme.hextechCyan,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: AppTheme.screenBackgroundGradient,
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            child: _analyzing
                ? _buildLoadingState()
                : (_cardData != null ? _buildResultState() : _buildUploadState()),
          ),
        ),
      ),
    );
  }

  Widget _buildUploadState() {
    return Column(
      children: [
        const SizedBox(height: 18),
        Container(
          width: 78,
          height: 78,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: AppTheme.hextechCyan.withValues(alpha: 0.12),
            border: Border.all(
              color: AppTheme.hextechCyan.withValues(alpha: 0.5),
              width: 1.5,
            ),
          ),
          child: const Icon(
            Icons.add_photo_alternate_rounded,
            color: AppTheme.hextechCyan,
            size: 38,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Sube una captura de Wild Rift',
          textAlign: TextAlign.center,
          style: AppTypography.display(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Puede ser tu historial de partida, estadísticas, runas o tu perfil. Te daremos tu nota y una tarjeta lista para compartir.',
          textAlign: TextAlign.center,
          style: AppTypography.body(
            fontSize: 14,
            color: Colors.white70,
            height: 1.45,
          ),
        ),
        if (_errorMessage != null) ...[
          const SizedBox(height: 20),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: AppTheme.hextechCrimson.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppTheme.hextechCrimson.withValues(alpha: 0.6),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: AppTheme.hextechCrimson,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _errorMessage!,
                    style: AppTypography.body(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 28),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _limitReached ? null : _pickAndAnalyze,
            icon: const Icon(Icons.photo_library_rounded, size: 22),
            label: Text(
              _limitReached ? 'Sin análisis disponibles hoy' : 'Elegir captura',
              style: AppTypography.display(
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.hextechCyan,
              foregroundColor: AppTheme.deepDarkBg,
              disabledBackgroundColor: Colors.white12,
              disabledForegroundColor: Colors.white54,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
        ),
        if (_limitReached && !_isPro && widget.onOpenStore != null) ...[
          const SizedBox(height: 14),
          TextButton(
            onPressed: widget.onOpenStore,
            child: Text(
              'Activar PRO para análisis ilimitados',
              style: AppTypography.display(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppTheme.hextechGold,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildLoadingState() {
    return Padding(
      padding: const EdgeInsets.only(top: 90),
      child: Column(
        children: [
          const SizedBox(
            width: 54,
            height: 54,
            child: CircularProgressIndicator(
              strokeWidth: 3.5,
              color: AppTheme.hextechCyan,
            ),
          ),
          const SizedBox(height: 22),
          Text(
            'Revisando tu captura...',
            style: AppTypography.display(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Esto toma solo unos segundos',
            style: AppTypography.body(
              fontSize: 13.5,
              color: Colors.white60,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultState() {
    final card = _cardData!;
    final grade = (card['grade'] ?? 'A').toString();
    final headline = (card['headline'] ?? 'Buen desempeño').toString();
    final resultLabel = (card['result_label'] ?? '').toString();
    final champName = (card['champion_display_name'] ?? '').toString();
    final verdict = (card['verdict'] ?? '').toString();
    final tips = (card['tips'] is List)
        ? (card['tips'] as List).map((e) => e.toString()).where((e) => e.trim().isNotEmpty).toList()
        : <String>[];
    final gradeColor = _gradeColor(grade);
    final splashAsset = _resolveSplashAsset();

    return Column(
      children: [
        // Tarjeta lista para capturar como PNG y compartir en WhatsApp/Facebook
        RepaintBoundary(
          key: _cardBoundaryKey,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: AppTheme.cardDark,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: gradeColor.withValues(alpha: 0.65),
                  width: 1.8,
                ),
              ),
              child: Stack(
                children: [
                  // Fondo con SplashArt real del campeón del repositorio
                  if (splashAsset.isNotEmpty)
                    Positioned.fill(
                      child: Image.asset(
                        splashAsset,
                        fit: BoxFit.cover,
                        alignment: Alignment.topCenter,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                  // Degradado oscuro encima del SplashArt para que el texto siempre se lea perfecto
                  Positioned.fill(
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            AppTheme.deepDarkBg.withValues(alpha: 0.45),
                            AppTheme.deepDarkBg.withValues(alpha: 0.84),
                            AppTheme.deepDarkBg.withValues(alpha: 0.96),
                          ],
                          stops: const [0.0, 0.42, 1.0],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (champName.isNotEmpty)
                                    Text(
                                      champName.toUpperCase(),
                                      style: AppTypography.display(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 1.3,
                                        color: AppTheme.hextechCyan,
                                      ),
                                    ),
                                  const SizedBox(height: 4),
                                  Text(
                                    headline,
                                    style: AppTypography.display(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w900,
                                      color: Colors.white,
                                    ),
                                  ),
                                  if (resultLabel.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      resultLabel,
                                      style: AppTypography.body(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white70,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Container(
                              width: 66,
                              height: 66,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: gradeColor.withValues(alpha: 0.18),
                                border: Border.all(color: gradeColor, width: 2.2),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                grade,
                                style: AppTypography.display(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w900,
                                  color: gradeColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Text(
                          verdict,
                          style: AppTypography.body(
                            fontSize: 14.5,
                            color: Colors.white,
                            height: 1.45,
                          ),
                        ),
                        if (tips.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.36),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.12),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'PARA TU PRÓXIMA PARTIDA',
                                  style: AppTypography.display(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.1,
                                    color: AppTheme.hextechGold,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                for (final tip in tips) ...[
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Padding(
                                        padding: EdgeInsets.only(top: 5),
                                        child: Icon(
                                          Icons.circle,
                                          size: 6,
                                          color: AppTheme.hextechCyan,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          tip,
                                          style: AppTypography.body(
                                            fontSize: 13.5,
                                            color: Colors.white.withValues(alpha: 0.92),
                                            height: 1.38,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                ],
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Analizado con Drafting',
                              style: AppTypography.display(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.hextechGold,
                              ),
                            ),
                            Text(
                              'Google Play',
                              style: AppTypography.body(
                                fontSize: 11.5,
                                color: Colors.white54,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _sharing ? null : _shareCard,
            icon: _sharing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: AppTheme.deepDarkBg,
                    ),
                  )
                : const Icon(Icons.share_rounded, size: 21),
            label: Text(
              _sharing ? 'Preparando imagen...' : 'Compartir tarjeta',
              style: AppTypography.display(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.hextechGold,
              foregroundColor: AppTheme.deepDarkBg,
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: _limitReached
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _cardData = null;
                      _errorMessage = null;
                    });
                    _pickAndAnalyze();
                  },
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: Text(
              _limitReached
                  ? 'Ya usaste tus análisis de hoy'
                  : 'Analizar otra captura ($_remaining restantes)',
              style: AppTypography.display(
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        if (!_isPro && widget.onOpenStore != null) ...[
          const SizedBox(height: 12),
          TextButton(
            onPressed: widget.onOpenStore,
            child: Text(
              '¿Quieres análisis ilimitados? Activa PRO',
              style: AppTypography.body(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppTheme.hextechGold,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
