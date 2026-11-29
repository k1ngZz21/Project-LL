import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../app/app_colors.dart';
import 'async_states.dart';
import 'pressable.dart';

/// Loading messages, one per real operation. Use the one that matches the
/// work being waited for; never show a message for work that is not running.
abstract final class LoadingMessages {
  static const startup = 'Preparing your learning experience…';
  static const tutor = 'Your AI tutor is getting ready…';
  static const lessons = 'Loading your lessons…';
  static const openingLesson = 'Opening your lesson…';
  static const progress = 'Checking your learning progress…';
}

/// LearnLite's animated loader: an open book with a turning page (an
/// original Lottie animation in brand red and gold).
///
/// It follows the same rules as the skeletons (see `async_states.dart`):
///
/// * **Nothing for fast work.** It stays invisible for [delay] (150 ms by
///   default) while keeping its space, so a quick local SQLite read never
///   flashes an animation. The animation does not run while invisible.
/// * **Reduced motion.** When the system asks for less motion it shows a
///   still frame of the book and no fade.
/// * **Stops with the work.** The animation runs only while this widget is
///   on screen; its controller is disposed with it, and it pauses on its
///   own when its route is hidden ([TickerMode]).
/// * **Fallback.** If the animation cannot be loaded, a plain spinner is
///   shown instead.
///
/// Use [LearnLiteLoader.fullScreen] for a page whose content is not known
/// yet, [LearnLiteLoader.inline] next to a slow action, and
/// [LearnLiteLoadingOverlay] over content that is busy. Pass [progress] only
/// when a real fraction is known; without it no number is shown.
class LearnLiteLoader extends StatefulWidget {
  const LearnLiteLoader({
    this.message,
    this.size = 120,
    this.progress,
    this.progressDetail,
    this.onDark = false,
    this.inline = false,
    this.delay = const Duration(milliseconds: 150),
    @visibleForTesting this.assetName = asset,
    super.key,
  });

  /// A centred loader for a whole page or section.
  const LearnLiteLoader.fullScreen({
    String? message,
    double? progress,
    String? progressDetail,
    bool onDark = false,
    Duration delay = const Duration(milliseconds: 150),
    Key? key,
  }) : this(
         message: message,
         size: 150,
         progress: progress,
         progressDetail: progressDetail,
         onDark: onDark,
         delay: delay,
         key: key,
       );

  /// A small loader in a row with its message.
  const LearnLiteLoader.inline({
    String? message,
    double size = 36,
    bool onDark = false,
    Duration delay = const Duration(milliseconds: 150),
    Key? key,
  }) : this(
         message: message,
         size: size,
         onDark: onDark,
         inline: true,
         delay: delay,
         key: key,
       );

  static const asset = 'assets/animations/learnlite_loading.json';

  /// The frame shown when motion is reduced: the open book at rest.
  static const stillFrame = 0.0;

  final String? message;
  final double size;

  /// The measured fraction done (0–1), or null when it cannot be measured.
  final double? progress;
  final String? progressDetail;

  /// Light text for dark backgrounds such as the startup screen.
  final bool onDark;
  final bool inline;
  final Duration delay;

  /// The animation file; tests replace it to check the fallback.
  final String assetName;

  @override
  State<LearnLiteLoader> createState() => _LearnLiteLoaderState();
}

