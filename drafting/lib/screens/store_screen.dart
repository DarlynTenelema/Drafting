import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/api_client.dart';
import '../core/services/iap_service.dart';
import '../core/services/session_service.dart';
import '../shared/mixins/localized_state_mixin.dart';
import '../shared/utils/app_snackbar.dart';
import '../theme/app_theme.dart';

/// Pantalla de Suscripción Drafting Pass (estilo Google One).
/// - Muestra únicamente Drafting Pass: Mensual ($0.99/mes) y Anual ($9.99/año - Ahorra 16%).
/// - Incluye botón "Probar 7 días gratis (sin tarjeta)" conectado a POST /api/v1/pass/start-trial.
/// - Conecta Google Play Billing (drafting_pass_monthly / drafting_pass_annual).
class StoreScreen extends StatefulWidget {
  final VoidCallback onDataChanged;
  final bool isTab;

  const StoreScreen({
    super.key,
    required this.onDataChanged,
    this.isTab = false,
  });

  @override
  State<StoreScreen> createState() => _StoreScreenState();
}

class _StoreScreenState extends State<StoreScreen>
    with LocalizedStateMixin<StoreScreen> {
  bool _isLoading = true;
  bool _isAnnual = false;
  bool _isStartingTrial = false;
  bool _isPurchasing = false;

  bool _hasActivePass = false;
  String _passStatus = 'none'; // none | trial | active | expired
  String _passPlan = 'none';
  int _daysRemaining = 0;
  bool _hasUsedFreeTrial = false;
  bool _canStartTrial = true;

  StreamSubscription<IapPurchaseResult>? _iapSub;

  @override
  void initState() {
    super.initState();
    _initIap();
    _fetchPassStatus();
  }

  @override
  void dispose() {
    _iapSub?.cancel();
    super.dispose();
  }

  void _initIap() {
    InAppPurchaseService.instance.initialize();
    _iapSub = InAppPurchaseService.instance.onPurchaseResult.listen((result) async {
      if (!mounted) return;
      if (result.productId != null &&
          InAppPurchaseService.donationIds.contains(result.productId)) {
        return;
      }

      setState(() => _isPurchasing = false);

      if (result.success) {
        await _fetchPassStatus(silent: true);
        widget.onDataChanged();
        if (!mounted) return;
        HapticFeedback.heavyImpact();
        if (!result.alreadyProcessed && result.isSubscription) {
          _showActivationDialog(
            title: '¡Bienvenido a Drafting Pass!',
            subtitle: 'Tu suscripción PRO está activa. Ya disfrutas Coach IA Local, Reels sin conexión y recarga de Trivia cada 3 horas.',
          );
        } else if (result.message != null && result.message!.isNotEmpty) {
          AppSnackBar.showSuccess(context, result.message!);
        }
      } else if (result.message != null &&
          result.message!.isNotEmpty &&
          !result.message!.toLowerCase().contains('cancel')) {
        AppSnackBar.showError(context, result.message!);
      }
    });
  }

  Future<void> _fetchPassStatus({bool silent = false}) async {
    if (!silent) {
      setState(() => _isLoading = true);
    }
    try {
      final res = await ApiClient.get('/api/v1/pass/status', authenticated: true);
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final bool active = data['has_active_pass'] == true;
        final String status = (data['pass_status'] ?? 'none').toString();
        final String plan = (data['pass_plan'] ?? 'none').toString();
        final int days = (data['days_remaining'] as num?)?.toInt() ?? 0;
        final bool usedTrial = data['has_used_free_trial'] == true;
        final bool canTrial = data['can_start_trial'] == true;

        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('has_active_pass', active);
        await prefs.setBool('is_subscribed', active);
        await prefs.setString('pass_status', status);
        await prefs.setString('pass_plan', plan);
        await prefs.setInt('pass_days_remaining', days);
        await prefs.setBool('has_used_free_trial', usedTrial);

        if (mounted) {
          setState(() {
            _hasActivePass = active;
            _passStatus = status;
            _passPlan = plan;
            _daysRemaining = days;
            _hasUsedFreeTrial = usedTrial;
            _canStartTrial = canTrial;
            _isLoading = false;
          });
        }
        return;
      }
    } catch (_) {}

    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _startFreeTrial() async {
    if (_isStartingTrial || _isPurchasing) return;
    setState(() => _isStartingTrial = true);
    HapticFeedback.mediumImpact();

    try {
      final deviceId = await SessionService.getDeviceId();
      final res = await ApiClient.post(
        '/api/v1/pass/start-trial',
        authenticated: true,
        body: {'device_id': deviceId},
      );

      final Map<String, dynamic> data =
          res.body.isNotEmpty ? (jsonDecode(res.body) as Map<String, dynamic>) : {};

      if (res.statusCode == 200 && data['success'] == true) {
        await _fetchPassStatus(silent: true);
        widget.onDataChanged();
        if (mounted) {
          HapticFeedback.heavyImpact();
          _showActivationDialog(
            title: '¡Prueba de 7 días activada!',
            subtitle:
                'Disfruta Drafting Pass completamente gratis y sin tarjeta. Si te encanta, podrás activar tu plan cuando quieras.',
          );
        }
      } else {
        final msg = (data['message'] ?? 'No se pudo activar la prueba gratuita.').toString();
        await _fetchPassStatus(silent: true);
        if (mounted) {
          AppSnackBar.showError(context, msg);
        }
      }
    } catch (_) {
      if (mounted) {
        AppSnackBar.showError(context, 'Error de conexión al activar la prueba gratuita.');
      }
    } finally {
      if (mounted) setState(() => _isStartingTrial = false);
    }
  }

  Future<void> _subscribeSelectedPlan() async {
    if (_isPurchasing || _isStartingTrial) return;
    final planId = _isAnnual
        ? InAppPurchaseService.draftingPassAnnual
        : InAppPurchaseService.draftingPassMonthly;

    if (_hasActivePass && _passStatus == 'active' && _passPlan == planId) {
      AppSnackBar.showInfo(context, 'Ya tienes activo este plan de Drafting Pass.');
      return;
    }

    setState(() => _isPurchasing = true);
    HapticFeedback.mediumImpact();

    final launched = await InAppPurchaseService.instance.buySubscription(planId);
    if (!launched && mounted) {
      setState(() => _isPurchasing = false);
    }
  }

  void _showActivationDialog({required String title, required String subtitle}) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: AppTheme.hextechGold, width: 1.5),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppTheme.hextechGold.withValues(alpha: 0.16),
              ),
              child: const Icon(
                Icons.workspace_premium_rounded,
                size: 48,
                color: AppTheme.hextechGold,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: GoogleFonts.outfit(
                fontSize: 21,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                color: Colors.white70,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(ctx),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.hextechCyan,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(
                  '¡A jugar!',
                  style: GoogleFonts.outfit(fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _planDisplayName(String planId) {
    switch (planId) {
      case 'trial':
        return 'Prueba Gratis (7 días)';
      case InAppPurchaseService.draftingPassAnnual:
        return 'Plan Anual';
      case InAppPurchaseService.draftingPassMonthly:
        return 'Plan Mensual';
      default:
        return 'Drafting Pass';
    }
  }

  @override
  Widget build(BuildContext context) {
    final iap = InAppPurchaseService.instance;
    final String monthlyPrice = iap.getDisplayPrice(
      InAppPurchaseService.draftingPassMonthly,
      '\$0.99',
    );
    final String annualPrice = iap.getDisplayPrice(
      InAppPurchaseService.draftingPassAnnual,
      '\$9.99',
    );
    final String activePrice = _isAnnual ? annualPrice : monthlyPrice;
    final String activeSuffix = _isAnnual ? 'al año' : 'al mes';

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
            const Icon(Icons.workspace_premium_rounded, color: AppTheme.hextechGold, size: 22),
            const SizedBox(width: 8),
            Text(
              'Drafting Pass',
              style: GoogleFonts.outfit(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.restore_rounded, color: Colors.white70),
            tooltip: tr('st_restore_tooltip'),
            onPressed: () async {
              AppSnackBar.showInfo(
                context,
                tr('st_restoring_snack'),
                hideCurrent: false,
                icon: null,
              );
              await InAppPurchaseService.instance.restorePurchases();
            },
          ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
            onPressed: _fetchPassStatus,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.hextechCyan),
            )
          : RefreshIndicator(
              onRefresh: _fetchPassStatus,
              color: AppTheme.hextechCyan,
              backgroundColor: AppTheme.background,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 48),
                children: [
                  if (_hasActivePass) ...[
                    _buildActivePassBanner(),
                    const SizedBox(height: 18),
                  ],

                  Text(
                    'Actualiza para desbloquear\ntodo el potencial de Drafting',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.outfit(
                      fontSize: 23,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Cancela cuando quieras. Tu asistente de Draft IA Local siempre es gratis e ilimitado.',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      color: Colors.white60,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Toggle Mensual / Anual (Ahorra 16%) estilo Google One
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: AppTheme.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildBillingChip(
                            title: 'Mensual',
                            selected: !_isAnnual,
                            onTap: () => setState(() => _isAnnual = false),
                          ),
                          _buildBillingChip(
                            title: 'Anual',
                            subtitle: 'Ahorra 16%',
                            selected: _isAnnual,
                            onTap: () => setState(() => _isAnnual = true),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Tarjeta protagonista estilo Google One
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: AppTheme.surface,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: AppTheme.hextechCyan.withValues(alpha: 0.75),
                        width: 1.8,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.hextechCyan.withValues(alpha: 0.14),
                          blurRadius: 28,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: AppTheme.hextechCyan.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                'RECOMENDADO',
                                style: GoogleFonts.outfit(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.hextechCyan,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ),
                            if (_isAnnual)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: AppTheme.hextechEmerald.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  'AHORRA 16%',
                                  style: GoogleFonts.outfit(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.hextechEmerald,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Drafting Pass',
                          style: GoogleFonts.outfit(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              activePrice,
                              style: GoogleFonts.outfit(
                                fontSize: 34,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              activeSuffix,
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),

                        // Botón principal: Prueba 7 días gratis sin tarjeta (si elegible) o Suscribirse
                        if (_canStartTrial) ...[
                          SizedBox(
                            width: double.infinity,
                            height: 50,
                            child: ElevatedButton.icon(
                              onPressed: _isStartingTrial ? null : _startFreeTrial,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.hextechCyan,
                                foregroundColor: Colors.black,
                                disabledBackgroundColor: Colors.white12,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              icon: _isStartingTrial
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: Colors.black,
                                      ),
                                    )
                                  : const Icon(Icons.auto_awesome_rounded, size: 20),
                              label: Text(
                                _isStartingTrial
                                    ? 'Activando prueba...'
                                    : 'Probar 7 días gratis (sin tarjeta)',
                                style: GoogleFonts.outfit(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            height: 44,
                            child: OutlinedButton(
                              onPressed: _isPurchasing ? null : _subscribeSelectedPlan,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.white,
                                side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: _isPurchasing
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(
                                      'O activar ahora ($activePrice $activeSuffix)',
                                      style: GoogleFonts.outfit(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13.5,
                                      ),
                                    ),
                            ),
                          ),
                        ] else ...[
                          SizedBox(
                            width: double.infinity,
                            height: 50,
                            child: ElevatedButton(
                              onPressed: _isPurchasing ? null : _subscribeSelectedPlan,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.hextechCyan,
                                foregroundColor: Colors.black,
                                disabledBackgroundColor: Colors.white12,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: _isPurchasing
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: Colors.black,
                                      ),
                                    )
                                  : Text(
                                      _hasActivePass && _passStatus == 'trial'
                                          ? 'Activar Drafting Pass ($activePrice $activeSuffix)'
                                          : 'Obtener Drafting Pass ($activePrice $activeSuffix)',
                                      style: GoogleFonts.outfit(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 15,
                                      ),
                                    ),
                            ),
                          ),
                        ],

                        const SizedBox(height: 22),
                        const Divider(color: Colors.white12),
                        const SizedBox(height: 16),

                        _buildSectionLabel(
                          icon: Icons.psychology_alt_rounded,
                          color: AppTheme.hextechCyan,
                          label: 'Coach IA Local (100% en tu dispositivo)',
                        ),
                        const SizedBox(height: 10),
                        _buildBenefitRow(
                          'Chat táctico ilimitado con IA local para subir de rango',
                        ),
                        _buildBenefitRow(
                          'Consejos personalizados de fase de líneas, builds y teamfights',
                        ),

                        const SizedBox(height: 14),
                        _buildSectionLabel(
                          icon: Icons.offline_pin_rounded,
                          color: AppTheme.hextechEmerald,
                          label: 'Reels & Experiencia Sin Conexión',
                        ),
                        const SizedBox(height: 10),
                        _buildBenefitRow(
                          'Videos sin conexión: caché inteligente de hasta 100 videos recientes',
                        ),
                        _buildBenefitRow(
                          'Rotación automática que protege el espacio de tu teléfono',
                        ),

                        const SizedBox(height: 14),
                        _buildSectionLabel(
                          icon: Icons.bolt_rounded,
                          color: const Color(0xFFFB923C),
                          label: 'Trivia Acelerada (Recarga en 3h)',
                        ),
                        const SizedBox(height: 10),
                        _buildBenefitRow(
                          'Reduce la espera de tus 3 vidas de Trivia de 24 horas a solo 3 horas',
                        ),
                        _buildBenefitRow(
                          'Juega hasta 8 veces más rondas al día en las 7 modalidades de Wild Rift',
                        ),

                        const SizedBox(height: 14),
                        _buildSectionLabel(
                          icon: Icons.workspace_premium_rounded,
                          color: AppTheme.hextechGold,
                          label: 'Estatus & Evolución Continua',
                        ),
                        const SizedBox(height: 10),
                        _buildBenefitRow(
                          'Insignia PRO destacada junto a tu nombre en la comunidad',
                        ),
                        _buildBenefitRow(
                          'Acceso automático a todas las nuevas funciones que agreguemos al Pass',
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),
                  if (_hasUsedFreeTrial && !_hasActivePass)
                    Text(
                      'Tu cuenta ya utilizó la prueba gratuita de 7 días. Puedes suscribirte en cualquier momento y cancelar cuando quieras desde Google Play.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(fontSize: 12, color: Colors.white54),
                    ),
                ],
              ),
            ),
    );
  }

  Widget _buildActivePassBanner() {
    final bool isTrial = _passStatus == 'trial';
    final Color accent = isTrial ? AppTheme.hextechCyan : AppTheme.hextechGold;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            accent.withValues(alpha: 0.2),
            AppTheme.surface,
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: 0.55)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.18),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isTrial ? Icons.hourglass_top_rounded : Icons.verified_rounded,
              color: accent,
              size: 24,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Drafting Pass Activo • ${_planDisplayName(_passPlan)}',
                  style: GoogleFonts.outfit(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  _daysRemaining > 0
                      ? 'Te quedan $_daysRemaining ${_daysRemaining == 1 ? "día" : "días"} de acceso PRO.'
                      : 'Acceso PRO vigente.',
                  style: GoogleFonts.inter(fontSize: 12.5, color: Colors.white70),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBillingChip({
    required String title,
    String? subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppTheme.hextechCyan : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: GoogleFonts.outfit(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: selected ? Colors.black : Colors.white70,
              ),
            ),
            if (subtitle != null)
              Text(
                subtitle,
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.black87 : AppTheme.hextechEmerald,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionLabel({
    required IconData icon,
    required Color color,
    required String label,
  }) {
    return Row(
      children: [
        Icon(icon, color: color, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: GoogleFonts.outfit(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBenefitRow(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, left: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.check_rounded, color: AppTheme.hextechEmerald, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: GoogleFonts.inter(
                fontSize: 13,
                color: Colors.white.withValues(alpha: 0.86),
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
