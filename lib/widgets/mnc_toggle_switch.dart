import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// MNC Corporate Enterprise Animated Toggle Switch
/// Follows Apple iOS & Fortune 500 Enterprise Design Guidelines.
class MncSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color activeColor;
  final Color inactiveColor;
  final double width;
  final double height;
  final bool enabled;

  const MncSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor = const Color(0xFF0F172A),
    this.inactiveColor = const Color(0xFFCBD5E1),
    this.width = 48.0,
    this.height = 28.0,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final Color resolvedActive = (isDark && activeColor == const Color(0xFF0F172A))
        ? AppColors.sapphire
        : activeColor;
    final Color resolvedInactive =
        (isDark && inactiveColor == const Color(0xFFCBD5E1))
            ? Colors.white24
            : inactiveColor;
    final bool isInteractive = enabled && onChanged != null;
    final Color currentBg = !isInteractive
        ? (isDark ? Colors.white12 : const Color(0xFFE2E8F0))
        : (value ? resolvedActive : resolvedInactive);

    return GestureDetector(
      onTap: isInteractive
          ? () {
              HapticFeedback.lightImpact();
              onChanged!(!value);
            }
          : null,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeInOutCubic,
        width: width,
        height: height,
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(height / 2),
          color: currentBg,
          boxShadow: [
            BoxShadow(
              color: (value ? activeColor : Colors.black).withValues(
                alpha: value ? 0.28 : 0.06,
              ),
              blurRadius: value ? 6 : 3,
              offset: const Offset(0, 1.5),
            ),
          ],
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeInOutCubic,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: height - 5,
            height: height - 5,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.16),
                  blurRadius: 4,
                  offset: const Offset(0, 1.5),
                ),
              ],
            ),
            child: Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: value
                    ? Icon(
                        Icons.check_rounded,
                        key: const ValueKey('check'),
                        size: (height - 5) * 0.58,
                        color: resolvedActive,
                      )
                    : Container(
                        key: const ValueKey('off_dot'),
                        width: 4,
                        height: 4,
                        decoration: const BoxDecoration(
                          color: Color(0xFF94A3B8),
                          shape: BoxShape.circle,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// MNC Corporate Enterprise Switch Tile Card
/// Premium bordered container with dynamic status pill badge and smooth micro-interactions.
class MncSwitchTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeColor;
  final Color? iconColor;
  final String? badgeText;
  final bool enabled;
  final EdgeInsetsGeometry? margin;

  const MncSwitchTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.activeColor = const Color(0xFF0F172A),
    this.iconColor,
    this.badgeText,
    this.enabled = true,
    this.margin,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final onSurface = theme.colorScheme.onSurface;
    final muted = onSurface.withValues(alpha: 0.68);
    final rawIconColor = iconColor ?? const Color(0xFF0F172A);
    final rawActiveColor = activeColor ?? const Color(0xFF0F172A);
    final effectiveIconColor =
        (isDark && rawIconColor == const Color(0xFF0F172A))
            ? AppColors.sapphireBright
            : rawIconColor;
    final effectiveActiveColor =
        (isDark && rawActiveColor == const Color(0xFF0F172A))
            ? AppColors.sapphire
            : rawActiveColor;
    final String statusLabel = badgeText ?? (value ? 'ACTIVE' : 'OFF');

    return Container(
      margin: margin ?? const EdgeInsets.only(bottom: 11),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: value
              ? effectiveActiveColor.withValues(alpha: 0.45)
              : theme.dividerColor,
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: (value ? effectiveActiveColor : Colors.black).withValues(
              alpha: value ? 0.06 : 0.02,
            ),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Icon Container
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              gradient: value
                  ? LinearGradient(
                      colors: isDark
                          ? [AppColors.sapphire, AppColors.sapphireBright]
                          : const [Color(0xFF0F172A), Color(0xFF334155)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    )
                  : null,
              color: value ? null : theme.scaffoldBackgroundColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: value
                    ? effectiveActiveColor
                    : theme.dividerColor,
                width: 1,
              ),
            ),
            child: Icon(
              icon,
              color: value ? Colors.white : effectiveIconColor,
              size: 22,
            ),
          ),
          const SizedBox(width: 13),

          // Titles & Status Pill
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
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: onSurface,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: value
                            ? effectiveActiveColor
                            : theme.scaffoldBackgroundColor,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: value
                              ? effectiveActiveColor
                              : theme.dividerColor,
                        ),
                      ),
                      child: Text(
                        statusLabel,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: value ? Colors.white : muted,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: muted,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),

          // MNC Physical Slider
          MncSwitch(
            value: value,
            onChanged: enabled ? onChanged : null,
            activeColor: effectiveActiveColor,
            enabled: enabled,
          ),
        ],
      ),
    );
  }
}

/// MNC Corporate Elevated Action Button
class MncButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color backgroundColor;
  final Color textColor;
  final bool isLoading;
  final double height;
  final double? width;
  final EdgeInsetsGeometry? padding;

  const MncButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.backgroundColor = const Color(0xFF0F172A),
    this.textColor = Colors.white,
    this.isLoading = false,
    this.height = 48.0,
    this.width,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final resolvedBg = (isDark && backgroundColor == const Color(0xFF0F172A))
        ? AppColors.sapphire
        : backgroundColor;
    return SizedBox(
      height: height,
      width: width,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: resolvedBg,
          foregroundColor: textColor,
          disabledBackgroundColor:
              isDark ? Colors.white12 : const Color(0xFFCBD5E1),
          disabledForegroundColor: Colors.white70,
          elevation: 0,
          padding: padding ?? const EdgeInsets.symmetric(horizontal: 20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onPressed: isLoading ? null : onPressed,
        child: isLoading
            ? SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(textColor),
                ),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 18),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.2,
                        color: textColor,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