class _LearnLiteLoaderState extends State<LearnLiteLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  Timer? _reveal;
  late bool _visible = widget.delay <= Duration.zero;
  bool _reduceMotion = false;

  /// The animation's controller, so tests can check that it loops.
  @visibleForTesting
  AnimationController get controller => _controller;

  @override
  void initState() {
    super.initState();
    if (!_visible) {
      _reveal = Timer(widget.delay, () {
        if (!mounted) return;
        setState(() => _visible = true);
        _sync();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = reduceMotionOf(context);
    _sync();
  }

  @override
  void dispose() {
    _reveal?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onLoaded(LottieComposition composition) {
    if (!mounted) return;
    _controller.duration = composition.duration;
    _sync();
  }

  /// Runs the loop only while visible, loaded and motion is allowed.
  void _sync() {
    final run = _visible && !_reduceMotion && _controller.duration != null;
    if (run) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
      if (_reduceMotion) _controller.value = LearnLiteLoader.stillFrame;
    }
  }

  @override
  Widget build(BuildContext context) {
    final animation = RepaintBoundary(
      child: SizedBox.square(
        dimension: widget.size,
        child: Lottie.asset(
          widget.assetName,
          controller: _controller,
          width: widget.size,
          height: widget.size,
          fit: BoxFit.contain,
          // The animation is drawn at 30 fps; drawing it at 60 would only
          // spend battery.
          frameRate: FrameRate.composition,
          onLoaded: _onLoaded,
          errorBuilder: (context, error, stack) =>
              _Fallback(size: widget.size, onDark: widget.onDark),
        ),
      ),
    );

    final message = widget.message;
    final theme = Theme.of(context);
    final textColor = widget.onDark ? AppColors.cream : AppColors.inkSoft;
    final Widget body;
    if (widget.inline) {
      body = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          animation,
          if (message != null) ...[
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                message,
                style: theme.textTheme.bodyMedium?.copyWith(color: textColor),
              ),
            ),
          ],
        ],
      );
    } else {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          animation,
          if (message != null) ...[
            const SizedBox(height: 14),
            AnimatedSwitcher(
              duration: _reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              child: Text(
                message,
                key: ValueKey(message),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: textColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
          if (widget.progress != null) ...[
            const SizedBox(height: 16),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: TaskProgress(
                label: message ?? 'Loading',
                value: widget.progress,
                detail: widget.progressDetail,
              ),
            ),
          ],
        ],
      );
    }

    return Semantics(
      label: _visible ? (message ?? 'Loading') : null,
      value: _visible && widget.progress == null ? 'In progress' : null,
      liveRegion: _visible,
      child: ExcludeSemantics(
        child: AnimatedOpacity(
          opacity: _visible ? 1 : 0,
          duration: _reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 220),
          child: body,
        ),
      ),
    );
  }
}

/// Shown when the animation cannot be loaded.
class _Fallback extends StatelessWidget {
  const _Fallback({required this.size, required this.onDark});

  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox.square(
      key: const ValueKey('learnlite-loader-fallback'),
      dimension: (size * 0.3).clamp(18, 40),
      child: CircularProgressIndicator(
        strokeWidth: size < 60 ? 2 : 3,
        strokeCap: StrokeCap.round,
        color: onDark ? AppColors.gold : AppColors.primary,
      ),
    ),
  );
}

/// Covers [child] with a soft scrim and the loader while [isLoading], and
/// blocks taps on it. The scrim and loader follow the loader's 150 ms rule,
/// so a fast operation shows nothing; taps are blocked from the start.
class LearnLiteLoadingOverlay extends StatelessWidget {
  const LearnLiteLoadingOverlay({
    required this.isLoading,
    required this.child,
    this.message,
    this.progress,
    super.key,
  });

  final bool isLoading;
  final Widget child;
  final String? message;
  final double? progress;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      child,
      if (isLoading)
        Positioned.fill(
          child: AbsorbPointer(
            child: _DelayedScrim(
              child: Center(
                child: LearnLiteLoader.fullScreen(
                  key: const ValueKey('learnlite-loading-overlay'),
                  message: message,
                  progress: progress,
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

class _DelayedScrim extends StatefulWidget {
  const _DelayedScrim({required this.child});

  final Widget child;

  @override
  State<_DelayedScrim> createState() => _DelayedScrimState();
}

class _DelayedScrimState extends State<_DelayedScrim> {
  late final Timer _reveal;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _reveal = Timer(const Duration(milliseconds: 150), () {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  void dispose() {
    _reveal.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: reduceMotionOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220),
    color: _visible ? const Color(0xD9FAF3E8) : const Color(0x00FAF3E8),
    child: widget.child,
  );
}
