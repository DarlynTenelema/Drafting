part of 'ios_launch_donation_sheet.dart';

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
                          style: AppTypography.display(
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
                          style: AppTypography.body(
                            fontSize: 11.2,
                            fontWeight: isRed ? FontWeight.w800 : FontWeight.w500,
                            color: isRed ? AppColors.hextechCrimsonLight : Colors.white70,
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
                      style: AppTypography.display(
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
                        style: AppTypography.display(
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
                        style: AppTypography.body(
                          fontSize: 10.6,
                          fontWeight: isLastDayGoal ? FontWeight.w800 : FontWeight.w600,
                          color: isLastDayGoal ? AppColors.hextechCrimsonLight : accent,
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
                      style: AppTypography.display(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: accent,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      'Disponible hasta el 31 de dic',
                      style: AppTypography.body(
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
                        style: AppTypography.display(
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
                        style: AppTypography.body(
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
                  style: AppTypography.display(
                    fontSize: 11.2,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const Spacer(),
                Text(
                  '${(progress * 100).round()}%',
                  style: AppTypography.display(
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
