import 'package:flutter/material.dart';

import '../app/app_colors.dart';
import '../core/learning_experience/learning_experience.dart';
import 'pressable.dart';
import '../core/localization/app_language.dart';

enum LearnLiteButtonVariant { filled, outlined }

class LearnLiteButton extends StatelessWidget {
  const LearnLiteButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.isLoading = false,
    this.variant = LearnLiteButtonVariant.filled,
    this.maxLines = 1,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final LearnLiteButtonVariant variant;

  /// Label lines before it is cut with "…". One everywhere by default; a
  /// label whose end must stay readable (a countdown) can allow more.
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final isFilled = variant == LearnLiteButtonVariant.filled;
    // Easy Mode makes buttons taller; Standard keeps 52.
    final height = ExperiencePresentation.of(
      LearningExperienceScope.of(context),
    ).buttonHeight;
    final content = isLoading
        ? SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2.4,
              color: isFilled ? AppColors.white : AppColors.primary,
            ),
          )
        : Row(
            mainAxisSize: MainAxisSize.max,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 20),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  context.tr(label),
                  maxLines: maxLines,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          );
    // Label and spinner cross-fade instead of swapping in one frame. Taps are
    // still blocked by `isLoading` below, not by the animation.
    final child = AnimatedSwitcher(
      duration: reduceMotionOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      child: KeyedSubtree(key: ValueKey(isLoading), child: content),
    );

    final enabled = !isLoading && onPressed != null;
    final Widget button;
    if (!isFilled) {
      button = OutlinedButton(
        onPressed: isLoading ? null : onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primary,
          backgroundColor: AppColors.white,
          side: BorderSide(
            color: AppColors.primary.withValues(alpha: 0.35),
            width: 1.5,
          ),
          minimumSize: Size.fromHeight(height),
        ),
        child: child,
      );
    } else {
      button = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          boxShadow: enabled
              ? [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.28),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: FilledButton(
          onPressed: isLoading ? null : onPressed,
          style: FilledButton.styleFrom(
            minimumSize: Size.fromHeight(height),
            disabledBackgroundColor: isLoading
                ? AppColors.primary.withValues(alpha: 0.75)
                : null,
          ),
          child: child,
        ),
      );
    }
    return Pressable(enabled: enabled, child: button);
  }
}
