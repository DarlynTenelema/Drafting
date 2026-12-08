import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/services/iap_service.dart';
import '../../theme/app_theme.dart';
import '../utils/app_snackbar.dart';

/// Utilidad centralizada para la campaña "Salida a iOS" (abierta hasta el 31 de diciembre).
/// Controla el temporizador regresivo y el semáforo de urgencia:
/// - > 10 días: Verde (AppTheme.hextechEmerald)
/// - 6 a 10 días: Amarillo / Ámbar (AppTheme.hextechAmber)
/// - <= 5 días: Rojo (AppTheme.hextechCrimson) + aviso de expiración inminente
class IosLaunchCampaign {
  IosLaunchCampaign._();

  static final DateTime campaignStart = DateTime(2026, 12, 8);
  static final DateTime deadline = DateTime(2026, 12, 31, 23, 59, 59);

  static const int goal = 700;
  static const int baseCount = 279;
  static const int dailyStep = 20;
  static const int preDeadlineCap = 688; // 31 dic: faltan exactamente 12 (688/700)
  static const int donorBoost = 28; // Al donar sube de 279 -> 307 (+28)

  static int supporterCount({required bool hasDonated, DateTime? now}) {
    final current = now ?? DateTime.now();
    final today = DateTime(current.year, current.month, current.day);
    final daysElapsed = today.difference(campaignStart).inDays;
    final safeDays = daysElapsed < 0 ? 0 : daysElapsed;

    int count = baseCount + (safeDays * dailyStep);
    if (count > preDeadlineCap) count = preDeadlineCap;
    if (current.month == 12 && current.day >= 31) {
      count = preDeadlineCap;
    }

    if (hasDonated) {
      count += donorBoost;
      if (count > goal) count = goal;
    }
    return count;
  }

  static double progressRatio({required bool hasDonated, DateTime? now}) {
    final count = supporterCount(hasDonated: hasDonated, now: now);
    return (count / goal).clamp(0.0, 1.0);
  }

  static Duration remaining([DateTime? now]) {
    final current = now ?? DateTime.now();
    final diff = deadline.difference(current);
    return diff.isNegative ? Duration.zero : diff;
  }

  static bool isExpired([DateTime? now]) => remaining(now) == Duration.zero;

  static int daysLeft([DateTime? now]) => remaining(now).inDays;

  /// Verde (> 10 días) -> Amarillo (6-10 días) -> Rojo (<= 5 días)
  static Color urgencyColor([DateTime? now]) {
    final days = daysLeft(now);
    if (days <= 5) return AppTheme.hextechCrimson;
    if (days <= 10) return AppTheme.hextechAmber;
    return AppTheme.hextechEmerald;
  }

  static bool isCritical([DateTime? now]) => daysLeft(now) <= 5;

  static String formatCountdown([DateTime? now]) {
    final diff = remaining(now);
    if (diff == Duration.zero) return 'Finalizada';
    final days = diff.inDays;
    final hours = diff.inHours % 24;
    final minutes = diff.inMinutes % 60;
    if (days > 0) {
      return '${days}d ${hours.toString().padLeft(2, '0')}h';
    }
    return '${hours}h ${minutes.toString().padLeft(2, '0')}m';
  }
}

/// Tarjeta exterior de la campaña "Salida a iOS" para el IndexScreen.
/// - Más ancha y visible, con temporizador en vivo hasta el 31 de diciembre.
/// - Cambia de color automáticamente: Verde (>10d) -> Amarillo (<=10d) -> Rojo (<=5d).
/// - En fase roja agrega "¡¡La oferta está a punto de expirar!!".
/// - Si el usuario ya donó, muestra "Gracias por tu aporte :D" con ícono feliz.
class IosLaunchBannerCard extends StatefulWidget {
  final bool hasDonated;
  final VoidCallback onDonationSuccess;

  const IosLaunchBannerCard({
    super.key,
    required this.hasDonated,
    required this.onDonationSuccess,
  });

  @override
  State<IosLaunchBannerCard> createState() => _IosLaunchBannerCardState();
}

