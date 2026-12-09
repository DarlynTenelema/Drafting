import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

/// Utilidad centralizada para mostrar SnackBars con el estilo Hextech original.
class AppSnackBar {
  AppSnackBar._();

  static void show(
    BuildContext context,
    String message, {
    bool isError = false,
  }) {
    if (isError) {
      showError(context, message);
    } else {
      showSuccess(context, message);
    }
  }

  static void showSuccess(
    BuildContext context,
    String message, {
    IconData? icon,
    Duration duration = const Duration(seconds: 3),
    double borderRadius = AppRadii.lg,
    bool useOutfitFont = false,
    bool hideCurrent = false,
  }) {
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (hideCurrent) {
      messenger.hideCurrentSnackBar();
    }
    messenger.showSnackBar(
      SnackBar(
        backgroundColor: AppColors.hextechEmerald,
        behavior: SnackBarBehavior.floating,
        duration: duration,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(borderRadius)),
        content: icon != null
            ? Row(
                children: [
                  Icon(icon, color: Colors.white, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message,
                      style: useOutfitFont
                          ? AppTypography.display(color: Colors.white, fontWeight: FontWeight.w600)
                          : const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              )
            : Text(
                message,
                style: useOutfitFont
                    ? AppTypography.display(color: Colors.white, fontWeight: FontWeight.w600)
                    : const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
      ),
    );
  }

  static void showError(
    BuildContext context,
    String message, {
    bool hideCurrent = true,
    Color backgroundColor = AppColors.hextechCrimson,
    Duration duration = const Duration(seconds: 3),
    double borderRadius = AppRadii.lg,
  }) {
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (hideCurrent) {
      messenger.hideCurrentSnackBar();
    }
    messenger.showSnackBar(
      SnackBar(
        backgroundColor: backgroundColor,
        behavior: SnackBarBehavior.floating,
        duration: duration,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(borderRadius)),
        content: Text(
          message,
          style: AppTypography.display(color: Colors.white),
        ),
      ),
    );
  }

  static void showInfo(
    BuildContext context,
    String message, {
    bool hideCurrent = true,
    IconData? icon = Icons.info_outline_rounded,
    Color iconColor = AppColors.hextechCyan,
    Duration duration = const Duration(seconds: 3),
    double borderRadius = AppRadii.lg,
  }) {
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (hideCurrent) {
      messenger.hideCurrentSnackBar();
    }
    messenger.showSnackBar(
      SnackBar(
        backgroundColor: AppColors.surface,
        behavior: SnackBarBehavior.floating,
        duration: duration,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(borderRadius)),
        content: icon != null
            ? Row(
                children: [
                  Icon(icon, color: iconColor, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message,
                      style: AppTypography.display(color: Colors.white, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              )
            : Text(
                message,
                style: AppTypography.display(color: Colors.white),
              ),
      ),
    );
  }

  static void showWarning(
    BuildContext context,
    String message, {
    bool hideCurrent = true,
    Duration duration = const Duration(seconds: 3),
    double borderRadius = AppRadii.lg,
  }) {
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (hideCurrent) {
      messenger.hideCurrentSnackBar();
    }
    messenger.showSnackBar(
      SnackBar(
        backgroundColor: AppColors.hextechAmber,
        behavior: SnackBarBehavior.floating,
        duration: duration,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(borderRadius)),
        content: Text(
          message,
          style: AppTypography.display(color: Colors.black, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  static void showCustom(
    BuildContext context, {
    required String message,
    Color backgroundColor = AppColors.surface,
    Color textColor = Colors.white,
    IconData? icon,
    Color? iconColor,
    Duration duration = const Duration(seconds: 3),
    bool hideCurrent = false,
    bool floating = true,
    double borderRadius = AppRadii.lg,
  }) {
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (hideCurrent) {
      messenger.hideCurrentSnackBar();
    }
    messenger.showSnackBar(
      SnackBar(
        backgroundColor: backgroundColor,
        behavior: floating ? SnackBarBehavior.floating : SnackBarBehavior.fixed,
        duration: duration,
        shape: floating
            ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(borderRadius))
            : null,
        content: icon != null
            ? Row(
                children: [
                  Icon(icon, color: iconColor ?? textColor, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message,
                      style: AppTypography.body(color: textColor, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              )
            : Text(
                message,
                style: AppTypography.body(color: textColor, fontWeight: FontWeight.w500),
              ),
      ),
    );
  }
}
