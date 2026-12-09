import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

export 'hextech_components.dart';

/// Barra superior ("drag handle") estándar de los ModalBottomSheets Hextech.
class HextechSheetHandle extends StatelessWidget {
  final double width;
  final double height;

  const HextechSheetHandle({
    super.key,
    this.width = 40,
    this.height = 4,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: width,
        height: height,
        decoration: const BoxDecoration(
          color: Colors.white24,
          borderRadius: AppRadii.borderHandle,
        ),
      ),
    );
  }
}

/// Contenedor envolvente con estilo Hextech (borde neón cian y sombra superior)
/// usado en los modales inferiores de la app.
class HextechBottomSheetContainer extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color backgroundColor;
  final Color borderColor;
  final double borderAlpha;
  final double borderRadius;
  final bool showGlow;

  const HextechBottomSheetContainer({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(22, 16, 22, 26),
    this.backgroundColor = AppColors.background,
    this.borderColor = AppColors.hextechCyan,
    this.borderAlpha = 0.35,
    this.borderRadius = AppRadii.sheetTop,
    this.showGlow = true,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: AppDecorations.bottomSheet(
        backgroundColor: backgroundColor,
        borderColor: borderColor,
        borderAlpha: borderAlpha,
        radius: borderRadius,
        showGlow: showGlow,
      ),
      child: SafeArea(
        top: false,
        child: child,
      ),
    );
  }
}

/// Punto de entrada único para todos los Bottom Sheets de la aplicación.
/// Permite cambiar la forma, animación, borde o fondo de todos los modales inferiores
/// desde un solo lugar.
class HextechModalSheet {
  HextechModalSheet._();

  static Future<T?> show<T>({
    required BuildContext context,
    required WidgetBuilder builder,
    bool isScrollControlled = false,
    bool isDismissible = true,
    bool enableDrag = true,
    bool useSafeArea = false,
    Color backgroundColor = Colors.transparent,
    ShapeBorder? shape,
    double? borderRadius,
  }) {
    final resolvedShape = shape ??
        (borderRadius != null
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(borderRadius)),
              )
            : (backgroundColor != Colors.transparent
                ? const RoundedRectangleBorder(borderRadius: AppRadii.topSheetCompact)
                : null));

    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: isScrollControlled,
      isDismissible: isDismissible,
      enableDrag: enableDrag,
      useSafeArea: useSafeArea,
      backgroundColor: backgroundColor,
      shape: resolvedShape,
      builder: builder,
    );
  }
}

/// Punto de entrada único para todos los Diálogos y AlertDialogs de la aplicación.
/// Centraliza bordes, fondo, tipografía y botones de confirmación/alerta.
class HextechDialog {
  HextechDialog._();

  static Future<T?> show<T>({
    required BuildContext context,
    required WidgetBuilder builder,
    bool barrierDismissible = true,
    Color? barrierColor,
  }) {
    return showDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      barrierColor: barrierColor,
      builder: builder,
    );
  }

  /// Diálogo de confirmación estándar Hextech (devuelve `true` si se confirma).
  static Future<bool> confirm({
    required BuildContext context,
    required String title,
    required String message,
    required String cancelLabel,
    required String confirmLabel,
    IconData? icon,
    Color? iconColor,
    Color backgroundColor = AppColors.surface,
    Color? borderColor,
    Color confirmColor = AppColors.hextechCrimson,
    Color confirmTextColor = Colors.white,
    double borderRadius = AppRadii.modal,
    bool filledConfirmButton = false,
    bool barrierDismissible = true,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: (ctx) => AlertDialog(
        backgroundColor: backgroundColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(borderRadius),
          side: borderColor != null ? BorderSide(color: borderColor) : BorderSide.none,
        ),
        title: icon != null
            ? Row(
                children: [
                  Icon(icon, color: iconColor ?? confirmColor, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      style: AppTypography.display(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
                  ),
                ],
              )
            : Text(
                title,
                style: AppTypography.display(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
        content: Text(
          message,
          style: AppTypography.body(color: Colors.white70, fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              cancelLabel,
              style: const TextStyle(color: Colors.white60),
            ),
          ),
          if (filledConfirmButton)
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: confirmColor,
                foregroundColor: confirmTextColor,
                shape: RoundedRectangleBorder(borderRadius: AppRadii.borderMd),
              ),
              child: Text(
                confirmLabel,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            )
          else
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                confirmLabel,
                style: TextStyle(color: confirmColor, fontWeight: FontWeight.bold),
              ),
            ),
        ],
      ),
    );
    return result == true;
  }
}

/// Chip selector expandido reutilizable para selectores horizontales en modales
/// (ej. modos de admin en Eventos o selector de plataformas en Donaciones).
class HextechSelectableChip extends StatelessWidget {
  final String label;
  final bool selected;
  final Color activeColor;
  final VoidCallback onTap;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final TextStyle? textStyle;

  const HextechSelectableChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.activeColor = AppTheme.hextechCyan,
    this.padding = const EdgeInsets.symmetric(vertical: 8),
    this.borderRadius = 10,
    this.textStyle,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(borderRadius),
        child: Container(
          padding: padding,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? activeColor.withValues(alpha: 0.2)
                : Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(borderRadius),
            border: Border.all(
              color: selected ? activeColor : Colors.white12,
              width: selected ? 1.5 : 1.0,
            ),
          ),
          child: Text(
            label,
            style: textStyle ??
                TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold,
                  color: selected ? activeColor : Colors.white70,
                ),
          ),
        ),
      ),
    );
  }
}
