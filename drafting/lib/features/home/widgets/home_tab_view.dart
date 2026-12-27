import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/config/app_config.dart';
import '../../../core/services/language_service.dart';
import '../../../core/services/native_service.dart';
import '../../../core/services/update_service.dart';
import '../../../shared/widgets/hextech_orb.dart';
import '../../../theme/app_theme.dart';

/// Vista principal de la pestaña central `Index` (Asistente de Draft).
/// Diseño limpio y minimalista: controles al aire libre, Orbe central protagonista
/// y gesto swipe-up en la zona inferior (`Info`) para el perfil de invocador.
class HomeTabView extends StatelessWidget {
  final bool isActive;
  final bool isPro;
  final String selectedGameMode;
  final String selectedOtpChampion;
  final bool localModelDownloaded;
  final bool localModelDownloading;
  final int localModelProgress;
  final double localModelSizeMb;
  final int briefUnreadNotificationsCount;
  final Map<String, dynamic>? liveEvent;

  final VoidCallback onOpenDrawer;
  final VoidCallback onOpenAppGuide;
  final VoidCallback onOpenSystemShowcase;
  final VoidCallback onOpenBugReport;
  final VoidCallback onOpenBriefNotifications;
  final VoidCallback onOpenStore;
  final VoidCallback onOpenSecurityInfo;
  final VoidCallback onOpenEvents;
  final VoidCallback onLocalModelTap;
  final VoidCallback onToggleService;
  final VoidCallback onOpenVoiceProfile;
  final VoidCallback onOpenOtpPicker;
  final VoidCallback onOpenMatchCard;
  final VoidCallback onOpenDailyChallenge;

  const HomeTabView({
    super.key,
    required this.isActive,
    required this.isPro,
    required this.selectedGameMode,
    required this.selectedOtpChampion,
    required this.localModelDownloaded,
    required this.localModelDownloading,
    required this.localModelProgress,
    required this.localModelSizeMb,
    required this.briefUnreadNotificationsCount,
    required this.liveEvent,
    required this.onOpenDrawer,
    required this.onOpenAppGuide,
    required this.onOpenSystemShowcase,
    required this.onOpenBugReport,
    required this.onOpenBriefNotifications,
    required this.onOpenStore,
    required this.onOpenSecurityInfo,
    required this.onOpenEvents,
    required this.onLocalModelTap,
    required this.onToggleService,
    required this.onOpenVoiceProfile,
    required this.onOpenOtpPicker,
    required this.onOpenMatchCard,
    required this.onOpenDailyChallenge,
  });

