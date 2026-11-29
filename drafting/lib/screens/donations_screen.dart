import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../core/services/api_client.dart';
import '../shared/utils/app_snackbar.dart';
import '../theme/app_theme.dart';
import 'store_screen.dart';

/// Pantalla simplificada "Impulsa tu Canal".
/// - Si el usuario es PRO (Drafting Pass activo / de pago): muestra 5 campos limpios
///   para pegar enlaces de Twitch, TikTok, Facebook, Kick y YouTube con sus logos.
/// - Si NO es PRO: bloquea el acceso a los campos y muestra un aviso limpio exclusivo PRO.
class DonationsScreen extends StatefulWidget {
  final VoidCallback onDataChanged;
  final bool isTab;

  const DonationsScreen({
    super.key,
    required this.onDataChanged,
    this.isTab = true,
  });

  @override
  State<DonationsScreen> createState() => _DonationsScreenState();
}

class _DonationsScreenState extends State<DonationsScreen> {
  bool _isLoading = true;
  bool _isSaving = false;
  bool _isPro = false;

  final TextEditingController _twitchCtrl = TextEditingController();
  final TextEditingController _tiktokCtrl = TextEditingController();
  final TextEditingController _facebookCtrl = TextEditingController();
  final TextEditingController _kickCtrl = TextEditingController();
  final TextEditingController _youtubeCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadChannelStatus();
  }

  @override
  void dispose() {
    _twitchCtrl.dispose();
    _tiktokCtrl.dispose();
    _facebookCtrl.dispose();
    _kickCtrl.dispose();
    _youtubeCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadChannelStatus() async {
    setState(() => _isLoading = true);
    try {
      final res = await ApiClient.get('/api/v1/auth/me', authenticated: true);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final bool isPro =
            (data['has_active_pass'] == true) || (data['is_premium'] == true);
        if (mounted) {
          setState(() {
            _isPro = isPro;
            _twitchCtrl.text = (data['twitch_url'] ?? '').toString();
            _tiktokCtrl.text = (data['tiktok_url'] ?? '').toString();
            _facebookCtrl.text = (data['facebook_url'] ?? '').toString();
            _kickCtrl.text = (data['kick_url'] ?? '').toString();
            _youtubeCtrl.text = (data['youtube_url'] ?? '').toString();
            _isLoading = false;
          });
        }
        return;
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _isPro = false;
        _isLoading = false;
      });
    }
  }

  Future<void> _saveLinks() async {
    if (!_isPro || _isSaving) return;
    FocusScope.of(context).unfocus();
    setState(() => _isSaving = true);
    HapticFeedback.mediumImpact();

    try {
      final res = await ApiClient.put(
        '/api/v1/auth/me',
        authenticated: true,
        body: {
          'twitch_url': _twitchCtrl.text.trim(),
          'tiktok_url': _tiktokCtrl.text.trim(),
          'facebook_url': _facebookCtrl.text.trim(),
          'kick_url': _kickCtrl.text.trim(),
          'youtube_url': _youtubeCtrl.text.trim(),
        },
      );

      if (!mounted) return;

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        setState(() {
          _twitchCtrl.text = (data['twitch_url'] ?? '').toString();
          _tiktokCtrl.text = (data['tiktok_url'] ?? '').toString();
          _facebookCtrl.text = (data['facebook_url'] ?? '').toString();
          _kickCtrl.text = (data['kick_url'] ?? '').toString();
          _youtubeCtrl.text = (data['youtube_url'] ?? '').toString();
        });
        widget.onDataChanged();
        HapticFeedback.heavyImpact();
        AppSnackBar.showSuccess(context, '¡Tus enlaces fueron guardados!');
      } else {
        String errMsg = 'No se pudieron guardar los enlaces.';
        try {
          final errData = jsonDecode(res.body);
          if (errData is Map && errData['error'] != null) {
            errMsg = errData['error'].toString();
          }
        } catch (_) {}
        AppSnackBar.showError(context, errMsg);
      }
    } catch (_) {
      if (mounted) {
        AppSnackBar.showError(context, 'Error de conexión al guardar enlaces.');
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _openDraftingPass() {
    HapticFeedback.selectionClick();
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => StoreScreen(
              onDataChanged: () {
                _loadChannelStatus();
                widget.onDataChanged();
              },
              isTab: false,
            ),
          ),
        )
        .then((_) => _loadChannelStatus());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.deepDarkBg,
      appBar: AppBar(
        backgroundColor: AppTheme.background,
        elevation: 0,
        automaticallyImplyLeading: !widget.isTab,
        centerTitle: true,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.rocket_launch_rounded,
              color: AppTheme.hextechPink,
              size: 20,
            ),
            const SizedBox(width: 8),
            Text(
              'Impulsa tu Canal',
              style: GoogleFonts.outfit(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.hextechCyan),
            )
          : _isPro
              ? _buildProLinksForm()
              : _buildLockedView(),
    );
  }

  /// Vista limpia bloqueada para usuarios gratuitos (sin campos de texto).
  Widget _buildLockedView() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Container(
          padding: const EdgeInsets.all(26),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: AppTheme.hextechGold.withValues(alpha: 0.55),
              width: 1.5,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppTheme.hextechGold.withValues(alpha: 0.14),
                ),
                child: const Icon(
                  Icons.lock_rounded,
                  color: AppTheme.hextechGold,
                  size: 40,
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.hextechGold.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'EXCLUSIVO PRO',
                  style: GoogleFonts.outfit(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.0,
                    color: AppTheme.hextechGold,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Conecta tus redes sociales',
                textAlign: TextAlign.center,
                style: GoogleFonts.outfit(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Esta sección está reservada para usuarios con plan PRO. Cuando tengas un plan activo podrás pegar los enlaces de tus canales.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  color: Colors.white60,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 22),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 12,
                runSpacing: 10,
                children: [
                  _buildPlatformLogoBadge('twitch', size: 40),
                  _buildPlatformLogoBadge('tiktok', size: 40),
                  _buildPlatformLogoBadge('facebook', size: 40),
                  _buildPlatformLogoBadge('kick', size: 40),
                  _buildPlatformLogoBadge('youtube', size: 40),
                ],
              ),
              const SizedBox(height: 26),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: _openDraftingPass,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.hextechGold,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.workspace_premium_rounded, size: 20),
                  label: Text(
                    'Ver Drafting Pass',
                    style: GoogleFonts.outfit(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Vista limpia para usuarios PRO: solo los 5 campos de texto con sus logos.
  Widget _buildProLinksForm() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 36),
      children: [
        Text(
          'Tus enlaces de creador',
          style: GoogleFonts.outfit(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Pega los links de tus redes para mostrarlos y promocionar tu canal.',
          style: GoogleFonts.inter(
            fontSize: 13.5,
            color: Colors.white60,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 22),

        _buildSocialField(
          platformId: 'twitch',
          label: 'Twitch',
          hint: 'https://twitch.tv/tu_canal',
          accent: const Color(0xFF9146FF),
          controller: _twitchCtrl,
        ),
        const SizedBox(height: 14),

        _buildSocialField(
          platformId: 'tiktok',
          label: 'TikTok',
          hint: 'https://tiktok.com/@tu_usuario',
          accent: const Color(0xFFFF0050),
          controller: _tiktokCtrl,
        ),
        const SizedBox(height: 14),

        _buildSocialField(
          platformId: 'facebook',
          label: 'Facebook',
          hint: 'https://facebook.com/tu_pagina',
          accent: const Color(0xFF1877F2),
          controller: _facebookCtrl,
        ),
        const SizedBox(height: 14),

        _buildSocialField(
          platformId: 'kick',
          label: 'Kick',
          hint: 'https://kick.com/tu_canal',
          accent: const Color(0xFF53FC18),
          controller: _kickCtrl,
        ),
        const SizedBox(height: 14),

        _buildSocialField(
          platformId: 'youtube',
          label: 'YouTube',
          hint: 'https://youtube.com/@tu_canal',
          accent: const Color(0xFFFF0000),
          controller: _youtubeCtrl,
        ),
        const SizedBox(height: 26),

        SizedBox(
          width: double.infinity,
          height: 52,
          child: ElevatedButton.icon(
            onPressed: _isSaving ? null : _saveLinks,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.hextechCyan,
              foregroundColor: Colors.black,
              disabledBackgroundColor: Colors.white12,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: _isSaving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.black,
                    ),
                  )
                : const Icon(Icons.check_rounded, size: 22),
            label: Text(
              _isSaving ? 'Guardando...' : 'Guardar enlaces',
              style: GoogleFonts.outfit(
                fontWeight: FontWeight.w800,
                fontSize: 16,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSocialField({
    required String platformId,
    required String label,
    required String hint,
    required Color accent,
    required TextEditingController controller,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: accent.withValues(alpha: 0.35),
          width: 1.1,
        ),
      ),
      child: Row(
        children: [
          _buildPlatformLogoBadge(platformId, size: 42),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: GoogleFonts.outfit(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
                TextField(
                  controller: controller,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    color: Colors.white,
                  ),
                  decoration: InputDecoration(
                    hintText: hint,
                    hintStyle: GoogleFonts.inter(
                      fontSize: 13,
                      color: Colors.white30,
                    ),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 6),
                    border: InputBorder.none,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
            ),
          ),
          if (controller.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.close_rounded, color: Colors.white38, size: 18),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              onPressed: () {
                controller.clear();
                setState(() {});
              },
            ),
        ],
      ),
    );
  }

  /// Logo estilizado de cada plataforma (Twitch, TikTok, Facebook, Kick, YouTube).
  Widget _buildPlatformLogoBadge(String platformId, {double size = 40}) {
    switch (platformId) {
      case 'twitch':
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: const Color(0xFF9146FF),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Center(
            child: Icon(
              Icons.live_tv_rounded,
              color: Colors.white,
              size: size * 0.54,
            ),
          ),
        );
      case 'tiktok':
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: const Color(0xFF0F0F12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: const Color(0xFFFF0050).withValues(alpha: 0.75),
              width: 1.2,
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Transform.translate(
                offset: const Offset(-1.2, -1.2),
                child: Icon(
                  Icons.music_note_rounded,
                  color: const Color(0xFF00F2EA),
                  size: size * 0.56,
                ),
              ),
              Transform.translate(
                offset: const Offset(1.2, 1.2),
                child: Icon(
                  Icons.music_note_rounded,
                  color: const Color(0xFFFF0050),
                  size: size * 0.56,
                ),
              ),
              Icon(
                Icons.music_note_rounded,
                color: Colors.white,
                size: size * 0.56,
              ),
            ],
          ),
        );
      case 'facebook':
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: const Color(0xFF1877F2),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Center(
            child: Text(
              'f',
              style: GoogleFonts.outfit(
                fontSize: size * 0.68,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                height: 1.0,
              ),
            ),
          ),
        );
      case 'kick':
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: const Color(0xFF0B0E0F),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: const Color(0xFF53FC18),
              width: 1.3,
            ),
          ),
          child: Center(
            child: Text(
              'K',
              style: GoogleFonts.outfit(
                fontSize: size * 0.62,
                fontWeight: FontWeight.w900,
                color: const Color(0xFF53FC18),
                height: 1.0,
              ),
            ),
          ),
        );
      case 'youtube':
      default:
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: const Color(0xFFFF0000),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Center(
            child: Icon(
              Icons.play_arrow_rounded,
              color: Colors.white,
              size: size * 0.66,
            ),
          ),
        );
    }
  }
}
