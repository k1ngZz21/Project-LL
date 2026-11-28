import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../app/app_colors.dart';
import '../core/startup/startup_progress.dart';
import 'learnlite_brand_mark.dart';

/// The LearnLite startup screen, shared by the student (Android) and admin
/// (web) builds: brand, an animated spinner and a progress bar together.
///
/// With [progress] the bar, the percentage and "Step N of M" come from the
/// real startup stages ([StartupProgress]); the spinner shows that the
/// current stage is running. Without [progress] (a load after startup, such
/// as a profile after signing in) the bar is indeterminate and no number is
/// shown, because none could be measured.
///
/// Dark like the Android launch screen, so the hand-over is seamless.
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
          child: Stack(
            fit: StackFit.expand,
            children: [
              const _Backdrop(),
              SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: body,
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

  Widget _content(BuildContext context, StartupProgress? p) {
    final failed = p?.failed ?? false;
    final text = p?.status ?? status ?? 'Loading…';
    return _GlassPanel(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const LearnLiteBrandMark(size: 64),
          const SizedBox(height: 14),
          Text(
            title,
            style: const TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Learn the Subanen language',
            style: TextStyle(fontSize: 13, color: Color(0xB3FAF3E8)),
          ),
          const SizedBox(height: 28),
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
                    failed ? 'Startup stopped' : text,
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
            Row(
              children: [
                Text(
                  'Step ${p.step} of ${p.total}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xB3FAF3E8),
                  ),
                ),
                const Spacer(),
                Text(
                  '${p.percent}%',
                  key: const ValueKey('startup-percent'),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          if (p != null && p.slow && !failed) ...[
            const SizedBox(height: 14),
            const Text(
              'This is taking longer than usual. Lessons, vocabulary and quizzes '
              'do not need the Internet.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Color(0xCCFAF3E8)),
            ),
          ],
          if (p?.notice case final notice?) ...[
            const SizedBox(height: 14),
            Text(
              notice,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: Color(0xCCFAF3E8)),
            ),
          ],
          if (failed) ...[
            const SizedBox(height: 16),
            Text(
              p!.error!,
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
                label: const Text('Try again'),
              ),
            ],
          ],
        ],
      ),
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
    const track = Color(0x26FAF3E8);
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
      return Semantics(label: 'Loading', child: bar(null));
    }
    final target = p.fraction;
    return Semantics(
      label: 'Startup progress',
      value: '${p.percent} percent, step ${p.step} of ${p.total}',
      child: StartupScreen._motion(context, 1) == Duration.zero
          ? bar(target)
          : TweenAnimationBuilder<double>(
              tween: Tween(end: target),
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => bar(value),
            ),
    );
  }
}

class _GlassPanel extends StatelessWidget {
  const _GlassPanel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(24),
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
      child: Container(
        padding: const EdgeInsets.fromLTRB(28, 32, 28, 26),
        decoration: BoxDecoration(
          color: const Color(0x14FAF3E8),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0x29FAF3E8)),
        ),
        child: child,
      ),
    ),
  );
}

/// Two soft brand glows (red and gold) behind the glass panel.
class _Backdrop extends StatelessWidget {
  const _Backdrop();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: RadialGradient(
        center: Alignment(-0.7, -0.8),
        radius: 1.1,
        colors: [Color(0x55C8202A), Color(0x00111111)],
      ),
    ),
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0.9, 0.9),
          radius: 0.9,
          colors: [Color(0x33F5C518), Color(0x00111111)],
        ),
      ),
    ),
  );
}
