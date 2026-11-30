import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../app/app_colors.dart';
import '../core/startup/startup_progress.dart';
import 'learnlite_brand_mark.dart';
import 'learnlite_loader.dart' show LoadingMessages;

/// The LearnLite startup screen, shared by the student (Android) and admin
/// (web) builds: the animated LearnLite logo, one steady message and a
/// progress bar.
///
/// With [progress] the bar follows the real startup stages
/// ([StartupProgress]), but no step counter or percentage is shown and the
/// message does not change per stage: startup reads as one load that then
/// opens Login or Sign Up. Without [progress] (a load after startup, such as
/// a profile after signing in) the bar is indeterminate and [status] is
/// shown.
///
/// The panel pops in once per app run; later startup screens (for example
/// the auth gate's splash right after the app opens) appear without
/// replaying the intro, so the hand-over is seamless.
///
/// Dark like the Android launch screen.
class StartupScreen extends StatefulWidget {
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

  /// Whether the pop-in intro already ran in this app run.
  static bool _introShown = false;

  @visibleForTesting
  static void resetIntro() => _introShown = false;

  @override
  State<StartupScreen> createState() => _StartupScreenState();

  static Duration _motion(BuildContext context, int ms) =>
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
      ? Duration.zero
      : Duration(milliseconds: ms);
}

class _StartupScreenState extends State<StartupScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (StartupScreen._introShown || reduceMotion) {
      _intro.value = 1;
    } else if (!_intro.isAnimating && _intro.value == 0) {
      StartupScreen._introShown = true;
      _intro.forward();
    }
  }

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.progress;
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
                      child: _PopIn(
                        animation: CurvedAnimation(
                          parent: _intro,
                          curve: const Interval(0, 0.6),
                        ),
                        child: body,
                      ),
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
    final text = p != null
        ? LoadingMessages.startup
        : (widget.status ?? 'Loading…');
    return _GlassPanel(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The logo pops in a beat after the panel, and its ring shows that
          // work is running. Its space is kept when startup fails, so the
          // panel does not jump.
          SizedBox.square(
            dimension: _logoArea,
            child: failed
                ? const Center(
                    child: Icon(
                      Icons.error_outline_rounded,
                      color: AppColors.gold,
                      size: 44,
                    ),
                  )
                : _PopIn(
                    animation: CurvedAnimation(
                      parent: _intro,
                      curve: const Interval(0.25, 1),
                    ),
                    from: 0.4,
                    child: const _AnimatedLogo(
                      key: ValueKey('startup-spinner'),
                      size: _logoArea,
                    ),
                  ),
          ),
          const SizedBox(height: 18),
          Text(
            widget.title,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Learn the Subanen language',
            style: TextStyle(fontSize: 13, color: Color(0xB3FAF3E8)),
          ),
          const SizedBox(height: 22),
          AnimatedSwitcher(
            duration: StartupScreen._motion(context, 220),
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.center,
              children: [...previous, ?current],
            ),
            child: Text(
              failed ? 'Startup stopped' : text,
              key: ValueKey(failed ? 'failed' : text),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 14),
          _Bar(progress: p, failed: failed),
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
            if (widget.onRetry != null) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const ValueKey('startup-retry'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.white,
                  minimumSize: const Size(160, 46),
                ),
                onPressed: widget.onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Try again'),
              ),
            ],
          ],
        ],
      ),
    );
  }

  static const _logoArea = 128.0;
}

/// Fades [child] in while scaling it up from [from] with a slight overshoot.
class _PopIn extends StatelessWidget {
  const _PopIn({required this.animation, required this.child, this.from = 0.86});

  final Animation<double> animation;
  final Widget child;
  final double from;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (context, child) {
      final t = animation.value;
      final scale = from + (1 - from) * Curves.easeOutBack.transform(t);
      return Opacity(
        opacity: Curves.easeOut.transform(t.clamp(0, 1)),
        child: Transform.scale(scale: scale, child: child),
      );
    },
  );
}

/// The LearnLite brand mark with a soft breathing glow and a rotating
/// red-to-gold ring around it, looping while it is on screen. Still when
/// the system asks for reduced motion.
class _AnimatedLogo extends StatefulWidget {
  const _AnimatedLogo({required this.size, super.key});

  final double size;

  @override
  State<_AnimatedLogo> createState() => _AnimatedLogoState();
}

class _AnimatedLogoState extends State<_AnimatedLogo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion) {
      _loop
        ..stop()
        ..value = 0;
    } else if (!_loop.isAnimating) {
      _loop.repeat();
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final markSize = size * 0.56;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _loop,
        builder: (context, _) {
          final t = _loop.value;
          // 0..1..0 twice per loop, for the breathing glow and mark.
          final breath = (1 - math.cos(t * 4 * math.pi)) / 2;
          return Stack(
            alignment: Alignment.center,
            children: [
              // Soft halo.
              Container(
                width: markSize * (1.25 + 0.12 * breath),
                height: markSize * (1.25 + 0.12 * breath),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withValues(
                        alpha: 0.30 + 0.20 * breath,
                      ),
                      blurRadius: 36,
                      spreadRadius: 2,
                    ),
                  ],
                ),
              ),
              // Rotating ring.
              Transform.rotate(
                angle: t * 2 * math.pi,
                child: CustomPaint(
                  size: Size.square(size),
                  painter: const _RingPainter(),
                ),
              ),
              Transform.scale(
                scale: 1 + 0.04 * breath,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(markSize * 0.19),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x66000000),
                        blurRadius: 18,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  child: LearnLiteBrandMark(size: markSize),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A thin arc that fades from transparent through brand red to gold.
class _RingPainter extends CustomPainter {
  const _RingPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 3.5;
    final rect = (Offset.zero & size).deflate(stroke);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0x1FFAF3E8);
    canvas.drawOval(rect, track);
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..shader = const SweepGradient(
        colors: [Color(0x00C8202A), AppColors.primary, AppColors.gold],
        stops: [0, 0.6, 1],
      ).createShader(rect);
    canvas.drawArc(rect, 0, math.pi * 1.5, false, arc);
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) => false;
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
        minHeight: 5,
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
      value: '${p.percent} percent',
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
    borderRadius: BorderRadius.circular(28),
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
      child: Container(
        padding: const EdgeInsets.fromLTRB(28, 32, 28, 28),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0x1FFAF3E8), Color(0x0AFAF3E8)],
          ),
          borderRadius: BorderRadius.circular(28),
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
