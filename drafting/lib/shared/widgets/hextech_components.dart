import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

/// Tarjeta estándar Hextech reutilizable.
/// Centraliza bordes, radios, sombra neón y padding para todas las pantallas.
class HextechCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final Color color;
  final Color? borderColor;
  final double borderWidth;
  final double borderRadius;
  final Color? glowColor;
  final double glowAlpha;
  final double glowBlur;
  final Gradient? gradient;
  final VoidCallback? onTap;

  const HextechCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin,
    this.color = AppColors.surface,
    this.borderColor,
    this.borderWidth = 1.0,
    this.borderRadius = AppRadii.xxl,
    this.glowColor,
    this.glowAlpha = 0.16,
    this.glowBlur = 16,
    this.gradient,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final container = Container(
      margin: margin,
      padding: padding,
      decoration: AppDecorations.hextechCard(
        color: color,
        borderColor: borderColor,
        borderWidth: borderWidth,
        radius: borderRadius,
        glowColor: glowColor,
        glowAlpha: glowAlpha,
        glowBlur: glowBlur,
        gradient: gradient,
      ),
      child: child,
    );

    if (onTap == null) return container;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(borderRadius),
        child: container,
      ),
    );
  }
}

/// Encabezado de sección estándar (icono + título + widget opcional a la derecha).
class HextechSectionHeader extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final Color? titleColor;
  final double iconSize;
  final double fontSize;
  final FontWeight fontWeight;
  final double? letterSpacing;
  final Widget? trailing;

  const HextechSectionHeader({
    super.key,
    required this.icon,
    required this.title,
    this.iconColor = AppColors.hextechCyan,
    this.titleColor,
    this.iconSize = 18,
    this.fontSize = 14,
    this.fontWeight = FontWeight.w700,
    this.letterSpacing,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: iconColor, size: iconSize),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: AppTypography.display(
              fontSize: fontSize,
              fontWeight: fontWeight,
              letterSpacing: letterSpacing,
              color: titleColor ?? Colors.white,
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// Fila de beneficio / característica con icono de check.
class HextechCheckRow extends StatelessWidget {
  final String text;
  final IconData icon;
  final Color iconColor;
  final double fontSize;
  final EdgeInsetsGeometry padding;

  const HextechCheckRow({
    super.key,
    required this.text,
    this.icon = Icons.check_rounded,
    this.iconColor = AppColors.hextechEmerald,
    this.fontSize = 13,
    this.padding = const EdgeInsets.only(bottom: 8, left: 2),
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: iconColor, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: AppTypography.body(
                fontSize: fontSize,
                color: Colors.white.withValues(alpha: 0.86),
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pill / Badge translúcido con color de acento.
class HextechBadge extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;
  final double borderRadius;
  final double fillAlpha;
  final double borderAlpha;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final double fontSize;
  final FontWeight fontWeight;
  final TextAlign? textAlign;

  const HextechBadge({
    super.key,
    required this.label,
    required this.color,
    this.icon,
    this.borderRadius = AppRadii.modal,
    this.fillAlpha = 0.14,
    this.borderAlpha = 0.4,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
    this.margin,
    this.fontSize = 12,
    this.fontWeight = FontWeight.w600,
    this.textAlign,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      padding: padding,
      decoration: AppDecorations.accentBadge(
        color: color,
        fillAlpha: fillAlpha,
        borderAlpha: borderAlpha,
        radius: borderRadius,
      ),
      child: icon != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: color, size: fontSize + 2),
                const SizedBox(width: 6),
                Text(
                  label,
                  textAlign: textAlign,
                  style: AppTypography.body(
                    fontSize: fontSize,
                    fontWeight: fontWeight,
                    color: color,
                  ),
                ),
              ],
            )
          : Text(
              label,
              textAlign: textAlign,
              style: AppTypography.body(
                fontSize: fontSize,
                fontWeight: fontWeight,
                color: color,
              ),
            ),
    );
  }
}

/// Botón estándar Hextech con soporte nativo para icono, estado de carga y variante outlined.
class HextechButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final bool outlined;
  final Color backgroundColor;
  final Color foregroundColor;
  final double? height;
  final double borderRadius;
  final double fontSize;
  final EdgeInsetsGeometry? padding;

  const HextechButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.isLoading = false,
    this.outlined = false,
    this.backgroundColor = AppColors.hextechCyan,
    this.foregroundColor = Colors.black,
    this.height = 48,
    this.borderRadius = AppRadii.lg,
    this.fontSize = 14,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final child = isLoading
        ? SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: outlined ? backgroundColor : foregroundColor,
            ),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.display(
                    fontSize: fontSize,
                    fontWeight: FontWeight.bold,
                    color: outlined ? backgroundColor : foregroundColor,
                  ),
                ),
              ),
            ],
          );

    final button = outlined
        ? OutlinedButton(
            onPressed: isLoading ? null : onPressed,
            style: OutlinedButton.styleFrom(
              foregroundColor: backgroundColor,
              side: BorderSide(color: backgroundColor.withValues(alpha: 0.6)),
              padding: padding ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(borderRadius),
              ),
            ),
            child: child,
          )
        : ElevatedButton(
            onPressed: isLoading ? null : onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: backgroundColor,
              foregroundColor: foregroundColor,
              padding: padding ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(borderRadius),
              ),
              elevation: 0,
            ),
            child: child,
          );

    if (height == null) return button;
    return SizedBox(height: height, width: double.infinity, child: button);
  }
}

/// Indicador de carga centrado estándar Hextech.
class HextechLoadingView extends StatelessWidget {
  final Color color;
  final String? message;

  const HextechLoadingView({
    super.key,
    this.color = AppColors.hextechCyan,
    this.message,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: color),
          if (message != null) ...[
            const SizedBox(height: 14),
            Text(
              message!,
              style: AppTypography.body(color: Colors.white70, fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }
}

/// Vista estándar de estado vacío o error recuperable.
class HextechEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Color iconColor;

  const HextechEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.iconColor = Colors.white38,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: iconColor, size: 48),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppTypography.display(color: Colors.white70, fontSize: 16),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: AppTypography.body(color: Colors.white54, fontSize: 13),
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
