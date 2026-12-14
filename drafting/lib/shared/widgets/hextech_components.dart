import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

/// Caja o círculo translúcido con ícono y borde de acento Hextech.
/// Evita repetir `Container(padding: ..., decoration: BoxDecoration(...))` en cada pantalla.
class HextechIconBox extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double iconSize;
  final double padding;
  final double borderRadius;
  final bool isCircular;
  final bool showBorder;
  final double fillAlpha;
  final double borderAlpha;

  const HextechIconBox({
    super.key,
    required this.icon,
    this.color = AppColors.hextechCyan,
    this.iconSize = 20,
    this.padding = 9,
    this.borderRadius = 13,
    this.isCircular = false,
    this.showBorder = true,
    this.fillAlpha = 0.14,
    this.borderAlpha = 0.35,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(
        shape: isCircular ? BoxShape.circle : BoxShape.rectangle,
        color: color.withValues(alpha: fillAlpha),
        borderRadius: isCircular ? null : BorderRadius.circular(borderRadius),
        border: showBorder
            ? Border.all(color: color.withValues(alpha: borderAlpha))
            : null,
      ),
      child: Icon(icon, color: color, size: iconSize),
    );
  }
}

/// Cabecera unificada para las pantallas y pestañas principales (Tienda, Games, Comunidad, etc.).
class HextechScreenHeader extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  const HextechScreenHeader({
    super.key,
    required this.icon,
    required this.title,
    this.iconColor = AppColors.hextechCyan,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(18, 16, 18, 12),
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Row(
        children: [
          HextechIconBox(
            icon: icon,
            color: iconColor,
            iconSize: 22,
            padding: 9,
            borderRadius: 13,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.display(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.body(
                      color: Colors.white60,
                      fontSize: 12.5,
                    ),
                  ),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// Scaffold estándar de Drafting con gradiente de fondo, SafeArea y cabecera opcional.
class HextechScreenScaffold extends StatelessWidget {
  final Widget body;
  final PreferredSizeWidget? appBar;
  final Widget? header;
  final Widget? floatingActionButton;
  final Color backgroundColor;
  final bool safeAreaTop;
  final bool safeAreaBottom;

  const HextechScreenScaffold({
    super.key,
    required this.body,
    this.appBar,
    this.header,
    this.floatingActionButton,
    this.backgroundColor = AppColors.darkScaffold,
    this.safeAreaTop = true,
    this.safeAreaBottom = true,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: backgroundColor,
      appBar: appBar,
      floatingActionButton: floatingActionButton,
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: AppTheme.screenBackgroundGradient,
        ),
        child: SafeArea(
          top: safeAreaTop,
          bottom: safeAreaBottom,
          child: header != null
              ? Column(
                  children: [
                    header!,
                    Expanded(child: body),
                  ],
                )
              : body,
        ),
      ),
    );
  }
}

/// Fila/Tarjeta clicable reutilizable para menús, ajustes y accesos rápidos.
/// Centraliza el patrón: ícono + título + badge opcional + subtítulo + trailing/chevron.
class HextechMenuTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final String? badge;
  final Color? badgeColor;
  final Widget? trailing;
  final Color? backgroundColor;
  final Color? borderColor;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final bool circularIcon;
  final bool haptic;

  const HextechMenuTile({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.badge,
    this.badgeColor,
    this.trailing,
    this.backgroundColor,
    this.borderColor,
    this.borderRadius = 16,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    this.circularIcon = true,
    this.haptic = true,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedBadgeColor = badgeColor ?? AppColors.hextechCrimson;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          if (haptic) HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(borderRadius),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: backgroundColor ?? AppColors.cardDark.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(borderRadius),
            border: Border.all(
              color: borderColor ?? Colors.white.withValues(alpha: 0.08),
            ),
          ),
          child: Row(
            children: [
              HextechIconBox(
                icon: icon,
                color: iconColor,
                iconSize: 20,
                padding: 8,
                borderRadius: 12,
                isCircular: circularIcon,
                showBorder: false,
                fillAlpha: 0.15,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.display(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        if (badge != null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: resolvedBadgeColor,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              badge!,
                              style: AppTypography.display(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.body(
                          fontSize: 11.8,
                          color: Colors.white.withValues(alpha: 0.55),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              trailing ??
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: Colors.white38,
                    size: 20,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Envoltorio reutilizable con micro-animación táctil de escala (rebote suave al presionar).
/// Ideal para botones, píldoras, avatares y acciones rápidas en toda la app.
class HextechPressableScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final Duration duration;
  final bool haptic;

  const HextechPressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.92,
    this.duration = const Duration(milliseconds: 120),
    this.haptic = false,
  });

  @override
  State<HextechPressableScale> createState() => _HextechPressableScaleState();
}

class _HextechPressableScaleState extends State<HextechPressableScale> {
  bool _isPressed = false;

  void _setPressed(bool value) {
    if (_isPressed == value) return;
    setState(() => _isPressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.haptic) HapticFeedback.selectionClick();
              widget.onTap!();
            },
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _isPressed ? widget.pressedScale : 1.0,
        duration: widget.duration,
        curve: _isPressed ? Curves.easeOutCubic : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}
