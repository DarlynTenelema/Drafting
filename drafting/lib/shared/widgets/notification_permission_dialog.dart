import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/native_service.dart';
import '../../core/services/push_notification_service.dart';
import '../../theme/app_theme.dart';

/// Diálogo amigable (pre-aviso) para pedir permiso de notificaciones
/// justo después de una acción de valor (analizar una partida o completar el reto diario).
class NotificationPermissionDialog {
  NotificationPermissionDialog._();

  static const String _promptShownKey = 'soft_notif_prompt_v1_shown';

  /// Muestra el pre-aviso solo si:
  /// 1. Las notificaciones del sistema están desactivadas.
  /// 2. No se ha mostrado antes este pre-aviso.
  static Future<void> maybePrompt(BuildContext context) async {
    try {
      final alreadyEnabled = await NativeService.areNotificationsEnabled();
      if (alreadyEnabled) return;

      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_promptShownKey) == true) return;
      await prefs.setBool(_promptShownKey, true);

      if (!context.mounted) return;

      final accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) {
          return Dialog(
            backgroundColor: AppTheme.cardDark,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: BorderSide(
                color: AppTheme.hextechGold.withValues(alpha: 0.45),
                width: 1.2,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppTheme.hextechGold.withValues(alpha: 0.14),
                      border: Border.all(
                        color: AppTheme.hextechGold.withValues(alpha: 0.55),
                      ),
                    ),
                    child: const Icon(
                      Icons.notifications_active_rounded,
                      color: AppTheme.hextechGold,
                      size: 28,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '¿Te avisamos del Reto Diario y el Meta?',
                    textAlign: TextAlign.center,
                    style: AppTypography.display(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Solo te avisaremos cuando salga el reto del día o cambien los mejores campeones de Wild Rift. Sin spam.',
                    textAlign: TextAlign.center,
                    style: AppTypography.body(
                      fontSize: 13.5,
                      color: Colors.white70,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.hextechGold,
                        foregroundColor: AppTheme.deepDarkBg,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        'Sí, avísame',
                        style: AppTypography.display(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.deepDarkBg,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: Text(
                      'Ahora no',
                      style: AppTypography.body(
                        fontSize: 13.5,
                        color: Colors.white60,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );

      if (accepted == true) {
        await PushNotificationService.instance.enableLiveNotifications();
      }
    } catch (_) {}
  }
}
