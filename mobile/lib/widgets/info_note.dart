import 'package:flutter/material.dart';

import '../app/app_colors.dart';
import '../app/app_theme.dart';
import '../core/localization/app_language.dart';

enum InfoNoteTone { neutral, warning, danger }

/// A one-line note inside a screen: an icon, a sentence and an optional
/// action. Used for things the learner should know but not act on first
/// (works offline, XP rules, the classroom computer is unreachable).
///
/// It is deliberately quiet: a tinted strip, no shadow, no heading.
class InfoNote extends StatelessWidget {
  const InfoNote({
    required this.message,
    this.icon = Icons.info_outline_rounded,
    this.tone = InfoNoteTone.neutral,
    this.action,
    super.key,
  });

  final String message;
  final IconData icon;
  final InfoNoteTone tone;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (tone) {
      InfoNoteTone.neutral => (AppColors.creamSecondary, AppColors.inkSoft),
      InfoNoteTone.warning => (AppColors.warningSoft, AppColors.warning),
      InfoNoteTone.danger => (AppColors.dangerSoft, AppColors.danger),
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.md,
        AppSpace.sm + 2,
        AppSpace.md,
        AppSpace.sm + 2,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        children: [
          ExcludeSemantics(child: Icon(icon, size: 18, color: foreground)),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(
              context.tr(message),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tone == InfoNoteTone.neutral
                    ? AppColors.inkSoft
                    : AppColors.ink,
              ),
            ),
          ),
          if (action != null) ...[const SizedBox(width: AppSpace.sm), action!],
        ],
      ),
    );
  }
}
