import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

enum SemanticTone { neutral, emerald, sapphire, amber, crimson }

class AppStatusPill extends StatelessWidget {
  final String label;
  final SemanticTone tone;
  final IconData? icon;

  const AppStatusPill({
    super.key,
    required this.label,
    this.tone = SemanticTone.neutral,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color fg, Color border) = switch (tone) {
      SemanticTone.emerald => (
          AppColors.emeraldSoft,
          AppColors.emerald,
          AppColors.emeraldBorder,
        ),
      SemanticTone.sapphire => (
          AppColors.sapphireSoft,
          AppColors.sapphire,
          AppColors.sapphireBorder,
        ),
      SemanticTone.amber => (
          AppColors.amberSoft,
          AppColors.amber,
          AppColors.amberBorder,
        ),
      SemanticTone.crimson => (
          AppColors.crimsonSoft,
          AppColors.crimson,
          AppColors.crimsonBorder,
        ),
      SemanticTone.neutral => (
          AppColors.divider,
          AppColors.slate,
          AppColors.border,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border, width: 0.9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11.5, color: fg),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AppSectionHeader extends StatelessWidget {
  final String title;
  final Color accentColor;
  final Widget? trailing;

  const AppSectionHeader({
    super.key,
    required this.title,
    this.accentColor = AppColors.obsidian,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 4.5,
          height: 22,
          decoration: BoxDecoration(
            color: accentColor,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 18.5,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.35,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}
