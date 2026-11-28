// Glassy UI (Classy Glass V5): glassmorphism kit for the LearnLite admin
// panel, in LearnLite's Subanen red, gold, black and cream palette.
// Pure Flutter (BackdropFilter), no third-party dependencies.
//
// V5 rules: every control is reachable by keyboard and shows a gold focus
// ring; motion is skipped when the system asks for reduced motion; blur is
// kept moderate so text on glass stays readable and cheap to draw.

import 'dart:ui';

import 'package:flutter/material.dart';

/// Design tokens. Hues match mobile/lib/app/app_colors.dart in LearnLite.
class GlassTokens {
  GlassTokens._();

  static const double blur = 18;
  static const double radius = 20;
  static const double radiusSm = 12;
  static const double borderWidth = 1.2;

  // Spacing scale (4-pt grid).
  static const double space1 = 4;
  static const double space2 = 8;
  static const double space3 = 12;
  static const double space4 = 16;
  static const double space5 = 20;
  static const double space6 = 24;
  static const double space8 = 32;

  /// Focus ring around keyboard-focused controls.
  static const double focusRingWidth = 2;

  /// LearnLite gold: highlights, focus, selected states.
  static const Color accent = Color(0xFFF5C518);

  /// LearnLite red: primary actions.
  static const Color accent2 = Color(0xFFC8202A);
  static const Color redDark = Color(0xFFA3171F);
  static const Color success = Color(0xFF5BC27F);
  static const Color warning = Color(0xFFF5C518);
  static const Color danger = Color(0xFFFF6B6B);

  static const Color text = Color(0xFFFAF3E8);
  static const Color textMuted = Color(0xB3F3E9D8);

  /// Opaque surface for menus and dropdowns.
  static const Color surface = Color(0xFF241D19);

  /// Primary button / brand tile fill (red).
  static const LinearGradient accentGradient = LinearGradient(
    colors: [accent2, redDark],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Gold-to-red, for charts and progress.
  static const LinearGradient warmGradient = LinearGradient(
    colors: [accent, Color(0xFFE07A1F), accent2],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );
}

/// Motion helpers that respect the system "reduce motion" setting.
class GlassMotion {
  GlassMotion._();

  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [ms] normally, zero when the user asked for reduced motion.
  static Duration of(BuildContext context, int ms) =>
      reduced(context) ? Duration.zero : Duration(milliseconds: ms);
}

/// Gold focus ring drawn outside a control while it has keyboard focus.
BoxDecoration? glassFocusRing(bool focused, double radius) => focused
    ? BoxDecoration(
        borderRadius: BorderRadius.circular(radius + 3),
        border: Border.all(color: GlassTokens.accent, width: GlassTokens.focusRingWidth),
      )
    : null;

ThemeData glassyTheme() {
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: ColorScheme.fromSeed(
      seedColor: GlassTokens.accent2,
      brightness: Brightness.dark,
      primary: GlassTokens.accent,
      secondary: GlassTokens.accent2,
    ),
    scaffoldBackgroundColor: Colors.transparent,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(
      bodyColor: GlassTokens.text,
      displayColor: GlassTokens.text,
    ),
    iconTheme: const IconThemeData(color: GlassTokens.text),
    focusColor: GlassTokens.accent.withValues(alpha: 0.22),
    hoverColor: Colors.white.withValues(alpha: 0.06),
    dividerColor: Colors.white.withValues(alpha: 0.12),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(Colors.white.withValues(alpha: 0.22)),
      radius: const Radius.circular(8),
      thickness: const WidgetStatePropertyAll(6),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: GlassTokens.surface,
      textStyle: const TextStyle(color: GlassTokens.text),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: GlassTokens.accent),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: GlassTokens.accent,
      selectionColor: GlassTokens.accent.withValues(alpha: 0.35),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(8),
      ),
    ),
  );
}

