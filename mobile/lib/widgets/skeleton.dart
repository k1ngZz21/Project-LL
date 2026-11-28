import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app_colors.dart';
import '../app/app_theme.dart';
import 'pressable.dart';

/// Placeholder layouts shown while content whose shape is known is loading.
///
/// [Skeleton] wraps a layout made of [SkeletonBlock]s and gives it one soft
/// shimmer (a single animation controller for the whole layout, not one per
/// block). Two rules keep it honest and cheap:
///
/// * **Nothing for fast work.** The placeholder stays invisible for [delay]
///   (150 ms by default) while still taking its space, so a quick local
///   SQLite read swaps straight to the content with no flash and no jump.
/// * **Reduced motion.** When the system asks for less motion the layout is
///   static: no shimmer and no fade.
class Skeleton extends StatefulWidget {
  const Skeleton({
    required this.child,
    this.delay = const Duration(milliseconds: 150),
    this.label = 'Loading',
    super.key,
  });

  final Widget child;
  final Duration delay;

  /// Announced to screen readers once the placeholder shows.
  final String label;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton>
    with SingleTickerProviderStateMixin {
  AnimationController? _shimmer;
  Timer? _reveal;
  late bool _visible = widget.delay <= Duration.zero;

  @override
  void initState() {
    super.initState();
    if (!_visible) {
      _reveal = Timer(widget.delay, () {
        if (mounted) setState(() => _visible = true);
      });
    }
  }

  @override
  void dispose() {
    _reveal?.cancel();
    _shimmer?.dispose();
    super.dispose();
  }

  AnimationController? _controllerFor(bool reduceMotion) {
    if (reduceMotion || !_visible) {
      _shimmer?.stop();
      return null;
    }
    final controller = _shimmer ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
    if (!controller.isAnimating) controller.repeat();
    return controller;
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = reduceMotionOf(context);
    final controller = _controllerFor(reduceMotion);
    Widget body = widget.child;
    if (controller != null) {
      body = AnimatedBuilder(
        animation: controller,
        child: body,
        builder: (context, child) => ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) => LinearGradient(
            colors: const [
              AppColors.creamSecondary,
              AppColors.cream,
              AppColors.creamSecondary,
            ],
            stops: const [0.35, 0.5, 0.65],
            begin: const Alignment(-1, -0.3),
            end: const Alignment(1, 0.3),
            transform: _SlideGradient(controller.value),
          ).createShader(bounds),
          child: child,
        ),
      );
    }
    return Semantics(
      label: _visible ? widget.label : null,
      liveRegion: _visible,
      child: ExcludeSemantics(
        child: AnimatedOpacity(
          opacity: _visible ? 1 : 0,
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 220),
          child: body,
        ),
      ),
    );
  }
}

class _SlideGradient extends GradientTransform {
  const _SlideGradient(this.percent);

  final double percent;

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * (percent * 2 - 1), 0, 0);
}

/// One grey shape inside a [Skeleton].
class SkeletonBlock extends StatelessWidget {
  const SkeletonBlock({
    this.width,
    this.height = 12,
    this.radius = 8,
    this.circle = false,
    super.key,
  });

  final double? width;
  final double height;
  final double radius;
  final bool circle;

  @override
  Widget build(BuildContext context) => Container(
    width: circle ? height : width,
    height: height,
    decoration: BoxDecoration(
      color: AppColors.creamSecondary,
      shape: circle ? BoxShape.circle : BoxShape.rectangle,
      borderRadius: circle ? null : BorderRadius.circular(radius),
    ),
  );
}

/// A line of text-sized placeholder, [fraction] of the available width.
class SkeletonLine extends StatelessWidget {
  const SkeletonLine({this.fraction = 1, this.height = 12, super.key});

  final double fraction;
  final double height;

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    alignment: AlignmentDirectional.centerStart,
    widthFactor: fraction,
    child: SkeletonBlock(height: height),
  );
}

/// A card-shaped placeholder of a fixed [height]: an optional leading
/// circle, a title line and as many text lines as fit.
class SkeletonCard extends StatelessWidget {
  const SkeletonCard({
    this.height = 120,
    this.leading = false,
    this.maxLines = 3,
    super.key,
  });

  final double height;
  final bool leading;
  final int maxLines;

  static const _padding = 16.0;
  static const _title = 16.0;
  static const _line = 22.0;

  @override
  Widget build(BuildContext context) {
    final room = height - _padding * 2 - _title;
    final lines = (room / _line).floor().clamp(0, maxLines);
    const fractions = [0.92, 0.78, 0.6, 0.85];
    return Container(
      height: height,
      padding: const EdgeInsets.all(_padding),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.borderSoft),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (leading) ...[
            const SkeletonBlock(height: 40, circle: true),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SkeletonLine(fraction: 0.55, height: _title),
                for (var i = 0; i < lines; i++) ...[
                  const SizedBox(height: 10),
                  SkeletonLine(fraction: fractions[i % fractions.length]),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A list of card placeholders, for vocabulary, dictionary and lesson lists.
class SkeletonList extends StatelessWidget {
  const SkeletonList({
    this.count = 4,
    this.itemHeight = 112,
    this.leading = false,
    this.label = 'Loading',
    super.key,
  });

  final int count;
  final double itemHeight;
  final bool leading;
  final String label;

  @override
  Widget build(BuildContext context) => Skeleton(
    label: label,
    child: Column(
      children: [
        for (var i = 0; i < count; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SkeletonCard(height: itemHeight, leading: leading),
          ),
      ],
    ),
  );
}

/// A grid of tile placeholders, for the Classroom desks.
class SkeletonGrid extends StatelessWidget {
  const SkeletonGrid({
    this.count = 6,
    this.tileHeight = 112,
    this.label = 'Loading',
    super.key,
  });

  final int count;
  final double tileHeight;
  final String label;

  @override
  Widget build(BuildContext context) => Skeleton(
    label: label,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 640 ? 3 : 2;
        const gap = 12.0;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (var i = 0; i < count; i++)
              SizedBox(
                width: width,
                child: SkeletonCard(height: tileHeight, maxLines: 1),
              ),
          ],
        );
      },
    ),
  );
}
