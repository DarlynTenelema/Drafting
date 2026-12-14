import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/config/app_config.dart';
import '../../../core/models/user_profile.dart';
import '../../../shared/widgets/pro_badge.dart';
import '../../../theme/app_theme.dart';

/// Menú lateral (Drawer) minimalista de Drafting:
/// Opciones al aire libre sin cajas ni círculos cerrados,
/// selector desplegable claro para Wild Rift / LoL PC, y soporte/ajustes abajo.
class AppDrawer extends StatelessWidget {
  final UserProfile user;
  final bool hasLiveEvent;
  final String selectedGameMode;
  final ValueChanged<String> onGameModeChanged;
  final VoidCallback onOpenEvents;
  final VoidCallback onOpenBrief;
  final VoidCallback onOpenCommunity;
  final VoidCallback onOpenPromoteChannel;
  final VoidCallback onOpenSupport;
  final VoidCallback onOpenSettings;
  final VoidCallback onLogout;

  const AppDrawer({
    super.key,
    required this.user,
    required this.hasLiveEvent,
    required this.selectedGameMode,
    required this.onGameModeChanged,
    required this.onOpenEvents,
    required this.onOpenBrief,
    required this.onOpenCommunity,
    required this.onOpenPromoteChannel,
    required this.onOpenSupport,
    required this.onOpenSettings,
    required this.onLogout,
  });