/// Warm dark background with soft red and gold glows behind the glass.
class GlassBackground extends StatelessWidget {
  const GlassBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFF111111), Color(0xFF1E1A17), Color(0xFF2A1012)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
          ),
        ),
        const _Orb(top: -140, left: -100, size: 420, color: Color(0xFFC8202A)),
        const _Orb(bottom: -160, right: -80, size: 460, color: Color(0xFFA3171F)),
        const _Orb(top: 200, right: 160, size: 280, color: Color(0xFFF5C518), strength: 0.22),
        Positioned.fill(child: child),
      ],
    );
  }
}

/// Thin woven band in LearnLite's red, gold, black and cream, echoing the
/// Subanen textile pattern used in the LearnLite app.
class WovenBand extends StatelessWidget {
  const WovenBand({super.key, this.height = 6});

  final double height;

  static const _pattern = [
    Color(0xFFC8202A),
    Color(0xFFF5C518),
    Color(0xFF111111),
    Color(0xFFFAF3E8),
    Color(0xFF111111),
    Color(0xFFF5C518),
  ];

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: const CustomPaint(painter: _WovenPainter(_pattern)),
      ),
    );
  }
}

class _WovenPainter extends CustomPainter {
  const _WovenPainter(this.pattern);

  final List<Color> pattern;

  @override
  void paint(Canvas canvas, Size size) {
    const seg = 10.0;
    final paint = Paint();
    for (var i = 0; i * seg < size.width; i++) {
      paint.color = pattern[i % pattern.length];
      canvas.drawRect(Rect.fromLTWH(i * seg, 0, seg, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_WovenPainter oldDelegate) => oldDelegate.pattern != pattern;
}

/// LearnLite brand tile: red square with gold rim and "LL" monogram.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: GlassTokens.accentGradient,
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(color: GlassTokens.accent, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: GlassTokens.accent2.withValues(alpha: 0.45),
            blurRadius: size * 0.5,
            offset: Offset(0, size * 0.12),
          ),
        ],
      ),
      child: Text(
        'LL',
        style: TextStyle(
          color: GlassTokens.accent,
          fontWeight: FontWeight.w800,
          fontSize: size * 0.4,
          letterSpacing: -0.5,
        ),
      ),
    );
  }
}

class _Orb extends StatelessWidget {
  const _Orb({
    this.top,
    this.left,
    this.right,
    this.bottom,
    required this.size,
    required this.color,
    this.strength = 0.45,
  });

  final double? top, left, right, bottom;
  final double size;
  final Color color;
  final double strength;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: top,
      left: left,
      right: right,
      bottom: bottom,
      child: IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [color.withValues(alpha: strength), color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    );
  }
}

