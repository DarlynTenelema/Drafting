import 'dart:async';
import 'hextech_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/services/iap_service.dart';
import '../../theme/app_theme.dart';
import '../utils/app_snackbar.dart';

/// Utilidad centralizada para la campaña "Salida a iOS" (abierta hasta el 31 de diciembre).
/// Controla el temporizador regresivo y el semáforo de urgencia:
/// - > 10 días: Verde (AppTheme.hextechEmerald)
/// - 6 a 10 días: Amarillo / Ámbar (AppTheme.hextechAmber)
/// - <= 5 días: Rojo (AppTheme.hextechCrimson) + aviso de expiración inminente
part 'ios_launch_campaign.dart';
part 'ios_launch_banner_card.dart';

class IosLaunchDonationSheet extends StatefulWidget {
  final VoidCallback? onDonationSuccess;

  const IosLaunchDonationSheet({
    super.key,
    this.onDonationSuccess,
  });

  static Future<void> show(
    BuildContext context, {
    VoidCallback? onDonationSuccess,
  }) {
    HapticFeedback.selectionClick();
    return HextechModalSheet.show<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => IosLaunchDonationSheet(
        onDonationSuccess: onDonationSuccess,
      ),
    );
  }

  @override
  State<IosLaunchDonationSheet> createState() => _IosLaunchDonationSheetState();
}

class _IosLaunchDonationSheetState extends State<IosLaunchDonationSheet> {
  StreamSubscription<IapPurchaseResult>? _iapSub;
  Timer? _countdownTicker;
  bool _isPurchasing = false;
  bool _donatedSuccessfully = false;

