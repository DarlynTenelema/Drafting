import 'dart:async';
import '../core/constants/storage_keys.dart';
import '../shared/widgets/hextech_ui.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config/app_config.dart';
import '../core/services/api_client.dart';
import '../core/services/iap_service.dart';
import '../shared/mixins/localized_state_mixin.dart';
import '../shared/utils/app_snackbar.dart';
import '../shared/widgets/ios_launch_donation_sheet.dart';
import '../theme/app_theme.dart';

/// Pantalla de Suscripción Drafting Pass (estilo Google One).
/// - Muestra Drafting Pass: Mensual ($2.99 primer mes por única vez -> $4.99/mes)
///   y Anual ($49.99/año - Ahorra 16%).
/// - El mes gratis de bienvenida (30 días) se activa automáticamente al entrar a la app
///   para las herramientas locales (Consultas, Laboratorio y Trivia ilimitada);
///   el Chat Coach Aureon es exclusivo para suscriptores PRO de pago.
/// - Conecta Google Play Billing (drafting_pass_monthly / drafting_pass_annual).
class StoreScreen extends StatefulWidget {
  final VoidCallback onDataChanged;
  final bool isTab;
  final bool hasDonatedIosLaunch;
  final VoidCallback? onIosDonationSuccess;
  final VoidCallback? onOpenPromoteChannel;