/// Core frosted-glass surface.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.radius = GlassTokens.radius,
    this.blur = GlassTokens.blur,
    this.opacity = 0.10,
    this.width,
    this.height,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final double blur;
  final double opacity;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final br = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: br,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: Container(
          width: width,
          height: height,
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: br,
            gradient: LinearGradient(
              colors: [
                Colors.white.withValues(alpha: opacity + 0.06),
                Colors.white.withValues(alpha: opacity * 0.4),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.18),
              width: GlassTokens.borderWidth,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 30,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

enum GlassButtonVariant { primary, ghost, danger }

class GlassButton extends StatefulWidget {
  const GlassButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.variant = GlassButtonVariant.primary,
    this.expand = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final GlassButtonVariant variant;
  final bool expand;

  @override
  State<GlassButton> createState() => _GlassButtonState();
}

class _GlassButtonState extends State<GlassButton> {
  bool _hover = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final reduced = GlassMotion.reduced(context);
    final Gradient? gradient = switch (widget.variant) {
      GlassButtonVariant.primary => GlassTokens.accentGradient,
      GlassButtonVariant.danger => const LinearGradient(
          colors: [Color(0xFFE5484D), Color(0xFF8E1218)],
        ),
      GlassButtonVariant.ghost => null,
    };

    final content = Row(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.icon != null) ...[
          Icon(widget.icon, size: 18, color: Colors.white),
          const SizedBox(width: 8),
        ],
        // Flexible: a long label wraps on a narrow screen instead of overflowing.
        Flexible(
          child: Text(
            widget.label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ],
    );

    final lit = (_hover || _focused) && enabled;
    final duration = reduced ? Duration.zero : const Duration(milliseconds: 150);
    // InkWell (not GestureDetector) so Tab focuses the button and
    // Enter/Space press it.
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      excludeSemantics: true,
      child: AnimatedOpacity(
        duration: duration,
        opacity: enabled ? 1 : 0.5,
        child: AnimatedScale(
          duration: duration,
          scale: lit && !reduced ? 1.03 : 1,
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: glassFocusRing(_focused, GlassTokens.radiusSm),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: widget.onPressed,
                onHover: (v) => setState(() => _hover = v),
                onFocusChange: (v) => setState(() => _focused = v),
                mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.forbidden,
                borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
                focusColor: Colors.transparent,
                hoverColor: Colors.transparent,
                child: Ink(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  decoration: BoxDecoration(
                    gradient: gradient,
                    color: gradient == null
                        ? Colors.white.withValues(alpha: lit ? 0.16 : 0.08)
                        : null,
                    borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                    boxShadow: gradient == null
                        ? null
                        : [
                            BoxShadow(
                              color: GlassTokens.accent2.withValues(alpha: lit ? 0.55 : 0.32),
                              blurRadius: lit ? 24 : 14,
                              offset: const Offset(0, 6),
                            ),
                          ],
                  ),
                  child: content,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class GlassTextField extends StatefulWidget {
  const GlassTextField({
    super.key,
    this.controller,
    this.hint,
    this.label,
    this.icon,
    this.obscure = false,
    this.onChanged,
    this.validator,
    this.keyboardType,
    this.onSubmitted,
    this.maxLines = 1,
    this.enabled = true,
    this.autofillHints,
    this.textInputAction,
    this.focusNode,
    this.autofocus = false,
  });

  final TextEditingController? controller;
  final String? hint;
  final String? label;
  final IconData? icon;

  /// Hides the text and shows a show/hide toggle (for passwords).
  final bool obscure;
  final ValueChanged<String>? onChanged;
  final FormFieldValidator<String>? validator;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onSubmitted;
  final int maxLines;
  final bool enabled;
  final Iterable<String>? autofillHints;
  final TextInputAction? textInputAction;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  State<GlassTextField> createState() => _GlassTextFieldState();
}

class _GlassTextFieldState extends State<GlassTextField> {
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    OutlineInputBorder border(Color c, [double width = 1.2]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
          borderSide: BorderSide(color: c, width: width),
        );
    final hidden = w.obscure && !_revealed;
    return TextFormField(
      controller: w.controller,
      focusNode: w.focusNode,
      autofocus: w.autofocus,
      obscureText: hidden,
      enableSuggestions: !w.obscure,
      autocorrect: !w.obscure,
      onChanged: w.onChanged,
      validator: w.validator,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      keyboardType: w.maxLines > 1 ? TextInputType.multiline : w.keyboardType,
      textInputAction: w.textInputAction,
      onFieldSubmitted: w.onSubmitted,
      maxLines: w.obscure ? 1 : w.maxLines,
      // minLines may not exceed maxLines (a 2-line field would crash).
      minLines: w.maxLines > 1 ? (w.maxLines < 3 ? w.maxLines : 3) : 1,
      enabled: w.enabled,
      autofillHints: w.autofillHints,
      style: const TextStyle(color: GlassTokens.text),
      cursorColor: GlassTokens.accent,
      decoration: InputDecoration(
        hintText: w.hint,
        labelText: w.label,
        alignLabelWithHint: w.maxLines > 1,
        labelStyle: const TextStyle(color: GlassTokens.textMuted),
        floatingLabelStyle: const TextStyle(color: GlassTokens.accent),
        hintStyle: const TextStyle(color: GlassTokens.textMuted),
        errorStyle: const TextStyle(color: GlassTokens.danger),
        prefixIcon: w.icon == null ? null : Icon(w.icon, color: GlassTokens.textMuted, size: 20),
        suffixIcon: w.obscure
            ? IconButton(
                tooltip: _revealed ? 'Hide password' : 'Show password',
                icon: Icon(
                  _revealed ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                  color: GlassTokens.textMuted,
                  size: 20,
                ),
                onPressed: () => setState(() => _revealed = !_revealed),
              )
            : null,
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.06),
        enabledBorder: border(Colors.white.withValues(alpha: 0.18)),
        disabledBorder: border(Colors.white.withValues(alpha: 0.08)),
        focusedBorder: border(GlassTokens.accent, 1.8),
        errorBorder: border(GlassTokens.danger),
        focusedErrorBorder: border(GlassTokens.danger, 1.8),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
    );
  }
}

class GlassBadge extends StatelessWidget {
  const GlassBadge({super.key, required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class GlassIconButton extends StatefulWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.color,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final Color? color;

  @override
  State<GlassIconButton> createState() => _GlassIconButtonState();
}

class _GlassIconButtonState extends State<GlassIconButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final focused = _focused && enabled;
    return Tooltip(
      message: widget.tooltip ?? '',
      child: Semantics(
        button: true,
        enabled: enabled,
        label: widget.tooltip,
        child: Material(
          color: Colors.white.withValues(alpha: focused ? 0.14 : 0.06),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: focused ? GlassTokens.accent : Colors.white.withValues(alpha: 0.14),
              width: focused ? GlassTokens.focusRingWidth : 1,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: widget.onPressed,
            onFocusChange: (v) => setState(() => _focused = v),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                widget.icon,
                size: 18,
                color: enabled
                    ? (widget.color ?? GlassTokens.text)
                    : GlassTokens.textMuted.withValues(alpha: 0.4),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact menu button for choosing one option, such as a sort order.
class GlassSelectMenu<T> extends StatelessWidget {
  const GlassSelectMenu({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.icon = Icons.sort_rounded,
    this.tooltip = 'Sort',
  });

  final T value;

  /// Value and label of each option, in display order.
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  final IconData icon;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final current = options.firstWhere((o) => o.$1 == value, orElse: () => options.first).$2;
    return PopupMenuButton<T>(
      tooltip: tooltip,
      initialValue: value,
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (final (v, label) in options)
          PopupMenuItem<T>(
            value: v,
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: v == value
                      ? const Icon(Icons.check_rounded, size: 18, color: GlassTokens.accent)
                      : null,
                ),
                const SizedBox(width: 6),
                Text(label),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: Colors.white.withValues(alpha: 0.05),
          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: GlassTokens.textMuted),
            const SizedBox(width: 8),
            Text(current, style: const TextStyle(fontSize: 13)),
            const SizedBox(width: 4),
            const Icon(Icons.expand_more_rounded, size: 18, color: GlassTokens.textMuted),
          ],
        ),
      ),
    );
  }
}

/// Glass-styled modal dialog.
Future<T?> showGlassDialog<T>({
  required BuildContext context,
  required String title,
  required Widget content,
  List<Widget> actions = const [],
  double maxWidth = 460,
  bool dismissible = true,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: dismissible,
    barrierLabel: title,
    barrierColor: Colors.black.withValues(alpha: 0.5),
    transitionDuration: GlassMotion.of(context, 220),
    pageBuilder: (ctx, _, _) => Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Material(
            type: MaterialType.transparency,
            child: GlassPanel(
              opacity: 0.14,
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    title,
                    style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 16),
                  Flexible(child: SingleChildScrollView(child: content)),
                  if (actions.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 10,
                      runSpacing: 10,
                      children: actions,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (ctx, anim, _, child) => FadeTransition(
      opacity: anim,
      child: ScaleTransition(
        scale: Tween(begin: 0.95, end: 1.0).animate(
          CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
    ),
  );
}

void showGlassToast(
  BuildContext context,
  String message, {
  Color? color,
  IconData? icon,
  Duration duration = const Duration(seconds: 4),
}) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      duration: duration,
      behavior: SnackBarBehavior.floating,
      // Centered and narrow on wide screens, so it never covers the sidebar
      // (its Sign out button sits at the bottom left).
      width: MediaQuery.sizeOf(context).width >= 900 ? 440 : null,
      backgroundColor: Colors.transparent,
      elevation: 0,
      content: GlassPanel(
        opacity: 0.18,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        radius: GlassTokens.radiusSm,
        child: Row(
          children: [
            Icon(
              icon ?? (color == GlassTokens.danger ? Icons.error_rounded : Icons.check_circle),
              color: color ?? GlassTokens.success,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(message, style: const TextStyle(color: GlassTokens.text)),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Shows [message] as an error toast.
void showGlassError(BuildContext context, Object error) =>
    showGlassToast(context, '$error', color: GlassTokens.danger);

/// Centered icon + text block for empty, error and setup states.
class GlassMessage extends StatelessWidget {
  const GlassMessage({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.color = GlassTokens.textMuted,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Color color;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color.withValues(alpha: 0.14),
                  border: Border.all(color: color.withValues(alpha: 0.35)),
                ),
                child: Icon(icon, color: color, size: 28),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              if (message != null) ...[
                const SizedBox(height: 6),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: GlassTokens.textMuted, height: 1.4),
                ),
              ],
              if (action != null) ...[const SizedBox(height: 16), action!],
            ],
          ),
        ),
      ),
    );
  }
}

/// Section title used inside panels.
class GlassSectionTitle extends StatelessWidget {
  const GlassSectionTitle(this.title, {super.key, this.subtitle, this.trailing});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(subtitle!, style: const TextStyle(color: GlassTokens.textMuted, fontSize: 13)),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// Glass-styled switch with the LearnLite gold track.
class GlassSwitch extends StatelessWidget {
  const GlassSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Switch(
      value: value,
      onChanged: onChanged,
      activeThumbColor: GlassTokens.surface,
      activeTrackColor: GlassTokens.accent,
      inactiveThumbColor: GlassTokens.textMuted,
      inactiveTrackColor: Colors.white.withValues(alpha: 0.08),
      trackOutlineColor: WidgetStatePropertyAll(Colors.white.withValues(alpha: 0.2)),
    );
  }
}

/// Selectable pill used for filters.
class GlassChip extends StatelessWidget {
  const GlassChip({super.key, required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: AnimatedContainer(
          duration: GlassMotion.of(context, 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: selected
                ? GlassTokens.accent.withValues(alpha: 0.18)
                : Colors.white.withValues(alpha: 0.05),
            border: Border.all(
              color: selected ? GlassTokens.accent : Colors.white.withValues(alpha: 0.16),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              color: selected ? GlassTokens.accent : GlassTokens.text,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// Asks the user to confirm a destructive action. Returns true on confirm.
Future<bool> confirmGlass(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  IconData icon = Icons.delete_outline,
}) async {
  final ok = await showGlassDialog<bool>(
    context: context,
    title: title,
    content: Text(message, style: const TextStyle(color: GlassTokens.textMuted, height: 1.4)),
    actions: [
      Builder(
        builder: (ctx) => GlassButton(
          label: 'Cancel',
          variant: GlassButtonVariant.ghost,
          onPressed: () => Navigator.of(ctx).pop(false),
        ),
      ),
      Builder(
        builder: (ctx) => GlassButton(
          label: confirmLabel,
          icon: icon,
          variant: GlassButtonVariant.danger,
          onPressed: () => Navigator.of(ctx).pop(true),
        ),
      ),
    ],
  );
  return ok == true;
}
