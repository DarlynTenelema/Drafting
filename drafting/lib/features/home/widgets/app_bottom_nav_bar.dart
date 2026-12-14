import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../theme/app_theme.dart';

/// Barra de navegación inferior enfocada en las 5 pantallas principales:
/// (Libro | Laboratorio | Index [centro] | Aureon | Game).
class AppBottomNavBar extends StatelessWidget {
  final int currentTab;
  final int briefUnreadCount;
  final bool hasLiveEvent;
  final bool enableCoachChat;
  final ValueChanged<int> onTabSelected;

  const AppBottomNavBar({
    super.key,
    required this.currentTab,
    required this.onTabSelected,
    this.briefUnreadCount = 0,
    this.hasLiveEvent = false,
    this.enableCoachChat = false,
  });

  @override
  Widget build(BuildContext context) {
    final int gameTabIndex = enableCoachChat ? 4 : 3;

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.deepDarkBg,
        border: Border(
          top: BorderSide(
            color: Colors.white.withValues(alpha: 0.08),
            width: 0.8,
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 12,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 62,
          child: Row(
            children: [
              _NavBarItem(
                index: 0,
                isSelected: currentTab == 0,
                icon: Icons.auto_stories_rounded,
                activeColor: AppTheme.hextechGold,
                label: 'Libro',
                onTap: () => onTabSelected(0),
              ),
              _NavBarItem(
                index: 1,
                isSelected: currentTab == 1,
                icon: Icons.science_rounded,
                activeColor: AppTheme.hextechEmerald,
                label: 'Laboratorio',
                onTap: () => onTabSelected(1),
              ),
              _NavBarItem(
                index: 2,
                isSelected: currentTab == 2,
                icon: Icons.bolt_rounded,
                activeColor: AppTheme.hextechCyan,
                label: 'Index',
                isCenterHero: true,
                showBadge: hasLiveEvent || briefUnreadCount > 0,
                onTap: () => onTabSelected(2),
              ),
              if (enableCoachChat)
                _NavBarItem(
                  index: 3,
                  isSelected: currentTab == 3,
                  icon: Icons.auto_awesome,
                  activeColor: AppTheme.hextechPurple,
                  label: 'Aureon',
                  onTap: () => onTabSelected(3),
                ),
              _NavBarItem(
                index: gameTabIndex,
                isSelected: currentTab == gameTabIndex,
                icon: Icons.sports_esports_rounded,
                activeColor: AppTheme.hextechGold,
                label: 'Game',
                onTap: () => onTabSelected(gameTabIndex),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavBarItem extends StatelessWidget {
  final int index;
  final bool isSelected;
  final IconData icon;
  final Color activeColor;
  final String label;
  final bool showBadge;
  final bool isCenterHero;
  final VoidCallback onTap;

  const _NavBarItem({
    required this.index,
    required this.isSelected,
    required this.icon,
    required this.activeColor,
    required this.label,
    required this.onTap,
    this.showBadge = false,
    this.isCenterHero = false,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Tooltip(
        message: label,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          splashColor: activeColor.withValues(alpha: 0.08),
          highlightColor: Colors.transparent,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    padding: EdgeInsets.symmetric(
                      horizontal: isCenterHero ? 14 : 8,
                      vertical: isCenterHero ? 4 : 2,
                    ),
                    decoration: isCenterHero
                        ? BoxDecoration(
                            color: isSelected
                                ? activeColor.withValues(alpha: 0.18)
                                : Colors.white.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isSelected
                                  ? activeColor.withValues(alpha: 0.65)
                                  : Colors.white.withValues(alpha: 0.1),
                              width: 1.1,
                            ),
                            boxShadow: isSelected
                                ? [
                                    BoxShadow(
                                      color: activeColor.withValues(alpha: 0.35),
                                      blurRadius: 10,
                                    ),
                                  ]
                                : null,
                          )
                        : null,
                    child: AnimatedScale(
                      scale: isSelected ? 1.1 : 1.0,
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        icon,
                        color: isSelected
                            ? activeColor
                            : Colors.white.withValues(alpha: 0.45),
                        size: isCenterHero ? 23 : 22,
                      ),
                    ),
                  ),
                  if (showBadge)
                    Positioned(
                      right: 2,
                      top: -1,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: AppTheme.hextechCrimson,
                          shape: BoxShape.circle,
                          border: Border.all(color: AppTheme.deepDarkBg, width: 1.4),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: AppTypography.display(
                      fontSize: 9.8,
                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                      color: isSelected
                          ? activeColor
                          : Colors.white.withValues(alpha: 0.48),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
