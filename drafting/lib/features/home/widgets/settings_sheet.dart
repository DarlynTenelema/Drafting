import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/config/app_config.dart';
import '../../../core/models/user_profile.dart';
import '../../../core/services/language_service.dart';
import '../../../shared/widgets/hextech_ui.dart';
import '../../../shared/widgets/home_modals.dart';
import '../../../shared/widgets/tutorial_dialog.dart';
import '../../../theme/app_theme.dart';

/// Modal de Ajustes del Sistema reutilizable y desacoplado de IndexScreen.
class SettingsSheet extends StatelessWidget {
  final UserProfile user;
  final VoidCallback onLogout;

  const SettingsSheet({
    super.key,
    required this.user,
    required this.onLogout,
  });

  static Future<void> show(
    BuildContext context, {
    required UserProfile user,
    required VoidCallback onLogout,
  }) {
    HapticFeedback.selectionClick();
    return HextechModalSheet.show<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => SettingsSheet(user: user, onLogout: onLogout),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lang = LanguageService.instance;
    final langOpt = lang.currentOption;
    final userPhotoUrl = user.userPhotoUrl;

    return HextechBottomSheetContainer(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      borderAlpha: 0.3,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const HextechSheetHandle(),
          const SizedBox(height: 16),

          // Title
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const HextechIconBox(
                    icon: Icons.settings_suggest_rounded,
                    color: AppTheme.hextechCyan,
                    iconSize: 20,
                    padding: 7,
                    isCircular: true,
                    showBorder: false,
                    fillAlpha: 0.15,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Ajustes del Sistema',
                    style: AppTypography.display(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white60),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),

          const SizedBox(height: 16),

          // Opción 1: Cambiar Idioma
          HextechMenuTile(
            icon: Icons.translate_rounded,
            iconColor: AppTheme.hextechCyan,
            title: 'Idioma / Language',
            subtitle: 'Cambiar el idioma de la aplicación',
            onTap: () {
              Navigator.of(context).pop();
              lang.showLanguagePickerModal(context);
            },
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppTheme.hextechCyan.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppTheme.hextechCyan.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(langOpt.flag, style: const TextStyle(fontSize: 14)),
                  const SizedBox(width: 5),
                  Text(
                    langOpt.badge,
                    style: AppTypography.display(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 10),

          // Opción 2: Más Información (Tutorial / Guía)
          HextechMenuTile(
            icon: Icons.help_outline_rounded,
            iconColor: AppTheme.hextechGold,
            title: 'Más Información / Guía',
            subtitle: 'Aprende a usar el asistente y sus funciones',
            onTap: () {
              Navigator.of(context).pop();
              TutorialDialog.show(context);
            },
          ),

          const SizedBox(height: 16),

          // Mensaje 100% Seguro Riot Games
          InkWell(
            onTap: () {
              Navigator.of(context).pop();
              HomeModals.showSecurityInfoDialog(context);
            },
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.hextechEmerald.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: AppTheme.hextechEmerald.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.verified_user_rounded,
                    color: AppTheme.hextechEmerald,
                    size: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '100% Seguro • Cumple políticas de Riot Games',
                      style: AppTypography.display(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.hextechEmeraldLight,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.info_outline_rounded,
                    color: AppColors.hextechEmeraldLight,
                    size: 15,
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 16),

          // Perfil + Salir
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppTheme.surface.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: AppTheme.primary.withValues(alpha: 0.3),
                  backgroundImage:
                      userPhotoUrl != null ? NetworkImage(userPhotoUrl) : null,
                  child: userPhotoUrl == null
                      ? const Icon(Icons.person, color: Colors.white, size: 22)
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (user.userName != null && user.userName!.isNotEmpty)
                        Text(
                          user.userName!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.display(
                            fontSize: 13.5,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      Text(
                        user.userEmail ?? AppConfig.fallbackUserEmail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    onLogout();
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.hextechCrimson.withValues(alpha: 0.15),
                    foregroundColor: AppTheme.hextechCrimson,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    side: BorderSide(
                      color: AppTheme.hextechCrimson.withValues(alpha: 0.4),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.logout_rounded, size: 16),
                  label: Text(
                    'Salir',
                    style: AppTypography.display(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
