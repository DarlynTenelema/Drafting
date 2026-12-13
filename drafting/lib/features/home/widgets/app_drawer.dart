import 'package:flutter/material.dart';
import '../../../core/config/app_config.dart';
import '../../../core/models/user_profile.dart';
import '../../../shared/widgets/hextech_ui.dart';
import '../../../shared/widgets/pro_badge.dart';
import '../../../theme/app_theme.dart';

/// Menú lateral (Drawer) modular de Drafting.
class AppDrawer extends StatelessWidget {
  final UserProfile user;
  final bool hasLiveEvent;
  final VoidCallback onOpenEvents;
  final VoidCallback onOpenBrief;
  final VoidCallback onOpenGames;
  final VoidCallback onOpenCommunity;
  final VoidCallback onOpenPromoteChannel;
  final VoidCallback onOpenAppGuide;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenSecurityInfo;
  final VoidCallback onLogout;

  const AppDrawer({
    super.key,
    required this.user,
    required this.hasLiveEvent,
    required this.onOpenEvents,
    required this.onOpenBrief,
    required this.onOpenGames,
    required this.onOpenCommunity,
    required this.onOpenPromoteChannel,
    required this.onOpenAppGuide,
    required this.onOpenSettings,
    required this.onOpenSecurityInfo,
    required this.onLogout,
  });

  @override
  Widget build(BuildContext context) {
    final userPhotoUrl = user.userPhotoUrl;

    return Drawer(
      backgroundColor: AppTheme.deepDarkBg,
      child: Container(
        decoration: BoxDecoration(
          color: AppTheme.deepDarkBg,
          border: Border(
            right: BorderSide(
              color: AppTheme.hextechCyan.withValues(alpha: 0.25),
              width: 1.2,
            ),
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // Header del Drawer
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: const LinearGradient(
                              colors: [AppTheme.hextechCyan, AppTheme.hextechBlue],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: AppTheme.hextechCyan.withValues(alpha: 0.35),
                                blurRadius: 10,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.auto_awesome,
                            color: Colors.white,
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'Drafting',
                          style: AppTypography.display(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white60,
                        size: 22,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),

              Divider(color: Colors.white.withValues(alpha: 0.08), height: 1),

              // Opciones del Menú
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  children: [
                    HextechMenuTile(
                      icon: Icons.podcasts_rounded,
                      iconColor: AppTheme.hextechCrimson,
                      title: 'Eventos & En Vivo',
                      subtitle: 'Directos y novedades de la comunidad',
                      badge: hasLiveEvent ? 'EN VIVO' : null,
                      badgeColor: AppTheme.hextechCrimson,
                      onTap: () {
                        Navigator.of(context).pop();
                        onOpenEvents();
                      },
                    ),
                    const SizedBox(height: 6),
                    HextechMenuTile(
                      icon: Icons.movie_filter_rounded,
                      iconColor: AppTheme.hextechCrimson,
                      title: 'Brief (Videos)',
                      subtitle: 'Jugadas cortas de la comunidad',
                      onTap: () {
                        Navigator.of(context).pop();
                        onOpenBrief();
                      },
                    ),
                    const SizedBox(height: 6),
                    HextechMenuTile(
                      icon: Icons.sports_esports_rounded,
                      iconColor: AppTheme.hextechEmerald,
                      title: 'Minijuegos & Trivia',
                      subtitle: 'Esquivos, Wombo Arena y Trivia WR',
                      onTap: () {
                        Navigator.of(context).pop();
                        onOpenGames();
                      },
                    ),
                    const SizedBox(height: 6),
                    HextechMenuTile(
                      icon: Icons.forum_rounded,
                      iconColor: AppTheme.hextechCyan,
                      title: 'Debates',
                      subtitle: 'Foro y opiniones de Wild Rift',
                      onTap: () {
                        Navigator.of(context).pop();
                        onOpenCommunity();
                      },
                    ),
                    const SizedBox(height: 6),
                    HextechMenuTile(
                      icon: Icons.rocket_launch_rounded,
                      iconColor: AppTheme.hextechPink,
                      title: 'Impulsa tu Canal',
                      subtitle: 'Conecta tus redes • Exclusivo PRO',
                      badge: 'PRO',
                      badgeColor: AppTheme.hextechGold,
                      onTap: () {
                        Navigator.of(context).pop();
                        onOpenPromoteChannel();
                      },
                    ),
                    const SizedBox(height: 6),
                    HextechMenuTile(
                      icon: Icons.menu_book_rounded,
                      iconColor: AppTheme.hextechCyan,
                      title: 'Guía de Drafting',
                      subtitle: 'Aprende a sacarle el máximo provecho',
                      onTap: () {
                        Navigator.of(context).pop();
                        onOpenAppGuide();
                      },
                    ),
                    const SizedBox(height: 12),
                    Divider(color: Colors.white.withValues(alpha: 0.08), height: 1),
                    const SizedBox(height: 12),
                    HextechMenuTile(
                      icon: Icons.settings_suggest_rounded,
                      iconColor: AppTheme.hextechCyan,
                      title: 'Ajustes',
                      subtitle: 'Idioma, tutorial y preferencias',
                      onTap: () {
                        Navigator.of(context).pop();
                        onOpenSettings();
                      },
                    ),
                  ],
                ),
              ),

              // Footer del Menú Lateral
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      onTap: () {
                        Navigator.of(context).pop();
                        onOpenSecurityInfo();
                      },
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: AppTheme.hextechEmerald.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: AppTheme.hextechEmerald.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.verified_user_rounded,
                              color: AppTheme.hextechEmerald,
                              size: 14,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '100% Seguro • Cumple políticas Riot',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.display(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.hextechEmeraldLight,
                                ),
                              ),
                            ),
                            const Icon(
                              Icons.info_outline_rounded,
                              color: AppColors.hextechEmeraldLight,
                              size: 13,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppTheme.cardDark.withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                      ),
                      child: Row(
                        children: [
                          ProAvatarRing(
                            isPro: user.hasActivePass ||
                                user.isSubscribed ||
                                user.hasDonatedIosLaunch,
                            borderWidth: 2.2,
                            padding: 1.8,
                            child: CircleAvatar(
                              radius: 17,
                              backgroundColor: AppTheme.primary.withValues(alpha: 0.3),
                              backgroundImage:
                                  userPhotoUrl != null ? NetworkImage(userPhotoUrl) : null,
                              child: userPhotoUrl == null
                                  ? const Icon(Icons.person, color: Colors.white, size: 18)
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 10),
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
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                Text(
                                  user.userEmail ?? AppConfig.fallbackUserEmail,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.white.withValues(alpha: 0.6),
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
                              size: 20,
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
              ),
            ],
          ),
        ),
      ),
    );
  }
}
