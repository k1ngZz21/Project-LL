import 'package:flutter/material.dart';

import '../app/app_colors.dart';
import 'pressable.dart' show reduceMotionOf;

/// Presentation-only motion for the Login, Sign Up and password reset
/// screens. Nothing here touches authentication: every widget only changes
/// how its child is painted, never when or whether it can be used.
///
/// One [AuthEntrance] per screen owns a single controller that runs once
/// (about a second) when the screen first appears. Each [AuthReveal] below
/// it fades and lifts in during its own slice of that run, which gives the
/// staggered entrance without one controller per field. When the run ends
/// nothing animates again. With reduced motion the screen appears as-is.
class AuthEntrance extends StatefulWidget {
  const AuthEntrance({
    required this.child,
    this.duration = const Duration(milliseconds: 1000),
    super.key,
  });

  final Widget child;
  final Duration duration;

  @override
  State<AuthEntrance> createState() => _AuthEntranceState();
}

class _AuthEntranceState extends State<AuthEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // MediaQuery is not readable in initState, so start on the first
    // dependency pass, once.
    if (_started) return;
    _started = true;
    if (reduceMotionOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _AuthEntranceScope(animation: _controller, child: widget.child);
}

class _AuthEntranceScope extends InheritedWidget {
  const _AuthEntranceScope({required this.animation, required super.child});

  final Animation<double> animation;

  @override
  bool updateShouldNotify(_AuthEntranceScope oldWidget) =>
      animation != oldWidget.animation;
}

/// The entrance animation of the nearest [AuthEntrance], or a completed
/// animation when there is none (the child then simply shows).
Animation<double> authEntranceOf(BuildContext context) =>
    context
        .dependOnInheritedWidgetOfExactType<_AuthEntranceScope>()
        ?.animation ??
    kAlwaysCompleteAnimation;

/// Fades [child] in and moves it [offset] pixels into place during its
/// slice of the screen's entrance. [index] orders the items: each step
/// starts a little later. A positive [offset] rises from below; a negative
/// one settles from above (used for the logo). [scaleFrom] below 1 also
/// grows the child slightly, for the main button.
class AuthReveal extends StatelessWidget {
  const AuthReveal({
    required this.index,
    required this.child,
    this.offset = 14,
    this.scaleFrom = 1,
    super.key,
  });

  final int index;
  final Widget child;
  final double offset;
  final double scaleFrom;

  static const _step = 0.055;
  static const _span = 0.38;

  @override
  Widget build(BuildContext context) {
    // The widget structure never changes (even once the entrance is over
    // or with reduced motion), so rebuilding never resets a field's state.
    final entrance = reduceMotionOf(context)
        ? kAlwaysCompleteAnimation
        : authEntranceOf(context);
    final start = (index * _step).clamp(0.0, 1 - _span);
    // `drive` adds no listeners of its own, so building it here leaks
    // nothing; it listens to the entrance only while this item is built.
    final progress = entrance.drive(
      CurveTween(
        curve: Interval(start, start + _span, curve: Curves.easeOutCubic),
      ),
    );
    Widget result = AnimatedBuilder(
      animation: progress,
      child: child,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, offset * (1 - progress.value)),
        child: child,
      ),
    );
    if (scaleFrom != 1) {
      result = ScaleTransition(
        scale: progress.drive(Tween(begin: scaleFrom, end: 1)),
        child: result,
      );
    }
    return FadeTransition(opacity: progress, child: result);
  }
}

/// The cream sheet under the dark header, with a curved top edge so the
/// header reads as one large curved shape. The curve deepens slightly as
/// the screen enters, then holds still. A thin gold line traces it.
class CurvedSheet extends StatelessWidget {
  const CurvedSheet({
    required this.child,
    this.depth = 26,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  final Widget child;

  /// How far the middle of the top edge dips below its sides.
  final double depth;

  /// Padding inside the sheet; [depth] is added on top so content stays
  /// below the curve.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final entrance = authEntranceOf(context);
    final settle = entrance.drive(
      CurveTween(curve: const Interval(0, 0.6, curve: Curves.easeOutCubic)),
    );
    final content = Padding(
      padding: padding.copyWith(top: padding.top + depth),
      child: child,
    );
    return AnimatedBuilder(
      animation: settle,
      child: content,
      builder: (context, content) => DecoratedBox(
        decoration: ShapeDecoration(
          color: AppColors.cream,
          // From 45% of the depth to the full depth: a subtle settle.
          shape: CurvedTopBorder(depth: depth * (0.45 + 0.55 * settle.value)),
        ),
        child: content,
      ),
    );
  }
}

/// A rectangle whose top edge bows downward in the middle.
class CurvedTopBorder extends ShapeBorder {
  const CurvedTopBorder({required this.depth});

