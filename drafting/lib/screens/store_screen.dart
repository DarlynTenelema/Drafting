import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config/app_config.dart';
import '../core/services/api_client.dart';
import '../core/services/iap_service.dart';
import '../shared/mixins/localized_state_mixin.dart';
import '../shared/utils/app_snackbar.dart';
import '../theme/app_theme.dart';

/// Pantalla de Suscripción Drafting Pass (estilo Google One).
/// - Muestra Drafting Pass: Mensual ($0.25 primer mes por única vez -> $0.99/mes)
///   y Anual ($9.99/año - Ahorra 16%).
/// - El mes gratis de bienvenida (30 días) se activa automáticamente al entrar a la app.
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
  bool _isPurchasing = false;

  bool _hasActivePass = false;
  String _passStatus = 'none'; // none | trial | active | expired
  String _passPlan = 'none';
  int _daysRemaining = 0;
  bool _eligibleForIntroOffer = true;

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
            subtitle: 'Tu plan está activo. Ya disfrutas Videos 100% offline (100/día), Trivia ilimitado sin tiempo de espera, tus redes en Impulsa tu Canal y la insignia PRO de Drafting Pass.',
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
        final bool eligibleIntro = data['eligible_for_intro_offer'] != false;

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
            _eligibleForIntroOffer = eligibleIntro;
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

  Future<void> _subscribeSelectedPlan() async {
    if (!AppConfig.enablePaymentPlans) return;
    if (_isPurchasing) return;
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
        return 'Mes Gratis de Bienvenida';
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
    final monthlyOffer = iap.getSubscriptionOfferInfo(
      InAppPurchaseService.draftingPassMonthly,
    );
    final bool showMonthlyIntro =
        monthlyOffer != null ? monthlyOffer.hasIntroOffer : _eligibleForIntroOffer;
    final String monthlyRegularPrice =
        monthlyOffer != null && monthlyOffer.regularPrice.isNotEmpty
            ? monthlyOffer.regularPrice
            : '\$0.99';
    final String monthlyIntroPrice =
        monthlyOffer != null && monthlyOffer.introPrice.isNotEmpty
            ? monthlyOffer.introPrice
            : '\$0.25';
    final String monthlyPrice =
        showMonthlyIntro ? monthlyIntroPrice : monthlyRegularPrice;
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
            icon: Icon(
              Icons.restore_rounded,
              color: AppConfig.enablePaymentPlans ? Colors.white70 : Colors.white24,
            ),
            tooltip: tr('st_restore_tooltip'),
            onPressed: !AppConfig.enablePaymentPlans
                ? null
                : () async {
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
                  if (!AppConfig.enablePaymentPlans) ...[
                    _buildComingSoonBanner(),
                    const SizedBox(height: 18),
                  ],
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
                              )
                            else if (showMonthlyIntro)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: AppTheme.hextechEmerald.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  'PRIMER MES',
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
                        if (!_isAnnual && showMonthlyIntro) ...[
                          Text(
                            monthlyRegularPrice,
                            style: GoogleFonts.outfit(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: Colors.white54,
                              decoration: TextDecoration.lineThrough,
                              decorationColor: Colors.white54,
                              decorationThickness: 1.8,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                monthlyIntroPrice,
                                style: GoogleFonts.outfit(
                                  fontSize: 34,
                                  fontWeight: FontWeight.w900,
                                  color: AppTheme.hextechEmerald,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'al mes',
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.hextechEmerald,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'por 1 mes, después $monthlyRegularPrice al mes',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              color: Colors.white70,
                            ),
                          ),
                        ] else ...[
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
                        ],
                        const SizedBox(height: 18),

                        // Botón principal de suscripción estilo Google One
                        SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: ElevatedButton(
                            onPressed: (!AppConfig.enablePaymentPlans || _isPurchasing)
                                ? null
                                : _subscribeSelectedPlan,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.hextechCyan,
                              foregroundColor: Colors.black,
                              disabledBackgroundColor: Colors.white12,
                              disabledForegroundColor: Colors.white38,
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
                                    !AppConfig.enablePaymentPlans
                                        ? 'Se establecerá pronto'
                                        : 'Obtener Drafting Pass ($activePrice $activeSuffix)',
                                    style: GoogleFonts.outfit(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 15,
                                    ),
                                  ),
                          ),
                        ),

                        const SizedBox(height: 22),
                        const Divider(color: Colors.white12),
                        const SizedBox(height: 16),

                        _buildSectionLabel(
                          icon: Icons.offline_pin_rounded,
                          color: AppTheme.hextechEmerald,
                          label: 'Videos 100% offline (100/día durante 30 días)',
                        ),
                        const SizedBox(height: 10),
                        _buildBenefitRow(
                          'Guarda hasta 100 videos recientes al día para ver Reels sin conexión',
                        ),
                        _buildBenefitRow(
                          'Rotación automática inteligente que protege el espacio de tu teléfono',
                        ),

                        const SizedBox(height: 14),
                        _buildSectionLabel(
                          icon: Icons.all_inclusive_rounded,
                          color: const Color(0xFFFB923C),
                          label: 'Juega en Trivia sin tiempo de espera',
                        ),
                        const SizedBox(height: 10),
                        _buildBenefitRow(
                          'Uso ilimitado en todas las modalidades de Trivia sin perder vidas ni esperar 24 horas',
                        ),

                        const SizedBox(height: 14),
                        _buildSectionLabel(
                          icon: Icons.rocket_launch_rounded,
                          color: AppTheme.hextechPink,
                          label: 'Muestra tus redes sociales a la comunidad de Wild Rift',
                        ),
                        const SizedBox(height: 10),
                        _buildBenefitRow(
                          'Conecta tus enlaces de Twitch, TikTok, Facebook, Kick y YouTube desde "Impulsa tu Canal"',
                        ),

                        const SizedBox(height: 14),
                        _buildSectionLabel(
                          icon: Icons.verified_user_rounded,
                          color: const Color(0xFF00B4FF),
                          label: 'Insignia Pro de Drafting Pass',
                        ),
                        const SizedBox(height: 10),
                        _buildBenefitRow(
                          'Círculo azul brillante alrededor de tu avatar en tu perfil, Reels y comentarios',
                        ),

                        const SizedBox(height: 14),
                        _buildSectionLabel(
                          icon: Icons.auto_awesome_rounded,
                          color: AppTheme.hextechPurple,
                          label: 'Chat Coach para analizar tus partidas',
                        ),
                        const SizedBox(height: 10),
                        _buildBenefitRow(
                          'Analiza tus partidas, builds y decisiones junto al Chat Coach con IA',
                        ),

                        const SizedBox(height: 14),
                        _buildSectionLabel(
                          icon: Icons.forum_rounded,
                          color: AppTheme.hextechCyan,
                          label: 'Acceso al muro social',
                        ),
                        const SizedBox(height: 10),
                        _buildBenefitRow(
                          'Publica, interactúa y comparte estrategias con toda la comunidad',
                        ),

                        const SizedBox(height: 14),
                        _buildSectionLabel(
                          icon: Icons.emoji_events_rounded,
                          color: AppTheme.hextechGold,
                          label: 'Entradas a todos los torneos organizados',
                        ),
                        const SizedBox(height: 10),
                        _buildBenefitRow(
                          'Participa en todos los torneos oficiales que organicemos en Drafting',
                        ),

                        const SizedBox(height: 14),
                        _buildSectionLabel(
                          icon: Icons.construction_rounded,
                          color: AppTheme.accent,
                          label: 'Acceso a todas nuestras futuras herramientas',
                        ),
                        const SizedBox(height: 10),
                        _buildBenefitRow(
                          'Acceso automático a cada nueva herramienta que sigamos desarrollando para ti',
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),
                  Text(
                    'Puedes cancelar o gestionar tu suscripción en cualquier momento desde Google Play.',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(fontSize: 12, color: Colors.white54),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildComingSoonBanner() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppTheme.hextechGold.withValues(alpha: 0.22),
            AppTheme.surface,
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: AppTheme.hextechGold.withValues(alpha: 0.65),
          width: 1.4,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.hextechGold.withValues(alpha: 0.18),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.schedule_rounded,
              color: AppTheme.hextechGold,
              size: 24,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Se establecerá pronto',
                  style: GoogleFonts.outfit(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.hextechGold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Actualmente Drafting está en lanzamiento MVP gratuito para que pruebes la app sin costo. Los planes de suscripción se habilitarán muy pronto.',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: Colors.white70,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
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