  static const List<_CampaignBenefit> _benefits = [
    _CampaignBenefit(
      icon: Icons.offline_pin_rounded,
      color: AppTheme.hextechEmerald,
      title: 'Videos 100% offline',
      subtitle: 'Hasta 100 Reels al día sin conexión',
    ),
    _CampaignBenefit(
      icon: Icons.all_inclusive_rounded,
      color: AppColors.hextechOrangeLight,
      title: 'Trivia sin tiempo de espera',
      subtitle: 'Uso ilimitado sin esperar 24 horas',
    ),
    _CampaignBenefit(
      icon: Icons.rocket_launch_rounded,
      color: AppTheme.hextechPink,
      title: 'Muestra tus redes sociales',
      subtitle: 'Twitch, TikTok, Facebook, Kick y YouTube en tu perfil',
    ),
    _CampaignBenefit(
      icon: Icons.verified_user_rounded,
      color: AppColors.hextechCyanAlt,
      title: 'Insignia Pro de Drafting Pass',
      subtitle: 'Círculo luminoso alrededor de tu foto en toda la app',
    ),
    _CampaignBenefit(
      icon: Icons.auto_awesome_rounded,
      color: AppTheme.hextechPurple,
      title: 'Chat Coach para tus partidas',
      subtitle: 'Analiza builds, matchups y decisiones con IA',
    ),
    _CampaignBenefit(
      icon: Icons.forum_rounded,
      color: AppTheme.hextechCyan,
      title: 'Acceso al muro social',
      subtitle: 'Publica y conecta con la comunidad de Wild Rift',
    ),
    _CampaignBenefit(
      icon: Icons.emoji_events_rounded,
      color: AppTheme.hextechGold,
      title: 'Entradas a todos los torneos',
      subtitle: 'Participa en cada torneo organizado por Drafting',
    ),
    _CampaignBenefit(
      icon: Icons.construction_rounded,
      color: AppTheme.accent,
      title: 'Todas nuestras futuras herramientas',
      subtitle: 'Acceso automático a cada nueva función que lancemos',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _initIap();
    _countdownTicker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _countdownTicker?.cancel();
    _iapSub?.cancel();
    super.dispose();
  }

  Future<void> _initIap() async {
    await InAppPurchaseService.instance.initialize();
    if (mounted) {
      setState(() {});
    }
    _iapSub = InAppPurchaseService.instance.onPurchaseResult.listen((result) {
      if (!mounted) return;
      if (result.productId != null &&
          result.productId != InAppPurchaseService.donateIosLaunch) {
        return;
      }

      setState(() => _isPurchasing = false);

      if (result.success) {
        HapticFeedback.heavyImpact();
        setState(() => _donatedSuccessfully = true);
        widget.onDonationSuccess?.call();
      } else if (result.message != null &&
          result.message!.isNotEmpty &&
          !result.message!.toLowerCase().contains('cancel')) {
        AppSnackBar.showError(context, result.message!);
      }
    });
  }

  Future<void> _startDonation() async {
    if (_isPurchasing) return;
    HapticFeedback.mediumImpact();
    setState(() => _isPurchasing = true);

    final launched = await InAppPurchaseService.instance.buyPack(
      InAppPurchaseService.donateIosLaunch,
    );
    if (!launched && mounted) {
      setState(() => _isPurchasing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final iap = InAppPurchaseService.instance;
    final priceLabel = iap.getDisplayPrice(
      InAppPurchaseService.donateIosLaunch,
      '\$0.99',
    );
    final maxHeight = MediaQuery.of(context).size.height * 0.88;
    final now = DateTime.now();
    final Color urgencyColor = IosLaunchCampaign.urgencyColor(now);

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: BoxDecoration(
        color: AppTheme.background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(
          top: BorderSide(
            color: urgencyColor.withValues(alpha: 0.7),
            width: 1.6,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: urgencyColor.withValues(alpha: 0.16),
            blurRadius: 28,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: _donatedSuccessfully
            ? _buildSuccessView(priceLabel)
            : _buildOfferContent(priceLabel, now),
      ),
    );
  }

  Widget _buildOfferContent(String priceLabel, DateTime now) {
    final Color urgencyColor = IosLaunchCampaign.urgencyColor(now);
    final bool isRed = IosLaunchCampaign.isCritical(now);
    final String countdown = IosLaunchCampaign.formatCountdown(now);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Drag handle
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 4),
          child: Container(
            width: 42,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ),

        // Scrollable body
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Header card "Salida a iOS"
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        urgencyColor.withValues(alpha: 0.22),
                        AppTheme.surface,
                        AppTheme.hextechCyan.withValues(alpha: 0.10),
                      ],
                    ),
                    border: Border.all(
                      color: urgencyColor.withValues(alpha: 0.50),
                      width: 1.2,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: urgencyColor.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: urgencyColor.withValues(alpha: 0.5),
                              ),
                            ),
                            child: Icon(
                              Icons.phone_iphone_rounded,
                              color: urgencyColor,
                              size: 26,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: urgencyColor.withValues(alpha: 0.2),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    'META COMUNIDAD • +2,400 ANDROID',
                                    style: AppTypography.display(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.7,
                                      color: urgencyColor,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  'Salida a iOS',
                                  style: AppTypography.display(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                    height: 1.1,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(
                              Icons.close_rounded,
                              color: Colors.white54,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Apóyanos con solo $priceLabel USD para lanzar Drafting en iOS. '
                        'A cambio recibirás 2 MESES GRATIS (enero y febrero) y la insignia PRO de Drafting Pass.',
                        style: AppTypography.body(
                          fontSize: 13.2,
                          color: Colors.white.withValues(alpha: 0.88),
                          height: 1.42,
                        ),
                      ),
                      const SizedBox(height: 12),
                      // Anclaje de precio: $1.98 tachado -> $0.99 (Ahorra 50%)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            '\$1.98',
                            style: AppTypography.display(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Colors.white54,
                              decoration: TextDecoration.lineThrough,
                              decorationColor: Colors.white54,
                              decorationThickness: 2,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            priceLabel,
                            style: AppTypography.display(
                              fontSize: 26,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                              height: 1.0,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.hextechEmerald.withValues(alpha: 0.22),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: AppTheme.hextechEmerald.withValues(alpha: 0.6),
                              ),
                            ),
                            child: Text(
                              'AHORRA 50% • 2x1',
                              style: AppTypography.display(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.5,
                                color: AppTheme.hextechEmerald,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.28),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: urgencyColor.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isRed
                                  ? Icons.local_fire_department_rounded
                                  : Icons.timer_rounded,
                              color: urgencyColor,
                              size: 16,
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                isRed
                                    ? '¡¡La oferta está a punto de expirar!!'
                                    : 'Oferta abierta hasta el 31 de diciembre',
                                style: AppTypography.body(
                                  fontSize: 11.6,
                                  fontWeight:
                                      isRed ? FontWeight.w800 : FontWeight.w600,
                                  color: isRed
                                      ? AppColors.hextechCrimsonLight
                                      : Colors.white70,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              countdown,
                              style: AppTypography.display(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w900,
                                color: urgencyColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 14),

                // 2. Una sola tarjeta limpia y ordenada con todos los beneficios (estilo StoreScreen)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
                  decoration: BoxDecoration(
                    color: AppTheme.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: AppTheme.hextechCyan.withValues(alpha: 0.35),
                      width: 1.2,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.card_giftcard_rounded,
                            color: AppTheme.hextechCyan,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Incluye 2 meses gratis • Todo por $priceLabel',
                              style: AppTypography.display(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Divider(color: Colors.white12, height: 1),
                      const SizedBox(height: 12),
                      ...List.generate(_benefits.length, (index) {
                        final benefit = _benefits[index];
                        final isLast = index == _benefits.length - 1;
                        return Padding(
                          padding: EdgeInsets.only(bottom: isLast ? 0 : 11),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: Icon(
                                  benefit.icon,
                                  color: benefit.color,
                                  size: 18,
                                ),
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      benefit.title,
                                      style: AppTypography.display(
                                        fontSize: 13.8,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        height: 1.2,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      benefit.subtitle,
                                      style: AppTypography.body(
                                        fontSize: 12,
                                        color: Colors.white60,
                                        height: 1.3,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Padding(
                                padding: EdgeInsets.only(top: 2),
                                child: Icon(
                                  Icons.check_rounded,
                                  color: AppTheme.hextechEmerald,
                                  size: 16,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        // Bottom sticky CTA
        Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          decoration: BoxDecoration(
            color: AppTheme.deepDarkBg,
            border: Border(
              top: BorderSide(
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed: _isPurchasing ? null : _startDonation,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: urgencyColor,
                    foregroundColor: isRed ? Colors.white : Colors.black,
                    disabledBackgroundColor: Colors.white12,
                    disabledForegroundColor: Colors.white38,
                    elevation: 6,
                    shadowColor: urgencyColor.withValues(alpha: 0.45),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  child: _isPurchasing
                      ? SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: isRed ? Colors.white : Colors.black,
                          ),
                        )
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.favorite_rounded, size: 20),
                            const SizedBox(width: 8),
                            Text(
                              'Donar $priceLabel USD • Apoyar Salida a iOS',
                              style: AppTypography.display(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Pago único seguro a través de Google Play • Sin cobros recurrentes',
                textAlign: TextAlign.center,
                style: AppTypography.body(
                  fontSize: 11.2,
                  color: Colors.white54,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSuccessView(String priceLabel) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppTheme.hextechEmerald.withValues(alpha: 0.16),
              border: Border.all(
                color: AppTheme.hextechEmerald.withValues(alpha: 0.55),
                width: 1.5,
              ),
            ),
            child: const Icon(
              Icons.sentiment_very_satisfied_rounded,
              color: AppTheme.hextechEmerald,
              size: 48,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '¡Gracias por tu aporte :D!',
            textAlign: TextAlign.center,
            style: AppTypography.display(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Tu aporte de $priceLabel USD fue registrado con éxito. Recibirás 2 meses gratis (enero y febrero) con todos los beneficios activados en tu cuenta.',
            textAlign: TextAlign.center,
            style: AppTypography.body(
              fontSize: 13.5,
              color: Colors.white70,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 22),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton(
              onPressed: () => Navigator.of(context).pop(),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.hextechCyan,
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(
                '¡Genial, gracias!',
                style: AppTypography.display(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