  const StoreScreen({
    super.key,
    required this.onDataChanged,
    this.isTab = false,
    this.hasDonatedIosLaunch = false,
    this.onIosDonationSuccess,
    this.onOpenPromoteChannel,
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
    InAppPurchaseService.instance.productsVersion.removeListener(_onIapProductsUpdated);
    _iapSub?.cancel();
    super.dispose();
  }

  void _onIapProductsUpdated() {
    if (mounted) setState(() {});
  }

  void _initIap() {
    InAppPurchaseService.instance.productsVersion.addListener(_onIapProductsUpdated);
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
        if (!result.alreadyProcessed && (result.isSubscription || result.passActivated)) {
          final isThreeDayPass = result.productId == InAppPurchaseService.draftingPass3Days ||
              (!result.isSubscription && result.passDaysAdded > 0);
          _showActivationDialog(
            title: isThreeDayPass
                ? '¡Pase de ${result.passDaysAdded > 0 ? result.passDaysAdded : 3} días activado!'
                : '¡Bienvenido a Drafting Pass!',
            subtitle: isThreeDayPass
                ? 'Tu acceso PRO por ${result.passDaysAdded > 0 ? result.passDaysAdded : 3} días está activo (pago único, sin renovación automática). Disfruta Chat Coach Aureon, Asistente Flotante con IA Local V4, Laboratorio de Draft 5v5, Trivia ilimitada y tu insignia PRO.'
                : 'Tu plan PRO está activo. Ya disfrutas Chat Coach Aureon con conexión al Libro de conocimientos, Asistente Flotante con IA Local V4, Laboratorio de Draft 5v5, Trivia ilimitada sin espera y tu insignia PRO.',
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
        final bool paidPass = data['has_paid_pass'] == true ||
            (active && status == 'active');
        final String plan = (data['pass_plan'] ?? 'none').toString();
        final int days = (data['days_remaining'] as num?)?.toInt() ?? 0;
        final bool usedTrial = data['has_used_free_trial'] == true;
        final bool eligibleIntro = data['eligible_for_intro_offer'] != false;

        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(StorageKeys.hasActivePass, active);
        await prefs.setBool(StorageKeys.hasPaidPass, paidPass);
        await prefs.setBool(StorageKeys.isSubscribed, active);
        await prefs.setString(StorageKeys.passStatus, status);
        await prefs.setString(StorageKeys.passPlan, plan);
        await prefs.setInt(StorageKeys.passDaysRemaining, days);
        await prefs.setBool(StorageKeys.hasUsedFreeTrial, usedTrial);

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

  Future<void> _buyThreeDayPass() async {
    if (!AppConfig.enablePaymentPlans) return;
    if (_isPurchasing) return;

    setState(() => _isPurchasing = true);
    HapticFeedback.mediumImpact();

    final launched = await InAppPurchaseService.instance.buyPack(
      InAppPurchaseService.draftingPass3Days,
    );
    if (!launched && mounted) {
      setState(() => _isPurchasing = false);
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
    HextechDialog.show(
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
              style: AppTypography.display(
                fontSize: 21,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: AppTypography.body(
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
                  style: AppTypography.display(fontWeight: FontWeight.w800, fontSize: 15),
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
        return 'Prueba Gratuita';
      case InAppPurchaseService.draftingPass3Days:
        return 'Pase 3 Días';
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
            : '\$4.99';
    final String monthlyIntroPrice =
        monthlyOffer != null && monthlyOffer.introPrice.isNotEmpty
            ? monthlyOffer.introPrice
            : '\$2.99';
    final String monthlyPrice =
        showMonthlyIntro ? monthlyIntroPrice : monthlyRegularPrice;
    final String annualPrice = iap.getDisplayPrice(
      InAppPurchaseService.draftingPassAnnual,
      '\$49.99',
    );
    final String threeDayPrice = iap.getDisplayPrice(
      InAppPurchaseService.draftingPass3Days,
      '\$0.99',
    );
    final String activePrice = _isAnnual ? annualPrice : monthlyPrice;
    final String activeSuffix = _isAnnual ? 'al año' : 'al mes';

    return HextechScreenScaffold(
      safeAreaTop: widget.isTab,
      appBar: widget.isTab
          ? null
          : AppBar(
              backgroundColor: AppTheme.background,
              elevation: 0,
              automaticallyImplyLeading: true,
              centerTitle: true,
              title: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.workspace_premium_rounded, color: AppTheme.hextechGold, size: 22),
                  const SizedBox(width: 8),
                  Text(
                    'Drafting Pass',
                    style: AppTypography.display(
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
      header: widget.isTab
          ? HextechScreenHeader(
              icon: Icons.storefront_rounded,
              iconColor: AppTheme.hextechGold,
              title: 'Tienda',
              subtitle: 'Drafting Pass y beneficios exclusivos',
              padding: const EdgeInsets.fromLTRB(18, 16, 12, 8),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: Icon(
                      Icons.restore_rounded,
                      color: AppConfig.enablePaymentPlans ? Colors.white70 : Colors.white24,
                      size: 21,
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
                    icon: const Icon(Icons.refresh_rounded, color: Colors.white70, size: 21),
                    onPressed: _fetchPassStatus,
                  ),
                ],
              ),
            )
          : null,
      body: _isLoading
          ? const HextechLoadingView()
          : RefreshIndicator(
              onRefresh: _fetchPassStatus,
              color: AppTheme.hextechCyan,
              backgroundColor: AppTheme.background,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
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
                    style: AppTypography.display(
                      fontSize: 23,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Libro de conocimiento y minijuegos siempre gratis. Elige el Pase Express de 3 días sin suscripción o el Drafting Pass completo.',
                    textAlign: TextAlign.center,
                    style: AppTypography.body(
                      fontSize: 13,
                      color: Colors.white60,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 20),

                  // 1. PRIMERO: Pase Express 3 Días ($0.99 pago único, sin renovación automática)
                  _buildThreeDayPassCard(threeDayPrice),

                  const SizedBox(height: 24),

                  // Separador visual hacia la suscripción mensual/anual
                  Row(
                    children: [
                      const Expanded(child: Divider(color: Colors.white12)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          'O ELIGE EL PLAN COMPLETO',
                          style: AppTypography.display(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.9,
                            color: Colors.white54,
                          ),
                        ),
                      ),
                      const Expanded(child: Divider(color: Colors.white12)),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // 2. SEGUNDO: Toggle Mensual / Anual (Ahorra 16%) + Tarjeta Drafting Pass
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
                  const SizedBox(height: 18),

                  // Tarjeta Drafting Pass (Mensual / Anual)
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          AppTheme.hextechCyan.withValues(alpha: 0.1),
                          AppTheme.surface,
                        ],
                      ),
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
                                'MEJOR VALOR',
                                style: AppTypography.display(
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
                                  style: AppTypography.display(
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
                                  'OFERTA PRIMER MES',
                                  style: AppTypography.display(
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
                          'Drafting Pass PRO',
                          style: AppTypography.display(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (!_isAnnual && showMonthlyIntro) ...[
                          Text(
                            monthlyRegularPrice,
                            style: AppTypography.display(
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
                                style: AppTypography.display(
                                  fontSize: 34,
                                  fontWeight: FontWeight.w900,
                                  color: AppTheme.hextechEmerald,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'al mes',
                                style: AppTypography.body(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.hextechEmerald,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'por 1 mes, después $monthlyRegularPrice al mes · Cancela cuando quieras',
                            style: AppTypography.body(
                              fontSize: 12.2,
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
                                style: AppTypography.display(
                                  fontSize: 34,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                activeSuffix,
                                style: AppTypography.body(
                                  fontSize: 14,
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Cancela cuando quieras desde Google Play',
                            style: AppTypography.body(
                              fontSize: 12.2,
                              color: Colors.white60,
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),

                        // Botón principal de suscripción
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
                                    style: AppTypography.display(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 15,
                                    ),
                                  ),
                          ),
                        ),

                        const SizedBox(height: 22),
                        const Divider(color: Colors.white12),
                        const SizedBox(height: 16),

                        const HextechSectionHeader(
                          icon: Icons.auto_awesome_rounded,
                          iconColor: AppTheme.hextechPurple,
                          title: 'Chat Coach Aureon',
                        ),
                        const SizedBox(height: 10),
                        const HextechCheckRow(
                          text: 'Coach IA experto en Wild Rift para resolver dudas de campeones, matchups, builds, runas y macro',
                        ),
                        const HextechCheckRow(
                          text: 'Envía cualquier campeón con su build desde el Libro de conocimientos para abrir un chat dedicado + historial guardado y voz local',
                        ),

                        const SizedBox(height: 14),
                        const HextechSectionHeader(
                          icon: Icons.bolt_rounded,
                          iconColor: AppTheme.hextechCyan,
                          title: 'Asistente Flotante de Draft (IA Local V4)',
                        ),
                        const SizedBox(height: 10),
                        const HextechCheckRow(
                          text: 'Consultas ilimitadas en tiempo real durante tu selección de campeones en Wild Rift con voz local y recomendaciones adaptadas al parche',
                        ),

                        const SizedBox(height: 14),
                        const HextechSectionHeader(
                          icon: Icons.science_rounded,
                          iconColor: AppTheme.hextechEmerald,
                          title: 'Laboratorio de Draft 5v5',
                        ),
                        const SizedBox(height: 10),
                        const HextechCheckRow(
                          text: 'Arma composiciones completas de aliados y enemigos, mide la compatibilidad matemática de tu pick y obtén Build Adaptativa V4 (ítems, botas Nv. 3, runas y hechizos)',
                        ),

                        const SizedBox(height: 14),
                        const HextechSectionHeader(
                          icon: Icons.all_inclusive_rounded,
                          iconColor: AppColors.hextechOrangeLight,
                          title: 'Trivia ilimitada sin espera',
                        ),
                        const SizedBox(height: 10),
                        const HextechCheckRow(
                          text: 'Juega todas las rondas que quieras en Trivia de Wild Rift sin perder vidas ni esperar 24 horas',
                        ),

                        const SizedBox(height: 14),
                        const HextechSectionHeader(
                          icon: Icons.verified_user_rounded,
                          iconColor: AppColors.hextechCyanAlt,
                          title: 'Insignia y Aro PRO de Drafting',
                        ),
                        const SizedBox(height: 10),
                        const HextechCheckRow(
                          text: 'Aro azul brillante en tu perfil dentro de la app y acceso prioritario a eventos y novedades oficiales',
                        ),

                        const SizedBox(height: 14),
                        const HextechSectionHeader(
                          icon: Icons.construction_rounded,
                          iconColor: AppTheme.hextechGold,
                          title: 'Todas las futuras herramientas incluidas',
                        ),
                        const SizedBox(height: 10),
                        const HextechCheckRow(
                          text: 'Acceso automático a cada nueva mejora y actualización que sigamos lanzando en Drafting',
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),
                  Text(
                    'Puedes cancelar o gestionar tu suscripción en cualquier momento desde Google Play.',
                    textAlign: TextAlign.center,
                    style: AppTypography.body(fontSize: 12, color: Colors.white54),
                  ),

                  if (widget.onOpenPromoteChannel != null ||
                      (AppConfig.showIosLaunchCampaign &&
                          widget.onIosDonationSuccess != null)) ...[
                    const SizedBox(height: 24),
                    Text(
                      'MÁS EN TIENDA',
                      style: AppTypography.display(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.0,
                        color: Colors.white54,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],

                  if (widget.onOpenPromoteChannel != null) ...[
                    HextechMenuTile(
                      icon: Icons.rocket_launch_rounded,
                      iconColor: AppTheme.hextechPink,
                      title: 'Impulsa tu Canal',
                      subtitle: 'Conecta Twitch, TikTok, Kick y YouTube en tu perfil.',
                      badge: 'PRO',
                      badgeColor: AppTheme.hextechGold,
                      circularIcon: false,
                      borderRadius: 18,
                      padding: const EdgeInsets.all(15),
                      backgroundColor: AppTheme.cardDark.withValues(alpha: 0.9),
                      borderColor: AppTheme.hextechGold.withValues(alpha: 0.35),
                      onTap: () => widget.onOpenPromoteChannel?.call(),
                    ),
                    const SizedBox(height: 12),
                  ],

                  if (AppConfig.showIosLaunchCampaign &&
                      widget.onIosDonationSuccess != null)
                    IosLaunchBannerCard(
                      hasDonated: widget.hasDonatedIosLaunch,
                      onDonationSuccess: widget.onIosDonationSuccess!,
                    ),

                  const SizedBox(height: 24),
                  Text(
                    tr('brand_slogan'),
                    textAlign: TextAlign.center,
                    style: AppTypography.body(
                      fontSize: 14.0,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                      letterSpacing: 0.35,
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildThreeDayPassCard(String threeDayPrice) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppTheme.hextechGold.withValues(alpha: 0.18),
            AppTheme.surface,
          ],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: AppTheme.hextechGold.withValues(alpha: 0.78),
          width: 1.8,
        ),
        boxShadow: [
          BoxShadow(
            color: AppTheme.hextechGold.withValues(alpha: 0.14),
            blurRadius: 24,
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
                  color: AppTheme.hextechGold.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'PAGO ÚNICO • SIN SUSCRIPCIÓN',
                  style: AppTypography.display(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.hextechGold,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppTheme.hextechEmerald.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'IDEAL PARA PROBAR',
                  style: AppTypography.display(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.hextechEmerald,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Pase Express 3 Días',
            style: AppTypography.display(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                threeDayPrice,
                style: AppTypography.display(
                  fontSize: 34,
                  fontWeight: FontWeight.w900,
                  color: AppTheme.hextechGold,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'por 3 días completos',
                style: AppTypography.body(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.white70,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Sin renovación ni cobros automáticos. Desbloquea todo PRO al instante:',
            style: AppTypography.body(
              fontSize: 12.2,
              color: Colors.white60,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 14),
          const HextechCheckRow(
            text: 'Chat Coach Aureon (incluye chats dedicados desde el Libro de conocimientos e historial guardado)',
          ),
          const HextechCheckRow(
            text: 'Asistente Flotante de Draft con IA Local V4 y recomendaciones por parche',
          ),
          const HextechCheckRow(
            text: 'Laboratorio de Draft 5v5 con análisis completo y Build Adaptativa V4',
          ),
          const HextechCheckRow(
            text: 'Trivia ilimitada sin espera de 24 horas + Insignia y Aro PRO',
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              onPressed: (!AppConfig.enablePaymentPlans || _isPurchasing)
                  ? null
                  : _buyThreeDayPass,
              icon: _isPurchasing
                  ? const SizedBox.shrink()
                  : const Icon(Icons.flash_on_rounded, size: 19),
              label: _isPurchasing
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
                          : 'Activar 3 días por $threeDayPrice',
                      style: AppTypography.display(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.hextechGold,
                foregroundColor: Colors.black,
                disabledBackgroundColor: Colors.white12,
                disabledForegroundColor: Colors.white38,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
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
                  style: AppTypography.display(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.hextechGold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Actualmente Drafting está en lanzamiento MVP gratuito para que pruebes la app sin costo. Los planes de suscripción se habilitarán muy pronto.',
                  style: AppTypography.body(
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
                  style: AppTypography.display(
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
                  style: AppTypography.body(fontSize: 12.5, color: Colors.white70),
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
              style: AppTypography.display(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: selected ? Colors.black : Colors.white70,
              ),
            ),
            if (subtitle != null)
              Text(
                subtitle,
                style: AppTypography.body(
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
}
