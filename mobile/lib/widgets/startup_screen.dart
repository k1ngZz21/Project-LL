import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../app/app_colors.dart';
import '../app/app_theme.dart';
import '../core/startup/startup_progress.dart';
import 'decorative_border.dart';
import 'learnlite_brand_mark.dart';
import '../core/localization/app_language.dart';

/// The LearnLite startup screen, shared by the student (Android) and admin
/// (web) builds: brand, an animated spinner and a progress bar together.
///
/// With [progress] the bar and the percentage come from the real startup
/// stages ([StartupProgress]); the spinner shows that the
/// current stage is running. Without [progress] (a load after startup, such
/// as a profile after signing in) the bar is indeterminate and no number is
/// shown, because none could be measured.
///
/// Dark like the Android launch screen, so the hand-over is seamless. Plain
/// black with the woven border once at the foot: no panel, blur or glow.
class StartupScreen extends StatelessWidget {
  const StartupScreen({
    this.progress,
    this.status,
    this.onRetry,
    this.title = 'LearnLite',
    super.key,
  });

  final StartupProgress? progress;

  /// Status text when there is no [progress].
  final String? status;

  /// Shown as "Try again" when [progress] failed.
  final VoidCallback? onRetry;
  final String title;

  @override
  Widget build(BuildContext context) {
    final p = progress;
    final body = p == null
        ? _content(context, null)
        : ListenableBuilder(
            listenable: p,
            builder: (context, _) => _content(context, p),
          );
    // Light status-bar icons on the dark screen.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Material(
        color: AppColors.darkBackground,
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: AppColors.cream),
          child: Column(
            children: [
              Expanded(
                child: SafeArea(
                  bottom: false,
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(AppSpace.xxl),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 360),
                        child: body,
                      ),
                    ),
                  ),
                ),
              ),
              const DecorativeBorder(),
              ColoredBox(
                color: AppColors.darkBackground,
                child: SizedBox(
                  width: double.infinity,
                  height: MediaQuery.paddingOf(context).bottom,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, StartupProgress? p) {
    final failed = p?.failed ?? false;
    final text = context.tr(p?.status ?? status ?? 'Loading…');
    final muted = AppColors.cream.withValues(alpha: 0.72);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const LearnLiteBrandMark(size: 64),
        const SizedBox(height: AppSpace.md),
        Text(
          title,
          style: Theme.of(context).textTheme.headlineLarge
              ?.copyWith(color: AppColors.cream),
        ),
        const SizedBox(height: AppSpace.xs),
        TrText(
          'Learn the Subanen language',
          style: TextStyle(fontSize: 13, color: muted),
        ),
        const SizedBox(height: AppSpace.xxl),
        Row(
          children: [
            SizedBox.square(
              dimension: 22,
              child: failed
                  ? const Icon(
                      Icons.error_outline_rounded,
                      color: AppColors.gold,
                      size: 22,
                    )
                  : const CircularProgressIndicator(
                      key: ValueKey('startup-spinner'),
                      strokeWidth: 2.6,
                      strokeCap: StrokeCap.round,
                      color: AppColors.gold,
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AnimatedSwitcher(
                duration: _motion(context, 220),
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.centerLeft,
                  children: [...previous, ?current],
                ),
                child: Text(
                  failed ? context.tr('Startup stopped') : text,
                  key: ValueKey(failed ? 'failed' : text),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _Bar(progress: p, failed: failed),
        const SizedBox(height: 8),
        if (p != null)
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              '${p.percent}%',
              key: const ValueKey('startup-percent'),
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        if (p?.notice case final notice?) ...[
          const SizedBox(height: 14),
          Text(
            context.tr(notice),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: muted),
          ),
        ],
        if (failed) ...[
          const SizedBox(height: 16),
          Text(
            context.tr(p!.error!),
            key: const ValueKey('startup-error'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, height: 1.4),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const ValueKey('startup-retry'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.white,
                minimumSize: const Size(160, 46),
              ),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const TrText('Try again'),
            ),
          ],
        ],
      ],
    );
  }

  static Duration _motion(BuildContext context, int ms) =>
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
      ? Duration.zero
      : Duration(milliseconds: ms);
}

class _Bar extends StatelessWidget {
  const _Bar({required this.progress, required this.failed});

  final StartupProgress? progress;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final track = AppColors.cream.withValues(alpha: 0.15);
    final color = failed ? AppColors.gray : AppColors.primary;
    Widget bar(double? value) => ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: LinearProgressIndicator(
        value: value,
        minHeight: 6,
        color: color,
        backgroundColor: track,
      ),
    );
    final p = progress;
    if (p == null) {
      return Semantics(label: context.tr('Loading'), child: bar(null));
    }
    final target = p.fraction;
    return Semantics(
      label: context.tr('Startup progress'),
      value: context.tr('{percent} percent', {'percent': p.percent}),
      child: StartupScreen._motion(context, 1) == Duration.zero
          ? bar(target)
          : TweenAnimationBuilder<double>(
              tween: Tween(end: target),
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => bar(value),
            ),
    );
  }
}
