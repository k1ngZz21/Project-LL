import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/app_colors.dart';

/// Separated angular glass corners for an existing panel, and the shared
/// "edges open, form swaps, edges close" transition used between Login and
/// Sign Up.
///
/// Nothing about the wrapped panel changes: [GlassEdgeFrame] only paints
/// four thin corner pieces on top of it, a few pixels in from each corner so
/// they read as separate shapes. A [GlassEdgeScope] above the screens holds
/// one animation from 0 (closed: corners hug the panel) to 1 (open: corners
/// have slid outward and their outlines are brighter). Each corner follows
/// its own slice of that animation, so they move one after another but
/// always finish together. With no scope (or reduced motion) the corners
/// simply rest closed; there is never a continuous animation.

/// Provides the open/close animation to the panels below it.
class GlassEdgeScope extends InheritedWidget {
  const GlassEdgeScope({
    required this.animation,
    required super.child,
    super.key,
  });

  /// 0 = closed, 1 = fully open.
  final Animation<double> animation;

  static Animation<double> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassEdgeScope>()?.animation ??
      kAlwaysDismissedAnimation;

  @override
  bool updateShouldNotify(GlassEdgeScope oldWidget) =>
      animation != oldWidget.animation;
}

/// Paints the separated glass corners around [child].
class GlassEdgeFrame extends StatelessWidget {
  const GlassEdgeFrame({
    required this.child,
    this.inset = 8,
    this.travel = 14,
    this.length = 34,
    super.key,
  });

  final Widget child;

  /// Gap between a closed corner and the panel corner.
  final double inset;

  /// How far each corner slides outward when fully open.
  final double travel;

  /// Length of each arm of a corner piece.
  final double length;

  // Staggered slices of the shared animation: top-left leads, bottom-right
  // follows, all reach "open" at the end.
  static const _slices = [
    Interval(0, 0.8, curve: Curves.easeInOutCubic),
    Interval(0.07, 0.87, curve: Curves.easeInOutCubic),
    Interval(0.13, 0.93, curve: Curves.easeInOutCubic),
    Interval(0.2, 1, curve: Curves.easeInOutCubic),
  ];

  @override
  Widget build(BuildContext context) {
    final animation = GlassEdgeScope.of(context);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: animation,
                builder: (context, _) => CustomPaint(
                  key: const ValueKey('glass-edge-corners'),
                  painter: _GlassCornersPainter(
                    progress: [
                      for (final slice in _slices)
                        slice.transform(animation.value),
                    ],
                    inset: inset,
                    travel: travel,
                    length: length,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Fades and slightly lifts the form inside a [GlassEdgeFrame] while the
/// edges are open, and blocks taps mid-transition.
class GlassEdgeContent extends StatelessWidget {
  const GlassEdgeContent({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animation = GlassEdgeScope.of(context);
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final t = Curves.easeInOut.transform(animation.value);
        return IgnorePointer(
          ignoring: t > 0,
          child: Opacity(
            opacity: 1 - t,
            child: Transform.translate(offset: Offset(0, 10 * t), child: child),
          ),
        );
      },
    );
  }
}

class _GlassCornersPainter extends CustomPainter {
  const _GlassCornersPainter({
    required this.progress,
    required this.inset,
    required this.travel,
    required this.length,
  });

  /// Open amount (0–1) of each corner: top-left, top-right, bottom-right,
  /// bottom-left.
  final List<double> progress;
  final double inset;
  final double travel;
  final double length;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final corners = [
      (Offset.zero, 0.0),
      (Offset(size.width, 0), math.pi / 2),
      (Offset(size.width, size.height), math.pi),
      (Offset(0, size.height), -math.pi / 2),
    ];
    for (var i = 0; i < 4; i++) {
      final (origin, angle) = corners[i];
      canvas.save();
      canvas.translate(origin.dx, origin.dy);
      canvas.rotate(angle);
      // In the rotated frame the corner always opens toward (-1, -1).
      final shift = inset - travel * progress[i];
      canvas.translate(shift, shift);
      _paintCorner(canvas, progress[i]);
      canvas.restore();
    }
  }

  /// One angular piece: two arms joined by a 45° chamfer, drawn as a faint
  /// glass fill, a gold outline and a lighter inner highlight.
  void _paintCorner(Canvas canvas, double open) {
    final arm = length;
    final cut = arm * 0.34;
    final outline = Path()
      ..moveTo(0, arm)
      ..lineTo(0, cut)
      ..lineTo(cut, 0)
      ..lineTo(arm, 0);
    final glass = Path()
      ..moveTo(0, arm * 0.7)
      ..lineTo(0, cut)
      ..lineTo(cut, 0)
      ..lineTo(arm * 0.7, 0)
      ..lineTo(cut * 0.9, cut * 0.9)
      ..close();

    final glow = 0.75 + 0.25 * open; // brighter while moving
    canvas.drawPath(
      glass,
      Paint()..color = AppColors.gold.withValues(alpha: 0.10 + 0.10 * open),
    );
    canvas.drawPath(
      outline,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..shader = LinearGradient(
          colors: [
            AppColors.goldDeep.withValues(alpha: glow),
            AppColors.gold.withValues(alpha: glow),
            AppColors.gold.withValues(alpha: 0),
          ],
          stops: const [0, 0.55, 1],
        ).createShader(Rect.fromLTWH(0, 0, arm, arm)),
    );
    // Inner highlight: the "edge of the glass".
    canvas.drawPath(
      Path()
        ..moveTo(3, arm * 0.55)
        ..lineTo(3, cut + 1.5)
        ..lineTo(cut + 1.5, 3)
        ..lineTo(arm * 0.55, 3),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..strokeCap = StrokeCap.round
        ..color = AppColors.white.withValues(alpha: 0.35 + 0.4 * open),
    );
  }

  @override
  bool shouldRepaint(_GlassCornersPainter old) =>
      old.inset != inset ||
      old.travel != travel ||
      old.length != length ||
      !_sameProgress(old.progress, progress);

  static bool _sameProgress(List<double> a, List<double> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
