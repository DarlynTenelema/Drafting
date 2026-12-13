import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/services/language_service.dart';
import '../../../core/services/native_service.dart';
import '../../../core/services/update_service.dart';
import '../../../core/services/wr_math_engine_service.dart';
import '../../../shared/widgets/hextech_orb.dart';
import '../../../theme/app_theme.dart';

/// Vista principal de la pestaña central `Index` (Asistente de Draft).
/// Desacoplada del Shell de navegación (`IndexScreen`) para facilitar cambios de UI/UX.
class HomeTabView extends StatelessWidget {
  final bool isActive;
  final String selectedGameMode;
  final String selectedMainRole;
  final String selectedOtpChampion;
  final bool localModelDownloaded;
  final bool localModelDownloading;
  final int localModelProgress;
  final double localModelSizeMb;
  final int briefUnreadNotificationsCount;
  final Map<String, dynamic>? liveEvent;

  final VoidCallback onOpenDrawer;
  final VoidCallback onOpenAppGuide;
  final VoidCallback onOpenBriefNotifications;
  final ValueChanged<String> onGameModeChanged;
  final ValueChanged<String> onMainRoleChanged;
  final VoidCallback onOpenSecurityInfo;
  final VoidCallback onOpenEvents;
  final VoidCallback onLocalModelTap;
  final VoidCallback onToggleService;
  final VoidCallback onOpenLolPcScanner;
  final VoidCallback onOpenVoiceProfile;
  final VoidCallback onOpenOtpPicker;

