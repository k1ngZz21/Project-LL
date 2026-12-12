import 'package:flutter/material.dart';

import '../app/app_colors.dart';
import 'empty_state.dart';
import 'pressable.dart';
import '../core/localization/app_language.dart';

/// Shared loading, error and offline states. Which one to use:
///
/// * **Skeleton** (`skeleton.dart`): the shape of the content is known.
/// * **[InlineSpinner]**: a short action next to where it happens (a
///   button, a send icon, a small request).
/// * **[TaskProgress]**: work whose amount is known (files downloaded of a
///   total, bytes of a picture). With no measurable total it shows an
///   indeterminate bar; it never invents a percentage.
/// * **Nothing**: instant local reads and navigation. Skeletons already
///   stay invisible for their first 150 ms for this reason.

/// A small circular spinner for an action in progress.
class InlineSpinner extends StatelessWidget {
  const InlineSpinner({
    this.size = 18,
    this.color = AppColors.primary,
    this.label = 'Working',
    super.key,
  });

  final double size;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.tr(label),
    value: context.tr('In progress'),
    child: SizedBox.square(
      dimension: size,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        strokeCap: StrokeCap.round,
        color: color,
      ),
    ),
  );
}

/// A labelled linear progress bar. [value] is the measured fraction done
/// (0–1); null shows an indeterminate bar for work with no known total.
class TaskProgress extends StatelessWidget {
  const TaskProgress({required this.label, this.value, this.detail, super.key});

  final String label;
  final double? value;

  /// Measured detail such as "2 of 5 files"; shown under the bar.
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fraction = value?.clamp(0.0, 1.0);
    final percent = fraction == null ? null : '${(fraction * 100).round()}%';
    return Semantics(
      label: context.tr(label),
      value: percent ?? context.tr('In progress'),
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.tr(label),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.inkSoft,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (percent != null)
                  Text(
                    percent,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: AppColors.goldDeep,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                key: const ValueKey('task-progress-bar'),
                value: fraction,
                minHeight: 6,
                color: AppColors.primary,
                backgroundColor: AppColors.creamSecondary,
              ),
            ),
            if (detail case final text?) ...[
              const SizedBox(height: 4),
              Text(
                text,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: AppColors.gray,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Something failed; says what and offers a retry when one can help.
class ErrorState extends StatelessWidget {
  const ErrorState({
    required this.message,
    this.title = 'Something went wrong',
    this.onRetry,
    this.retryLabel = 'Try again',
    this.icon = Icons.error_outline,
    super.key,
  });

  final String title;
  final String message;
  final VoidCallback? onRetry;
  final String retryLabel;
  final IconData icon;

  @override
  Widget build(BuildContext context) => EmptyState(
    icon: icon,
    title: context.tr(title),
    message: context.tr(message),
    action: onRetry == null
        ? null
        : OutlinedButton.icon(
            key: const ValueKey('error-state-retry'),
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: Text(context.tr(retryLabel)),
          ),
  );
}

/// The device cannot reach the classroom computer. Lessons, vocabulary,
/// quizzes and progress stay usable, so the message says so.
class OfflineState extends StatelessWidget {
  const OfflineState({
    this.message =
        'You are offline. Your lessons, vocabulary, quizzes and progress '
        'still work on this device.',
    this.onRetry,
    super.key,
  });

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => ErrorState(
    icon: Icons.wifi_off_rounded,
    title: 'Not connected',
    message: message,
    onRetry: onRetry,
  );
}

/// Fades from a loading placeholder to the content once it arrives.
class LoadingSwitcher extends StatelessWidget {
  const LoadingSwitcher({
    required this.isLoading,
    required this.placeholder,
    required this.child,
    super.key,
  });

  final bool isLoading;
  final Widget placeholder;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: reduceMotionOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220),
    switchInCurve: Curves.easeOut,
    switchOutCurve: Curves.easeIn,
    layoutBuilder: (current, previous) => Stack(
      alignment: Alignment.topCenter,
      children: [...previous, ?current],
    ),
    child: KeyedSubtree(
      key: ValueKey(isLoading),
      child: isLoading ? placeholder : child,
    ),
  );
}
