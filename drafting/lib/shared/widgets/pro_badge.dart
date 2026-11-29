import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../theme/app_theme.dart';

/// Insignia dorada PRO para suscriptores activos de Drafting Pass.
class ProBadge extends StatelessWidget {
  final bool compact;

  const ProBadge({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5.5 : 7,
        vertical: compact ? 1.5 : 2.5,
      ),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFF59E0B), AppTheme.hextechGold],
        ),
        borderRadius: BorderRadius.circular(compact ? 6 : 8),
        boxShadow: [
          BoxShadow(
            color: AppTheme.hextechGold.withValues(alpha: 0.35),
            blurRadius: compact ? 4 : 7,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.workspace_premium_rounded,
            size: compact ? 10.5 : 12.5,
            color: Colors.black,
          ),
          SizedBox(width: compact ? 2 : 3),
          Text(
            'PRO',
            style: GoogleFonts.outfit(
              fontSize: compact ? 9.5 : 10.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.6,
              color: Colors.black,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}