class _IosLaunchBannerCardState extends State<IosLaunchBannerCard> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.hasDonated) {
      return _buildThankYouCard();
    }

    final now = DateTime.now();
    if (IosLaunchCampaign.isExpired(now)) {
      return const SizedBox.shrink();
    }

    final Color accent = IosLaunchCampaign.urgencyColor(now);
    final bool isRed = IosLaunchCampaign.isCritical(now);
    final String countdown = IosLaunchCampaign.formatCountdown(now);
    final int days = IosLaunchCampaign.daysLeft(now);
    final String daysText = days > 0
        ? 'Faltan $countdown'
        : 'Quedan $countdown';
    final int supporters = IosLaunchCampaign.supporterCount(
      hasDonated: false,
      now: now,
    );
    final int remainingToGoal = IosLaunchCampaign.goal - supporters;
    final double progress = IosLaunchCampaign.progressRatio(
      hasDonated: false,
      now: now,
    );
    final bool isLastDayGoal = remainingToGoal <= 12;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: InkWell(
        onTap: () => IosLaunchDonationSheet.show(
          context,
          onDonationSuccess: widget.onDonationSuccess,
        ),
        borderRadius: BorderRadius.circular(18),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                accent.withValues(alpha: isRed ? 0.28 : 0.20),
                AppTheme.surface.withValues(alpha: 0.88),
              ],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: accent.withValues(alpha: isRed ? 0.85 : 0.62),
              width: isRed ? 1.5 : 1.25,
            ),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: isRed ? 0.26 : 0.14),
                blurRadius: isRed ? 16 : 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.20),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Icon(
                      Icons.phone_iphone_rounded,
                      color: accent,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Salida a iOS',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.outfit(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          isRed
                              ? '¡¡La oferta está a punto de expirar!!'
                              : 'Se usuario Pro durante los meses de Enero y Febrero',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 11.2,
                            fontWeight: isRed ? FontWeight.w800 : FontWeight.w500,
                            color: isRed ? const Color(0xFFFCA5A5) : Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Text(
                      '\$0.99',
                      style: GoogleFonts.outfit(
                        fontSize: 12.2,
                        fontWeight: FontWeight.w900,
                        color: isRed ? Colors.white : AppTheme.deepDarkBg,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 9),
              // Barra de progreso colectiva (Meta: 700)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.groups_rounded,
                        color: accent,
                        size: 14,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '$supporters / ${IosLaunchCampaign.goal} apoyos',
                        style: GoogleFonts.outfit(
                          fontSize: 11.4,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        isLastDayGoal
                            ? '¡Solo faltan $remainingToGoal para la meta!'
                            : '${(progress * 100).round()}% de la meta',
                        style: GoogleFonts.inter(
                          fontSize: 10.6,
                          fontWeight: isLastDayGoal ? FontWeight.w800 : FontWeight.w600,
                          color: isLastDayGoal ? const Color(0xFFFCA5A5) : accent,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 6,
                      backgroundColor: Colors.white.withValues(alpha: 0.10),
                      valueColor: AlwaysStoppedAnimation<Color>(accent),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.26),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: accent.withValues(alpha: 0.30),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      isRed ? Icons.local_fire_department_rounded : Icons.timer_rounded,
                      color: accent,
                      size: 14,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      daysText,
                      style: GoogleFonts.outfit(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: accent,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      'Disponible hasta el 31 de dic',
                      style: GoogleFonts.inter(
                        fontSize: 10.6,
                        color: Colors.white60,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildThankYouCard() {
    final now = DateTime.now();
    final int supporters = IosLaunchCampaign.supporterCount(
      hasDonated: true,
      now: now,
    );
    final double progress = IosLaunchCampaign.progressRatio(
      hasDonated: true,
      now: now,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppTheme.hextechEmerald.withValues(alpha: 0.20),
              AppTheme.surface.withValues(alpha: 0.85),
            ],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: AppTheme.hextechEmerald.withValues(alpha: 0.55),
            width: 1.25,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.hextechEmerald.withValues(alpha: 0.20),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.sentiment_very_satisfied_rounded,
                    color: AppTheme.hextechEmerald,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Gracias por tu aporte :D',
                        style: GoogleFonts.outfit(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Insignia Pro • 2 meses gratis.',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 11.2,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(
                  Icons.verified_rounded,
                  color: AppTheme.hextechEmerald,
                  size: 20,
                ),
              ],
            ),
            const SizedBox(height: 9),
            Row(
              children: [
                const Icon(
                  Icons.groups_rounded,
                  color: AppTheme.hextechEmerald,
                  size: 14,
                ),
                const SizedBox(width: 5),
                Text(
                  '$supporters / ${IosLaunchCampaign.goal} apoyos hacia iOS',
                  style: GoogleFonts.outfit(
                    fontSize: 11.2,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const Spacer(),
                Text(
                  '${(progress * 100).round()}%',
                  style: GoogleFonts.outfit(
                    fontSize: 11.2,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.hextechEmerald,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 5.5,
                backgroundColor: Colors.white.withValues(alpha: 0.10),
                valueColor: const AlwaysStoppedAnimation<Color>(
                  AppTheme.hextechEmerald,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tarjeta modal (Bottom Sheet) de campaña de donación "Salida a iOS".
/// Muestra todos los beneficios de los 2 meses gratis (enero y febrero) por $0.99 USD
/// en una sola tarjeta limpia y ordenada, e inicia Google Play Billing (`donate_ios_launch`).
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
    return showModalBottomSheet<void>(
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
      color: Color(0xFFFB923C),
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
      color: Color(0xFF00B4FF),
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
                                    style: GoogleFonts.outfit(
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
                                  style: GoogleFonts.outfit(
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
                        style: GoogleFonts.inter(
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
                            style: GoogleFonts.outfit(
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
                            style: GoogleFonts.outfit(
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
                              style: GoogleFonts.outfit(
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
                                style: GoogleFonts.inter(
                                  fontSize: 11.6,
                                  fontWeight:
                                      isRed ? FontWeight.w800 : FontWeight.w600,
                                  color: isRed
                                      ? const Color(0xFFFCA5A5)
                                      : Colors.white70,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              countdown,
                              style: GoogleFonts.outfit(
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
                              style: GoogleFonts.outfit(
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
                                      style: GoogleFonts.outfit(
                                        fontSize: 13.8,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        height: 1.2,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      benefit.subtitle,
                                      style: GoogleFonts.inter(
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
                              style: GoogleFonts.outfit(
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
                style: GoogleFonts.inter(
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
            style: GoogleFonts.outfit(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'Tu aporte de $priceLabel USD fue registrado con éxito. Recibirás 2 meses gratis (enero y febrero) con todos los beneficios activados en tu cuenta.',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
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
                style: GoogleFonts.outfit(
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

class _CampaignBenefit {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;

  const _CampaignBenefit({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
  });
}