  @override
  Widget build(BuildContext context) {
    final userPhotoUrl = user.userPhotoUrl;
    final dividerColor = Colors.white.withValues(alpha: 0.08);

    return Drawer(
      backgroundColor: AppTheme.deepDarkBg,
      child: Container(
        decoration: BoxDecoration(
          color: AppTheme.deepDarkBg,
          border: Border(
            right: BorderSide(
              color: AppTheme.hextechCyan.withValues(alpha: 0.22),
              width: 1.0,
            ),
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // Header del Drawer: Logo libre + Drafting + Desplegable WR / LoL PC
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 14, 14),
                child: Row(
                  children: [
                    const Icon(
                      Icons.auto_awesome,
                      color: AppTheme.hextechCyan,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Drafting',
                      style: AppTypography.display(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.9,
                        color: Colors.white,
                      ),
                    ),
                    const Spacer(),
                    _buildGameModeDropdown(context),
                  ],
                ),
              ),

              Divider(color: dividerColor, height: 1),

              // Opciones principales al aire libre (sin cuadros ni círculos)
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  children: [
                    _DrawerOpenItem(
                      icon: Icons.podcasts_rounded,
                      iconColor: AppTheme.hextechCrimson,
                      title: 'Eventos & Novedades',
                      badge: hasLiveEvent ? 'EN VIVO' : null,
                      badgeColor: AppTheme.hextechCrimson,
                      onTap: () {
                        Navigator.of(context).pop();
                        onOpenEvents();
                      },
                    ),
                    Divider(color: dividerColor, height: 1, indent: 18, endIndent: 18),
                    _DrawerOpenItem(
                      icon: Icons.local_fire_department_rounded,
                      iconColor: AppTheme.hextechCrimson,
                      title: 'Brief',
                      onTap: () {
                        Navigator.of(context).pop();
                        onOpenBrief();
                      },
                    ),
                    Divider(color: dividerColor, height: 1, indent: 18, endIndent: 18),
                    _DrawerOpenItem(
                      icon: Icons.forum_outlined,
                      iconColor: AppTheme.hextechCyan,
                      title: 'Comunidad',
                      onTap: () {
                        Navigator.of(context).pop();
                        onOpenCommunity();
                      },
                    ),
                    Divider(color: dividerColor, height: 1, indent: 18, endIndent: 18),
                    _DrawerOpenItem(
                      icon: Icons.rocket_launch_outlined,
                      iconColor: AppTheme.hextechPink,
                      title: 'Impulsa tu canal',
                      badge: 'PRO',
                      badgeColor: AppTheme.hextechGold,
                      onTap: () {
                        Navigator.of(context).pop();
                        onOpenPromoteChannel();
                      },
                    ),
                    Divider(color: dividerColor, height: 1, indent: 18, endIndent: 18),
                  ],
                ),
              ),

              // Sección inferior anclada: Soporte, Ajustes y Cuenta (al aire libre)
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Divider(color: dividerColor, height: 1),
                  _DrawerOpenItem(
                    icon: Icons.help_outline_rounded,
                    iconColor: AppTheme.hextechCyan,
                    title: 'Soporte',
                    onTap: () {
                      Navigator.of(context).pop();
                      onOpenSupport();
                    },
                  ),
                  Divider(color: dividerColor, height: 1, indent: 18, endIndent: 18),
                  _DrawerOpenItem(
                    icon: Icons.settings_outlined,
                    iconColor: Colors.white70,
                    title: 'Ajustes',
                    onTap: () {
                      Navigator.of(context).pop();
                      onOpenSettings();
                    },
                  ),
                  Divider(color: dividerColor, height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 10, 14),
                    child: Row(
                      children: [
                        ProAvatarRing(
                          isPro: user.hasActivePass ||
                              user.isSubscribed ||
                              user.hasDonatedIosLaunch,
                          borderWidth: 2.0,
                          padding: 1.5,
                          child: CircleAvatar(
                            radius: 17,
                            backgroundColor: AppTheme.primary.withValues(alpha: 0.3),
                            backgroundImage:
                                userPhotoUrl != null ? NetworkImage(userPhotoUrl) : null,
                            child: userPhotoUrl == null
                                ? const Icon(Icons.person_outline_rounded, color: Colors.white, size: 19)
                                : null,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (user.userName != null && user.userName!.isNotEmpty)
                                Text(
                                  user.userName!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.display(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              Text(
                                user.userEmail ?? AppConfig.fallbackUserEmail,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Colors.white.withValues(alpha: 0.58),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Cerrar Sesión',
                          icon: const Icon(
                            Icons.logout_rounded,
                            color: AppTheme.hextechCrimson,
                            size: 21,
                          ),
                          onPressed: () {
                            Navigator.of(context).pop();
                            onLogout();
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGameModeDropdown(BuildContext context) {
    final bool isWildRift = selectedGameMode == 'wild_rift';
    final Color modeColor = isWildRift ? AppTheme.hextechCyan : AppTheme.hextechGold;

    return Theme(
      data: Theme.of(context).copyWith(cardColor: AppTheme.surface),
      child: PopupMenuButton<String>(
        tooltip: 'Cambiar juego',
        offset: const Offset(0, 44),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: modeColor.withValues(alpha: 0.45),
            width: 1.2,
          ),
        ),
        color: AppColors.background,
        onSelected: (value) {
          if (value != selectedGameMode) {
            HapticFeedback.selectionClick();
            onGameModeChanged(value);
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem<String>(
            value: 'wild_rift',
            child: Row(
              children: [
                Image.asset(
                  'assets/images/logo_wild_rift.png',
                  height: 24,
                  width: 24,
                  fit: BoxFit.contain,
                ),
                const SizedBox(width: 10),
                Text(
                  'Wild Rift',
                  style: AppTypography.display(
                    fontSize: 14,
                    fontWeight: isWildRift ? FontWeight.w800 : FontWeight.w600,
                    color: isWildRift ? AppTheme.hextechCyan : Colors.white70,
                  ),
                ),
                const Spacer(),
                if (isWildRift)
                  const Icon(
                    Icons.check_rounded,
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
                  width: 24,
                  fit: BoxFit.contain,
                ),
                const SizedBox(width: 10),
                Text(
                  'LoL PC',
                  style: AppTypography.display(
                    fontSize: 14,
                    fontWeight: !isWildRift ? FontWeight.w800 : FontWeight.w600,
                    color: !isWildRift ? AppTheme.hextechGold : Colors.white70,
                  ),
                ),
                const Spacer(),
                if (!isWildRift)
                  const Icon(
                    Icons.check_rounded,
                    color: AppTheme.hextechGold,
                    size: 18,
                  ),
              ],
            ),
          ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            color: modeColor.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: modeColor.withValues(alpha: 0.48),
              width: 1.2,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                isWildRift
                    ? 'assets/images/logo_wild_rift.png'
                    : 'assets/images/logo_lol_pc.png',
                height: 20,
                width: 20,
                fit: BoxFit.contain,
              ),
              const SizedBox(width: 6),
              Text(
                isWildRift ? 'Wild Rift' : 'LoL PC',
                style: AppTypography.display(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: modeColor,
                ),
              ),
              const SizedBox(width: 3),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                color: modeColor,
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DrawerOpenItem extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String? badge;
  final Color? badgeColor;
  final VoidCallback onTap;

  const _DrawerOpenItem({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.onTap,
    this.badge,
    this.badgeColor,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      splashColor: iconColor.withValues(alpha: 0.08),
      highlightColor: Colors.white.withValues(alpha: 0.03),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        child: Row(
          children: [
            Icon(icon, color: iconColor, size: 23),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.display(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                decoration: BoxDecoration(
                  color: (badgeColor ?? AppTheme.hextechGold).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: (badgeColor ?? AppTheme.hextechGold).withValues(alpha: 0.55),
                  ),
                ),
                child: Text(
                  badge!,
                  style: AppTypography.display(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: badgeColor ?? AppTheme.hextechGold,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