  void _handleSwipeUp(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -180) {
      HapticFeedback.lightImpact();
      onOpenVoiceProfile();
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = LanguageService.instance;

    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: const BoxDecoration(
        gradient: AppTheme.screenBackgroundGradient,
      ),
      child: SafeArea(
        child: Column(
          children: [
            _buildTopBar(context),
            const SizedBox(height: 6),
            _buildQuickPillsRow(),
            const SizedBox(height: 8),
            _buildUpdateBanner(lang),
            if (liveEvent != null) _buildLiveEventBanner(lang),
            const Spacer(flex: 2),
            Center(
              child: HextechOrb(
                isActive: isActive,
                onTap: onToggleService,
              ),
            ),
            const SizedBox(height: 22),
            _buildOrbStatusPill(lang),
            const SizedBox(height: 16),
            _buildSystemActionButtons(),
            Expanded(
              flex: 3,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onVerticalDragEnd: _handleSwipeUp,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    _buildBottomActionRow(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16.0, 4.0, 16.0, 10.0),
                      child: Text(
                        lang.tr('brand_slogan'),
                        textAlign: TextAlign.center,
                        style: AppTypography.body(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                          letterSpacing: 0.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16.0, 10.0, 18.0, 6.0),
      child: Row(
        children: [
          // Menú hamburguesa libre (sin rectángulo)
          InkWell(
            onTap: () {
              HapticFeedback.lightImpact();
              onOpenDrawer();
            },
            borderRadius: BorderRadius.circular(12),
            child: const Padding(
              padding: EdgeInsets.all(6),
              child: Icon(Icons.menu_rounded, color: Colors.white, size: 26),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            'Drafting',
            style: AppTypography.display(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
              color: Colors.white,
            ),
          ),

          const Spacer(),

          // Campanita libre (sin caja) centrada entre "Drafting" y PRO/FREE
          InkWell(
            onTap: onOpenBriefNotifications,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(
                    briefUnreadNotificationsCount > 0
                        ? Icons.notifications_active_rounded
                        : Icons.notifications_none_rounded,
                    color: AppTheme.hextechGold,
                    size: 24,
                  ),
                  if (briefUnreadNotificationsCount > 0)
                    Positioned(
                      right: -5,
                      top: -4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                        decoration: BoxDecoration(
                          color: AppTheme.hextechCrimson,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.black, width: 1.2),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          briefUnreadNotificationsCount > 99
                              ? '99+'
                              : '$briefUnreadNotificationsCount',
                          style: AppTypography.display(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),

          const Spacer(),

          // Estado brillante FREE / PRO (abre Tienda)
          _buildPlanStatusPill(),
        ],
      ),
    );
  }

  Widget _buildPlanStatusPill() {
    final List<Color> gradientColors = isPro
        ? const [AppColors.hextechYellowLight, AppTheme.hextechGold]
        : const [AppTheme.hextechCyan, AppTheme.hextechBlue];
    final Color glowColor = isPro ? AppTheme.hextechGold : AppTheme.hextechCyan;
    final Color textColor = isPro ? AppTheme.deepDarkBg : Colors.white;

    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onOpenStore();
      },
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 6),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: gradientColors,
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: Colors.white.withValues(alpha: isPro ? 0.55 : 0.35),
            width: 1.1,
          ),
          boxShadow: [
            BoxShadow(
              color: glowColor.withValues(alpha: 0.45),
              blurRadius: 12,
              spreadRadius: 0.5,
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isPro) ...[
              Icon(Icons.workspace_premium_rounded, color: textColor, size: 15),
              const SizedBox(width: 4),
            ],
            Text(
              isPro ? 'PRO' : 'FREE',
              style: AppTypography.display(
                fontSize: 13,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.0,
                color: textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickPillsRow() {
    final bool hasOtp = selectedOtpChampion.isNotEmpty;
    final Color otpAccent = hasOtp ? AppColors.hextechYellowLight : Colors.white70;
    final Color aiAccent = localModelDownloaded
        ? AppTheme.hextechEmerald
        : (localModelDownloading ? AppTheme.hextechCyan : Colors.white70);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Pill compacta Aureon 1 + descarga
          InkWell(
            onTap: onLocalModelTap,
            borderRadius: BorderRadius.circular(18),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: localModelDownloaded
                    ? AppTheme.hextechEmerald.withValues(alpha: 0.12)
                    : AppTheme.cardDark.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: localModelDownloaded
                      ? AppTheme.hextechEmerald.withValues(alpha: 0.5)
                      : Colors.white.withValues(alpha: 0.2),
                  width: 1.1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    localModelDownloading ? 'Aureon 1 ($localModelProgress%)' : 'Aureon 1',
                    style: AppTypography.display(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (localModelDownloading)
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppTheme.hextechCyan,
                      ),
                    )
                  else
                    Icon(
                      localModelDownloaded
                          ? Icons.check_circle_outline_rounded
                          : Icons.arrow_circle_down_rounded,
                      size: 17,
                      color: aiAccent,
                    ),
                ],
              ),
            ),
          ),

          const SizedBox(width: 10),

          // Pill compacta Campeón OTP
          Flexible(
            child: InkWell(
              onTap: onOpenOtpPicker,
              borderRadius: BorderRadius.circular(18),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                decoration: BoxDecoration(
                  color: hasOtp
                      ? AppTheme.hextechGold.withValues(alpha: 0.14)
                      : AppTheme.cardDark.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: hasOtp
                        ? AppColors.hextechYellowLight.withValues(alpha: 0.55)
                        : Colors.white.withValues(alpha: 0.2),
                    width: 1.1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasOtp) ...[
                      Icon(Icons.star_rounded, size: 15, color: otpAccent),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(
                        hasOtp ? selectedOtpChampion : 'Campeón OTP',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.display(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: hasOtp ? AppColors.hextechYellowLight : Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomActionRow() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20.0, 0, 20.0, 14.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // Esquina izquierda: solo el escudo verde al aire libre
          Expanded(
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Tooltip(
                message: '100% Seguro · Solo lectura visual · No banea',
                child: InkWell(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onOpenSecurityInfo();
                  },
                  borderRadius: BorderRadius.circular(14),
                  child: const Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(
                      Icons.verified_user_outlined,
                      color: AppTheme.hextechEmerald,
                      size: 24,
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Centro: ^^ Info (swipe up o tap para perfil / Mi Nombre WR y línea)
          InkWell(
            onTap: () {
              HapticFeedback.lightImpact();
              onOpenVoiceProfile();
            },
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.keyboard_double_arrow_up_rounded,
                    color: Colors.white.withValues(alpha: 0.78),
                    size: 20,
                  ),
                  Text(
                    'Info',
                    style: AppTypography.display(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: Colors.white.withValues(alpha: 0.88),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Esquina derecha: Guía + birrete de estudio (al aire libre)
          Expanded(
            child: Align(
              alignment: Alignment.bottomRight,
              child: InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  onOpenAppGuide();
                },
                borderRadius: BorderRadius.circular(14),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Guía',
                        style: AppTypography.display(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white.withValues(alpha: 0.88),
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(
                        Icons.school_rounded,
                        color: AppTheme.hextechCyan,
                        size: 23,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUpdateBanner(LanguageService lang) {
    return ValueListenableBuilder<AppUpdateStatus?>(
      valueListenable: UpdateService.instance.updateStatus,
      builder: (context, updateInfo, _) {
        if (updateInfo == null || !updateInfo.hasUpdate) {
          return const SizedBox.shrink();
        }
        final bool isReady = updateInfo.isDownloaded;
        final bool isDownloading = updateInfo.isDownloading;
        final Color bannerColor =
            isReady ? AppTheme.hextechEmerald : AppTheme.hextechCyan;
        final String bannerText = isDownloading
            ? '${lang.tr("home_update_banner", {"version": updateInfo.latestVersionName})} (${updateInfo.downloadProgress}%)'
            : lang.tr('home_update_banner', {'version': updateInfo.latestVersionName});

        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: InkWell(
            onTap: () => UpdateService.instance.onBannerTapped(
              context,
              updateInfo,
              langCode: lang.currentLanguage,
            ),
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                gradient: LinearGradient(
                  colors: [
                    bannerColor.withValues(alpha: 0.22),
                    AppTheme.hextechEmerald.withValues(alpha: 0.16),
                  ],
                ),
                border: Border.all(
                  color: bannerColor.withValues(alpha: 0.55),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    isReady
                        ? Icons.install_mobile_rounded
                        : Icons.system_update_rounded,
                    color: bannerColor,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      bannerText,
                      style: AppTypography.display(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: bannerColor,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      lang.tr('home_update_btn'),
                      style: AppTypography.display(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.deepDarkBg,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLiveEventBanner(LanguageService lang) {
    final event = liveEvent!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: InkWell(
        onTap: () {
          final url = (event['action_url'] ?? '').toString();
          if (url.isNotEmpty) {
            NativeService.openExternalUrl(url);
          } else {
            onOpenEvents();
          }
        },
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: LinearGradient(
              colors: [
                AppTheme.hextechCrimson.withValues(alpha: 0.28),
                AppTheme.background,
              ],
            ),
            border: Border.all(color: AppTheme.hextechCrimson, width: 1.2),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.hextechCrimson,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  lang.tr('home_live_badge'),
                  style: AppTypography.display(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  (event['title'] ?? '').toString(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.display(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              const Icon(
                Icons.open_in_new_rounded,
                color: AppTheme.hextechCrimson,
                size: 17,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSystemActionButtons() {
    final showTopRow =
        AppConfig.enableMatchAnalysis || AppConfig.enableDailyChallenge;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showTopRow) ...[
            Row(
              children: [
                if (AppConfig.enableMatchAnalysis)
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        onOpenMatchCard();
                      },
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        decoration: BoxDecoration(
                          color: AppTheme.hextechCyan.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: AppTheme.hextechCyan.withValues(alpha: 0.55),
                            width: 1.2,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.add_photo_alternate_rounded,
                              size: 17,
                              color: AppTheme.hextechCyan,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Analizar partida',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.display(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (AppConfig.enableMatchAnalysis && AppConfig.enableDailyChallenge)
                  const SizedBox(width: 10),
                if (AppConfig.enableDailyChallenge)
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        onOpenDailyChallenge();
                      },
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        decoration: BoxDecoration(
                          color: AppTheme.hextechGold.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: AppTheme.hextechGold.withValues(alpha: 0.55),
                            width: 1.2,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.local_fire_department_rounded,
                              size: 17,
                              color: AppTheme.hextechGold,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Reto diario',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.display(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              onOpenSystemShowcase();
            },
            borderRadius: BorderRadius.circular(18),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              decoration: BoxDecoration(
                color: AppTheme.hextechCyan.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: AppTheme.hextechCyan.withValues(alpha: 0.48),
                  width: 1.1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.auto_awesome_rounded,
                    size: 16,
                    color: AppTheme.hextechCyan,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    'Lo que hace el sistema',
                    style: AppTypography.display(
                      fontSize: 12.8,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              onOpenBugReport();
            },
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.add_a_photo_outlined,
                    size: 14,
                    color: AppColors.hextechYellowLight.withValues(alpha: 0.9),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Si el sistema se equivocó, envía tus capturas',
                      textAlign: TextAlign.center,
                      style: AppTypography.body(
                        fontSize: 11.6,
                        fontWeight: FontWeight.w600,
                        color: AppColors.hextechYellowLight.withValues(alpha: 0.92),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrbStatusPill(LanguageService lang) {
    final bool isPc = selectedGameMode == 'lol_pc';
    final bool isLocked = !isPro;
    final Color statusColor = isLocked
        ? AppTheme.hextechGold
        : (isPc
            ? AppTheme.accent
            : (isActive ? AppTheme.hextechEmerald : Colors.white70));

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: isLocked
            ? AppTheme.hextechGold.withValues(alpha: 0.14)
            : (isPc
                ? AppTheme.accent.withValues(alpha: 0.15)
                : (isActive
                    ? AppTheme.hextechEmerald.withValues(alpha: 0.15)
                    : Colors.white.withValues(alpha: 0.05))),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isLocked
              ? AppTheme.hextechGold.withValues(alpha: 0.45)
              : (isPc
                  ? AppTheme.accent.withValues(alpha: 0.4)
                  : (isActive
                      ? AppTheme.hextechEmerald.withValues(alpha: 0.4)
                      : Colors.white.withValues(alpha: 0.14))),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isLocked)
            const Icon(Icons.lock_rounded, size: 14, color: AppTheme.hextechGold)
          else
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isPc
                    ? AppTheme.accent
                    : (isActive ? AppTheme.hextechEmerald : Colors.white54),
                boxShadow: [
                  BoxShadow(
                    color: (isPc
                            ? AppTheme.accent
                            : (isActive ? AppTheme.hextechEmerald : Colors.white24))
                        .withValues(alpha: 0.8),
                    blurRadius: 8,
                  ),
                ],
              ),
            ),
          const SizedBox(width: 8),
          Text(
            isLocked
                ? 'Requiere Drafting Pass PRO'
                : (isPc
                    ? 'Apunta la cámara al monitor de tu PC'
                    : (isActive
                        ? lang.tr('home_status_active')
                        : lang.tr('home_status_idle'))),
            style: AppTypography.body(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: statusColor,
            ),
          ),
        ],
      ),
    );
  }
}