  const HomeTabView({
    super.key,
    required this.isActive,
    required this.selectedGameMode,
    required this.selectedMainRole,
    required this.selectedOtpChampion,
    required this.localModelDownloaded,
    required this.localModelDownloading,
    required this.localModelProgress,
    required this.localModelSizeMb,
    required this.briefUnreadNotificationsCount,
    required this.liveEvent,
    required this.onOpenDrawer,
    required this.onOpenAppGuide,
    required this.onOpenBriefNotifications,
    required this.onGameModeChanged,
    required this.onMainRoleChanged,
    required this.onOpenSecurityInfo,
    required this.onOpenEvents,
    required this.onLocalModelTap,
    required this.onToggleService,
    required this.onOpenLolPcScanner,
    required this.onOpenVoiceProfile,
    required this.onOpenOtpPicker,
  });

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
            const SizedBox(height: 8),
            _buildUpdateBanner(lang),
            if (liveEvent != null) _buildLiveEventBanner(lang),
            _buildLocalAiCard(),
            const Spacer(flex: 2),
            Center(
              child: selectedGameMode == 'wild_rift'
                  ? HextechOrb(
                      isActive: isActive,
                      onTap: onToggleService,
                    )
                  : HextechOrb(
                      isActive: true,
                      onTap: onOpenLolPcScanner,
                      label: 'ESCANEAR',
                      icon: Icons.photo_camera_rounded,
                      customOrbColor: AppTheme.accent,
                      customGlowColor: AppColors.accentDark,
                    ),
            ),
            const SizedBox(height: 24),
            _buildOrbStatusPill(lang),
            const SizedBox(height: 22),
            _buildQuickMatchProfileCard(),
            const Spacer(flex: 2),
            Padding(
              padding: const EdgeInsets.only(bottom: 14.0),
              child: InkWell(
                onTap: onOpenSecurityInfo,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppTheme.hextechEmerald.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: AppTheme.hextechEmerald.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.verified_user_rounded,
                        color: AppTheme.hextechEmerald,
                        size: 14,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '100% Seguro · Solo lectura visual · No banea',
                        style: AppTypography.body(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.hextechEmeraldLight,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    final bool isWildRift = selectedGameMode == 'wild_rift';
    final Color modeColor = isWildRift ? AppTheme.hextechCyan : AppTheme.hextechGold;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              InkWell(
                onTap: () {
                  HapticFeedback.lightImpact();
                  onOpenDrawer();
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.hextechCyan.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: AppTheme.hextechCyan.withValues(alpha: 0.35),
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.hextechCyan.withValues(alpha: 0.2),
                        blurRadius: 8,
                      ),
                    ],
                  ),
                  child: const Icon(Icons.menu_rounded, color: Colors.white, size: 22),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'Drafting',
                style: AppTypography.display(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: onOpenAppGuide,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.14),
                      width: 1.1,
                    ),
                  ),
                  child: const Icon(
                    Icons.help_outline_rounded,
                    color: Colors.white70,
                    size: 18,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: onOpenBriefNotifications,
                borderRadius: BorderRadius.circular(10),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: AppTheme.hextechGold.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppTheme.hextechGold.withValues(alpha: 0.45),
                          width: 1.1,
                        ),
                      ),
                      child: const Icon(
                        Icons.notifications_none_rounded,
                        color: AppTheme.hextechGold,
                        size: 18,
                      ),
                    ),
                    if (briefUnreadNotificationsCount > 0)
                      Positioned(
                        right: -5,
                        top: -5,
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
            ],
          ),

          // Selector Wild Rift / LoL PC
          Theme(
            data: Theme.of(context).copyWith(cardColor: AppTheme.surface),
            child: PopupMenuButton<String>(
              tooltip: 'Modo de Consulta',
              offset: const Offset(0, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: modeColor.withValues(alpha: 0.4),
                  width: 1.2,
                ),
              ),
              color: AppColors.background,
              onSelected: onGameModeChanged,
              itemBuilder: (context) => [
                PopupMenuItem<String>(
                  value: 'wild_rift',
                  child: Row(
                    children: [
                      Image.asset(
                        'assets/images/logo_wild_rift.png',
                        height: 24,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'Wild Rift',
                        style: AppTypography.display(
                          fontSize: 13.5,
                          fontWeight: isWildRift ? FontWeight.w800 : FontWeight.w600,
                          color: isWildRift ? AppTheme.hextechCyan : Colors.white70,
                        ),
                      ),
                      const Spacer(),
                      if (isWildRift)
                        const Icon(
                          Icons.check_circle_rounded,
                          color: AppTheme.hextechCyan,
                          size: 18,
                        ),
                    ],
                  ),
                ),
                const PopupMenuDivider(height: 1),
                PopupMenuItem<String>(
                  value: 'lol_pc',
                  child: Row(
                    children: [
                      Image.asset(
                        'assets/images/logo_lol_pc.png',
                        height: 24,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'LoL PC',
                        style: AppTypography.display(
                          fontSize: 13.5,
                          fontWeight: !isWildRift ? FontWeight.w800 : FontWeight.w600,
                          color: !isWildRift ? AppTheme.hextechGold : Colors.white70,
                        ),
                      ),
                      const Spacer(),
                      if (!isWildRift)
                        const Icon(
                          Icons.check_circle_rounded,
                          color: AppTheme.hextechGold,
                          size: 18,
                        ),
                    ],
                  ),
                ),
              ],
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: modeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: modeColor.withValues(alpha: 0.4),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: modeColor.withValues(alpha: 0.15),
                      blurRadius: 8,
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      isWildRift
                          ? 'assets/images/logo_wild_rift.png'
                          : 'assets/images/logo_lol_pc.png',
                      height: 20,
                      fit: BoxFit.contain,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      isWildRift ? 'Wild Rift' : 'LoL PC',
                      style: AppTypography.display(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: modeColor,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: modeColor,
                      size: 18,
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

  Widget _buildLocalAiCard() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20.0),
      child: InkWell(
        onTap: onLocalModelTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.cardDark.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: AppTheme.hextechEmerald.withValues(alpha: 0.3),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppTheme.hextechEmerald,
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.hextechEmerald.withValues(alpha: 0.7),
                      blurRadius: 6,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Asistente IA Local • Gratis e ilimitado',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.display(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      localModelDownloaded
                          ? 'Motor offline instalado (${localModelSizeMb.toStringAsFixed(0)} MB) + Voz'
                          : 'Top 3 picks, runas y estrategia por voz',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.body(
                        fontSize: 11.5,
                        color: Colors.white60,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: localModelDownloaded
                      ? AppTheme.hextechEmerald.withValues(alpha: 0.16)
                      : Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: localModelDownloaded
                        ? AppTheme.hextechEmerald.withValues(alpha: 0.45)
                        : Colors.white.withValues(alpha: 0.16),
                  ),
                ),
                child: localModelDownloading
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.hextechEmerald,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$localModelProgress%',
                            style: AppTypography.display(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.hextechEmerald,
                            ),
                          ),
                        ],
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            localModelDownloaded
                                ? Icons.check_circle_outline_rounded
                                : Icons.download_rounded,
                            size: 14,
                            color: localModelDownloaded
                                ? AppTheme.hextechEmerald
                                : Colors.white70,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            localModelDownloaded ? 'Lista' : 'Bajar IA',
                            style: AppTypography.display(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: localModelDownloaded
                                  ? AppTheme.hextechEmerald
                                  : Colors.white70,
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

  Widget _buildOrbStatusPill(LanguageService lang) {
    final bool isPc = selectedGameMode == 'lol_pc';
    final Color statusColor = isPc
        ? AppTheme.accent
        : (isActive ? AppTheme.hextechEmerald : Colors.white70);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: isPc
            ? AppTheme.accent.withValues(alpha: 0.15)
            : (isActive
                ? AppTheme.hextechEmerald.withValues(alpha: 0.15)
                : Colors.white.withValues(alpha: 0.05)),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isPc
              ? AppTheme.accent.withValues(alpha: 0.4)
              : (isActive
                  ? AppTheme.hextechEmerald.withValues(alpha: 0.4)
                  : Colors.white.withValues(alpha: 0.1)),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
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
            isPc
                ? 'Apunta la cámara al monitor de tu PC'
                : (isActive
                    ? lang.tr('home_status_active')
                    : lang.tr('home_status_idle')),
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

  Widget _buildQuickMatchProfileCard() {
    final bool hasOtp = selectedOtpChampion.isNotEmpty;
    final Color otpColor = hasOtp ? AppColors.hextechYellowLight : AppTheme.hextechGold;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.cardDark.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'TU LÍNEA Y PERFIL DE PARTIDA',
                    style: AppTypography.display(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.9,
                      color: Colors.white54,
                    ),
                  ),
                  Text(
                    WrMathEngineService.laneShortName(selectedMainRole),
                    style: AppTypography.display(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.hextechCyan,
                    ),
                  ),
                ],
              ),
            ),
            // Selector rápido de Línea/Rol (asegura que el asistente siempre recomiende para TU carril)
            SizedBox(
              height: 32,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: WrMathEngineService.orderedLanes.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (context, idx) {
                  final lane = WrMathEngineService.orderedLanes[idx];
                  final isSelected = selectedMainRole == lane;
                  return InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onMainRoleChanged(lane);
                    },
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppTheme.hextechCyan.withValues(alpha: 0.2)
                            : AppTheme.background.withValues(alpha: 0.8),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelected
                              ? AppTheme.hextechCyan
                              : Colors.white.withValues(alpha: 0.12),
                          width: isSelected ? 1.3 : 1.0,
                        ),
                      ),
                      child: Text(
                        WrMathEngineService.laneShortName(lane),
                        style: AppTypography.display(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: isSelected ? AppTheme.hextechCyan : Colors.white70,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: onOpenVoiceProfile,
                    borderRadius: BorderRadius.circular(13),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppTheme.background.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: AppTheme.hextechEmerald.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.badge_rounded,
                            size: 18,
                            color: AppTheme.hextechEmerald,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Mi Nombre WR',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.display(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                Text(
                                  'Chat de voz',
                                  style: AppTypography.body(
                                    fontSize: 10.5,
                                    color: Colors.white54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: onOpenOtpPicker,
                    borderRadius: BorderRadius.circular(13),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppTheme.background.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(color: otpColor.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            hasOtp ? Icons.star_rounded : Icons.star_border_rounded,
                            size: 18,
                            color: otpColor,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  hasOtp ? selectedOtpChampion : 'Campeón OTP',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.display(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                Text(
                                  hasOtp ? 'Favorito activo' : 'Elegir favorito',
                                  style: AppTypography.body(
                                    fontSize: 10.5,
                                    color: Colors.white54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
