part of 'ios_launch_donation_sheet.dart';

class IosLaunchCampaign {
  IosLaunchCampaign._();

  static final DateTime campaignStart = DateTime(2026, 12, 8);
  static final DateTime deadline = DateTime(2026, 12, 31, 23, 59, 59);

  static const int goal = 700;
  static const int baseCount = 279;
  static const int dailyStep = 20;
  static const int preDeadlineCap = 688; // 31 dic: faltan exactamente 12 (688/700)
  static const int donorBoost = 28; // Al donar sube de 279 -> 307 (+28)

  static int supporterCount({required bool hasDonated, DateTime? now}) {
    final current = now ?? DateTime.now();
    final today = DateTime(current.year, current.month, current.day);
    final daysElapsed = today.difference(campaignStart).inDays;
    final safeDays = daysElapsed < 0 ? 0 : daysElapsed;

    int count = baseCount + (safeDays * dailyStep);
    if (count > preDeadlineCap) count = preDeadlineCap;
    if (current.month == 12 && current.day >= 31) {
      count = preDeadlineCap;
    }

    if (hasDonated) {
      count += donorBoost;
      if (count > goal) count = goal;
    }
    return count;
  }

  static double progressRatio({required bool hasDonated, DateTime? now}) {
    final count = supporterCount(hasDonated: hasDonated, now: now);
    return (count / goal).clamp(0.0, 1.0);
  }

  static Duration remaining([DateTime? now]) {
    final current = now ?? DateTime.now();
    final diff = deadline.difference(current);
    return diff.isNegative ? Duration.zero : diff;
  }

  static bool isExpired([DateTime? now]) => remaining(now) == Duration.zero;

  static int daysLeft([DateTime? now]) => remaining(now).inDays;

  /// Verde (> 10 días) -> Amarillo (6-10 días) -> Rojo (<= 5 días)
  static Color urgencyColor([DateTime? now]) {
    final days = daysLeft(now);
    if (days <= 5) return AppTheme.hextechCrimson;
    if (days <= 10) return AppTheme.hextechAmber;
    return AppTheme.hextechEmerald;
  }

  static bool isCritical([DateTime? now]) => daysLeft(now) <= 5;

  static String formatCountdown([DateTime? now]) {
    final diff = remaining(now);
    if (diff == Duration.zero) return 'Finalizada';
    final days = diff.inDays;
    final hours = diff.inHours % 24;
    final minutes = diff.inMinutes % 60;
    if (days > 0) {
      return '${days}d ${hours.toString().padLeft(2, '0')}h';
    }
    return '${hours}h ${minutes.toString().padLeft(2, '0')}m';
  }
}

/// Tarjeta exterior de la campaña "Salida a iOS" para el IndexScreen.
/// - Más ancha y visible, con temporizador en vivo hasta el 31 de diciembre.
/// - Cambia de color automáticamente: Verde (>10d) -> Amarillo (<=10d) -> Rojo (<=5d).
/// - En fase roja agrega "¡¡La oferta está a punto de expirar!!".
/// - Si el usuario ya donó, muestra "Gracias por tu aporte :D" con ícono feliz.

class _CampaignBenefit {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;

  const _CampaignBenefit({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
  });
}