  final double depth;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  Path _path(Rect rect) {
    // A quadratic curve reaches half-way to its control point, so the
    // control point sits at twice the depth.
    return Path()
      ..moveTo(rect.left, rect.top)
      ..quadraticBezierTo(
        rect.center.dx,
        rect.top + depth * 2,
        rect.right,
        rect.top,
      )
      ..lineTo(rect.right, rect.bottom)
      ..lineTo(rect.left, rect.bottom)
      ..close();
  }

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    final curve = Path()
      ..moveTo(rect.left, rect.top)
      ..quadraticBezierTo(
        rect.center.dx,
        rect.top + depth * 2,
        rect.right,
        rect.top,
      );
    canvas.drawPath(
      curve,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = AppColors.gold.withValues(alpha: 0.8),
    );
  }

  @override
  ShapeBorder scale(double t) => CurvedTopBorder(depth: depth * t);

  @override
  bool operator ==(Object other) =>
      other is CurvedTopBorder && other.depth == depth;

  @override
  int get hashCode => depth.hashCode;
}

/// A soft warm background that fades in while the wrapped text field has
/// focus. Only the auth screens use it; other fields keep the theme fill.
/// The field keeps its own focus node, keys and semantics: this adds a
/// non-focusable [Focus] above it only to hear focus changes.
class AuthFieldFocus extends StatefulWidget {
  const AuthFieldFocus({required this.child, super.key});

  final Widget child;

  @override
  State<AuthFieldFocus> createState() => _AuthFieldFocusState();
}

class _AuthFieldFocusState extends State<AuthFieldFocus> {
  bool _focused = false;

  static const _focusedFill = Color(0xFFFFF7F2);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unfocused = theme.inputDecorationTheme.fillColor ?? AppColors.white;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (value) {
        if (value != _focused) setState(() => _focused = value);
      },
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: _focused ? _focusedFill : unfocused),
        duration: reduceMotionOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        child: widget.child,
        builder: (context, fill, child) => Theme(
          data: theme.copyWith(
            inputDecorationTheme: theme.inputDecorationTheme.copyWith(
              fillColor: fill,
            ),
          ),
          child: child!,
        ),
      ),
    );
  }
}

/// Cross-fades the show/hide password icon instead of swapping it.
class PasswordVisibilityIcon extends StatelessWidget {
  const PasswordVisibilityIcon({required this.obscured, super.key});

  final bool obscured;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: reduceMotionOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180),
    transitionBuilder: (child, animation) => FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        scale: animation.drive(Tween(begin: 0.8, end: 1)),
        child: child,
      ),
    ),
    child: Icon(
      obscured ? Icons.visibility_outlined : Icons.visibility_off_outlined,
      key: ValueKey(obscured),
    ),
  );
}

/// Grows or shrinks smoothly when a message appears or goes, and fades a
/// new message in. A removed message leaves at once (no lingering text).
class AuthMessageSlot extends StatelessWidget {
  const AuthMessageSlot({required this.child, super.key});

  /// The message, or null for none. Give it a key that changes with the
  /// text so a new message fades in again.
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = reduceMotionOf(context);
    final message = child;
    return AnimatedSize(
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child: message == null
          ? const SizedBox(width: double.infinity)
          : TweenAnimationBuilder<double>(
              key: message.key,
              tween: Tween(begin: 0, end: 1),
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: message,
              builder: (context, value, child) => Opacity(
                opacity: value,
                child: Transform.translate(
                  offset: Offset(0, -6 * (1 - value)),
                  child: child,
                ),
              ),
            ),
    );
  }
}

/// Opens a dialog with a short fade and scale instead of the plain fade.
/// Behaves like [showDialog] otherwise: tap outside or Back closes it.
Future<T?> showAuthDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  final reduceMotion = reduceMotionOf(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black54,
    transitionDuration: reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 240),
    pageBuilder: (context, _, _) => SafeArea(child: Builder(builder: builder)),
    transitionBuilder: (context, animation, _, child) {
      final curved = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: curved.drive(Tween(begin: 0.94, end: 1)),
          child: child,
        ),
      );
    },
  );
}
