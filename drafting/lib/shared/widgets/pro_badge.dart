import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
/// Aro circular azul brillante alrededor del avatar para distinguir
/// a los usuarios de pago (Drafting Pass activo) de los usuarios normales.
class ProAvatarRing extends StatelessWidget {
  final bool isPro;
  final Widget child;
  final double borderWidth;
  final double padding;
  final bool showDefaultBorder;

  static const Color brightBlue = AppColors.hextechCyanAlt;
  static const Color electricCyan = Color(0xFF38E8FF);
  static const Color deepBlue = AppColors.primaryDark;

  const ProAvatarRing({
    super.key,
    required this.isPro,
    required this.child,
    this.borderWidth = 2.2,
    this.padding = 2.0,
    this.showDefaultBorder = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!isPro) {
      if (!showDefaultBorder) return child;
      return Container(
        padding: EdgeInsets.all(padding),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.18),
            width: 1.2,
          ),
        ),
        child: child,
      );
    }

    return Container(
      padding: EdgeInsets.all(borderWidth),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            electricCyan,
            brightBlue,
            deepBlue,
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: brightBlue.withValues(alpha: 0.72),
            blurRadius: 10,
            spreadRadius: 0.6,
          ),
          BoxShadow(
            color: electricCyan.withValues(alpha: 0.35),
            blurRadius: 16,
            spreadRadius: 0.2,
          ),
        ],
      ),
      child: Container(
        padding: EdgeInsets.all(padding),
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: AppColors.darkScaffold,
        ),
        child: child,
      ),
    );
  }
}
