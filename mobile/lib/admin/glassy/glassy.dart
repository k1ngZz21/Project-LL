// LearnLite admin UI kit: frosted glass in the Subanen palette.
//
// The work area is cream with three soft washes of LearnLite red and gold
// behind the content; panels are translucent white with a backdrop blur and
// a light edge, so the washes show through as a warm tint. The sidebar is
// dark glass (the black of the learner app's top bar, slightly see-through)
// with the woven border. Colours come only from AppColors.
//
// Rules: every control is reachable by keyboard and shows a focus ring;
// motion is skipped when the system asks for reduced motion; with the
// system's high-contrast setting every glass surface turns opaque. Blur is
// shared through one BackdropGroup (GlassBackground), never nested and
// never per list row, so pages stay cheap to draw.

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../../widgets/decorative_border.dart';
import '../../widgets/learnlite_brand_mark.dart';
import '../learnlite/learnlite_api.dart' show plainErrorText;

/// Design tokens, all taken from `AppColors` (no admin-only hues).
class GlassTokens {
  GlassTokens._();

  /// Backdrop blur of glass panels (sigma, logical pixels).
  static const double blur = 18;
  static const double radius = AppRadius.md;
  static const double radiusSm = AppRadius.sm;
  static const double borderWidth = 1;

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

  /// Gold for highlights, selected states and focus, in the deep tone that
  /// is readable as text on light surfaces.
  static const Color accent = AppColors.goldDeep;

  /// LearnLite red: primary actions.
  static const Color accent2 = AppColors.primary;
  static const Color redDark = AppColors.redDark;
  static const Color success = AppColors.success;
  static const Color warning = AppColors.goldDeep;
  static const Color danger = AppColors.danger;

  static const Color text = AppColors.ink;
  static const Color textMuted = AppColors.inkSoft;

  /// Near-opaque surface for menus and dropdowns, which draw over content
  /// and cannot blur it.
  static const Color surface = Color(0xF7FFFFFF);

  /// Page background: the learner app's cream, under the colour washes.
  static const Color ink = AppColors.cream;

  /// Glass panel: translucent white over the blurred background.
  static const Color panel = Color(0x9EFFFFFF);

  /// Raised glass: dialogs and toasts, which sit over busy content.
  static const Color panelRaised = Color(0xDBFFFFFF);

  /// Fill of controls on glass (fields, menus buttons, chips).
  static const Color control = Color(0xB8FFFFFF);

  /// The light edge of glass panels.
  static const Color glassEdge = Color(0xC7FFFFFF);

  /// Quiet dividers and control outlines.
  static const Color hairline = AppColors.border;

  /// Gold hairline for accents (active filters, section rules).
  static const Color goldHairline = Color(0x99F5C518);

  /// Overlay colour for subtle fills and hovers on light surfaces.
  static const Color overlay = AppColors.ink;

  // On the black sidebar.
  static const Color onDark = AppColors.cream;
  static const Color onDarkMuted = Color(0xB8FAF3E8);
  static const Color goldOnDark = AppColors.gold;

  /// Dark glass: the sidebar and the sign-in brand panel.
  static const Color sidebar = Color(0xE6111111);

  /// Small uppercase labels above titles and numbers ("overlines").
  static const TextStyle overline = TextStyle(
    color: accent,
    fontSize: 12,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.4,
  );

  /// Kept for API compatibility: a solid red fill (no gradient).
  static const LinearGradient accentGradient = LinearGradient(
    colors: [accent2, accent2],
  );

  /// Kept for API compatibility: a solid gold fill for bars and charts.
  static const LinearGradient warmGradient = LinearGradient(
    colors: [AppColors.gold, AppColors.gold],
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

/// Focus ring drawn outside a control while it has keyboard focus.
BoxDecoration? glassFocusRing(bool focused, double radius) => focused
    ? BoxDecoration(
        borderRadius: BorderRadius.circular(radius + 3),
        border: Border.all(color: AppColors.primary, width: GlassTokens.focusRingWidth),
      )
    : null;

/// The learner app's theme (Noto Sans, the same type scale and controls),
/// with a transparent scaffold so [GlassBackground] shows through.
ThemeData glassyTheme() {
  final base = AppTheme.light;
  return base.copyWith(
    scaffoldBackgroundColor: Colors.transparent,
    focusColor: AppColors.primary.withValues(alpha: 0.12),
    hoverColor: AppColors.ink.withValues(alpha: 0.04),
    dividerColor: AppColors.borderSoft,
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(AppColors.ink.withValues(alpha: 0.22)),
      radius: const Radius.circular(8),
      thickness: const WidgetStatePropertyAll(6),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: GlassTokens.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
        side: const BorderSide(color: GlassTokens.hairline),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: AppColors.primary,
      selectionColor: AppColors.gold.withValues(alpha: 0.4),
    ),
  );
}

/// True when glass should be drawn opaque: the system asks for high
/// contrast, so text never sits on a see-through surface.
bool glassOpaque(BuildContext context) => MediaQuery.maybeHighContrastOf(context) ?? false;

/// The work area: cream with soft washes of red and gold for the glass to
/// frost. The washes are static and painted once. Also the [BackdropGroup]
/// that lets every glass panel on the page share one backdrop.
class GlassBackground extends StatelessWidget {
  const GlassBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return BackdropGroup(
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          const Positioned.fill(
            child: RepaintBoundary(child: CustomPaint(painter: _WashPainter())),
          ),
          child,
        ],
      ),
    );
  }
}

class _WashPainter extends CustomPainter {
  const _WashPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = GlassTokens.ink);
    final side = size.longestSide;
    void wash(Offset center, double radius, Color color) {
      final rect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawRect(
        rect,
        Paint()..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)]).createShader(rect),
      );
    }

    wash(Offset(size.width * 0.92, size.height * 0.06), side * 0.55, AppColors.gold.withValues(alpha: 0.42));
    wash(Offset(size.width * 0.18, size.height * 0.98), side * 0.6, AppColors.primary.withValues(alpha: 0.20));
    wash(Offset(size.width * 0.55, size.height * 0.45), side * 0.35, AppColors.goldSoft.withValues(alpha: 0.7));
  }

  @override
  bool shouldRepaint(_WashPainter oldDelegate) => false;
}

/// Frosts whatever is behind [child] inside [radius]. Draws nothing extra
/// when glass is opaque.
///
/// [grouped] surfaces share one backdrop read through the page's
/// [BackdropGroup] and do not see each other, which is right for panels
/// laid side by side. Surfaces drawn over other glass (dialogs, toasts,
/// menus) must not be grouped, or the panels under them would vanish.
class GlassFrost extends StatelessWidget {
  const GlassFrost({
    super.key,
    required this.child,
    this.radius = GlassTokens.radius,
    this.sigma = GlassTokens.blur,
    this.grouped = true,
  });

  final Widget child;
  final double radius;
  final double sigma;
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    if (sigma <= 0 || glassOpaque(context)) return child;
    final filter = ImageFilter.blur(sigmaX: sigma, sigmaY: sigma);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: !grouped || BackdropGroup.of(context) == null
          ? BackdropFilter(filter: filter, child: child)
          : BackdropFilter.grouped(filter: filter, child: child),
    );
  }
}

/// The woven border of the learner app. [height] is kept for API
/// compatibility; the band is drawn at least 8 px tall so the motif reads.
class WovenBand extends StatelessWidget {
  const WovenBand({super.key, this.height = 6});

  final double height;

  @override
  Widget build(BuildContext context) =>
      DecorativeBorder(height: height < 8 ? 8 : height);
}

/// The LearnLite diamond mark, the same as in the learner app.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) => LearnLiteBrandMark(size: size);
}

/// A frosted glass panel: translucent white over a backdrop blur, with a
/// light edge. [opacity] above 0.10 marks a raised panel (dialogs, toasts),
/// which is less see-through and gets a soft shadow. [blur] 0 skips the
/// blur (for panels inside another glass panel).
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
    final raised = opacity > 0.10;
    final opaque = glassOpaque(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: raised ? AppShadows.raised : AppShadows.card,
      ),
      child: GlassFrost(
        radius: radius,
        sigma: blur,
        grouped: !raised,
        child: Container(
          width: width,
          height: height,
          padding: padding,
          decoration: BoxDecoration(
            color: opaque ? AppColors.white : (raised ? GlassTokens.panelRaised : GlassTokens.panel),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: opaque ? GlassTokens.hairline : GlassTokens.glassEdge,
              width: GlassTokens.borderWidth,
            ),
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
    final lit = (_hover || _focused) && enabled;
    final (Color fill, Color foreground, Color borderColor) = switch (widget.variant) {
      GlassButtonVariant.primary => (
          lit ? AppColors.redDark : AppColors.primary,
          AppColors.white,
          Colors.transparent,
        ),
      GlassButtonVariant.danger => (
          lit ? AppColors.ink : AppColors.redDark,
          AppColors.white,
          Colors.transparent,
        ),
      GlassButtonVariant.ghost => (
          lit ? AppColors.white : GlassTokens.control,
          GlassTokens.text,
          GlassTokens.hairline,
        ),
    };

    final content = Row(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.icon != null) ...[
          Icon(
            widget.icon,
            size: 17,
            color: widget.variant == GlassButtonVariant.ghost ? AppColors.primary : foreground,
          ),
          const SizedBox(width: 8),
        ],
        // Flexible: a long label wraps on a narrow screen instead of overflowing.
        Flexible(
          child: Text(
            widget.label,
            textAlign: TextAlign.center,
            style: TextStyle(color: foreground, fontSize: 14, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );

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
              child: AnimatedContainer(
                duration: duration,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
                  border: Border.all(color: borderColor),
                ),
                child: content,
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
    this.clearable = false,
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

  /// Shows a clear button while the field has text (for search boxes).
  /// Clearing reports an empty [onChanged] and closes the keyboard.
  final bool clearable;

  @override
  State<GlassTextField> createState() => _GlassTextFieldState();
}

class _GlassTextFieldState extends State<GlassTextField> {
  bool _revealed = false;
  TextEditingController? _ownController;

  TextEditingController get _controller =>
      widget.controller ?? (_ownController ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    if (widget.clearable) _controller.addListener(_onText);
  }

  @override
  void didUpdateWidget(GlassTextField old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller && widget.clearable) {
      (old.controller ?? _ownController)?.removeListener(_onText);
      _controller.addListener(_onText);
    }
  }

  @override
  void dispose() {
    if (widget.clearable) _controller.removeListener(_onText);
    _ownController?.dispose();
    super.dispose();
  }

  void _onText() => setState(() {});

  void _clear() {
    _controller.clear();
    widget.onChanged?.call('');
    FocusScope.of(context).unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    OutlineInputBorder border(Color c, [double width = 1]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
          borderSide: BorderSide(color: c, width: width),
        );
    final hidden = w.obscure && !_revealed;
    return TextFormField(
      controller: w.clearable ? _controller : w.controller,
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
      cursorColor: AppColors.primary,
      decoration: InputDecoration(
        hintText: w.hint,
        labelText: w.label,
        alignLabelWithHint: w.maxLines > 1,
        labelStyle: const TextStyle(color: GlassTokens.textMuted),
        floatingLabelStyle: const TextStyle(color: AppColors.primary),
        hintStyle: const TextStyle(color: AppColors.gray),
        errorStyle: const TextStyle(color: GlassTokens.danger),
        prefixIcon: w.icon == null ? null : Icon(w.icon, color: GlassTokens.textMuted, size: 19),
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
            : w.clearable && _controller.text.isNotEmpty
                ? IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.close_rounded, color: GlassTokens.textMuted, size: 19),
                    onPressed: _clear,
                  )
                : null,
        filled: true,
        fillColor: GlassTokens.control,
        hoverColor: AppColors.white.withValues(alpha: 0.5),
        enabledBorder: border(GlassTokens.hairline),
        disabledBorder: border(AppColors.borderSoft),
        focusedBorder: border(AppColors.primary, 1.6),
        errorBorder: border(GlassTokens.danger),
        focusedErrorBorder: border(GlassTokens.danger, 1.6),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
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
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700),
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
    // On the black sidebar the button inherits light icon colours.
    final onDark = IconTheme.of(context).color == GlassTokens.onDark;
    final idle = onDark ? GlassTokens.onDark : GlassTokens.text;
    return Tooltip(
      message: widget.tooltip ?? '',
      child: Semantics(
        button: true,
        enabled: enabled,
        label: widget.tooltip,
        child: Material(
          color: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
            side: BorderSide(
              color: focused
                  ? AppColors.primary
                  : (onDark ? GlassTokens.onDark.withValues(alpha: 0.2) : GlassTokens.hairline),
              width: focused ? GlassTokens.focusRingWidth : 1,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
            hoverColor: (onDark ? GlassTokens.onDark : GlassTokens.overlay).withValues(alpha: 0.06),
            onTap: widget.onPressed,
            onFocusChange: (v) => setState(() => _focused = v),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                widget.icon,
                size: 18,
                color: enabled
                    ? (widget.color ?? idle)
                    : idle.withValues(alpha: 0.4),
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
                      ? const Icon(Icons.check_rounded, size: 18, color: AppColors.primary)
                      : null,
                ),
                const SizedBox(width: 6),
                // Long labels (an email address) end with … instead of overflowing.
                Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
          color: GlassTokens.control,
          border: Border.all(color: GlassTokens.hairline),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: GlassTokens.textMuted),
            const SizedBox(width: 8),
            Flexible(
              child: Text(current, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.expand_more_rounded, size: 18, color: GlassTokens.textMuted),
          ],
        ),
      ),
    );
  }
}

/// Modal dialog on a raised glass panel.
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
    barrierColor: AppColors.darkBackground.withValues(alpha: 0.35),
    transitionDuration: GlassMotion.of(context, 180),
    pageBuilder: (ctx, _, _) => Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Material(
            type: MaterialType.transparency,
            child: GlassPanel(
              opacity: 0.14,
              radius: AppRadius.lg,
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: Theme.of(ctx).textTheme.titleLarge),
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
    transitionBuilder: (ctx, anim, _, child) => FadeTransition(opacity: anim, child: child),
  );
}

void showGlassToast(
  BuildContext context,
  String message, {
  Color? color,
  IconData? icon,
  Duration duration = const Duration(seconds: 4),
}) {
  final width = MediaQuery.sizeOf(context).width;
  final tint = color ?? GlassTokens.success;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      duration: duration,
      behavior: SnackBarBehavior.floating,
      // Bottom right on wide screens, clear of the sidebar (its Sign out
      // button sits at the bottom left) and of the page content.
      margin: width >= 900
          ? EdgeInsets.only(left: width - 420 - 24, right: 24, bottom: 24)
          : const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: EdgeInsets.zero,
      backgroundColor: Colors.transparent,
      elevation: 0,
      content: GlassPanel(
        opacity: 0.18,
        padding: EdgeInsets.zero,
        radius: GlassTokens.radiusSm,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 3, color: tint),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      Icon(
                        icon ?? (color == GlassTokens.danger ? Icons.error_rounded : Icons.check_circle),
                        color: tint,
                        size: 19,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          message,
                          style: const TextStyle(color: GlassTokens.text, fontSize: 14, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Shows [message] as an error toast.
void showGlassError(BuildContext context, Object error) =>
    showGlassToast(context, plainErrorText(error), color: GlassTokens.danger);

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
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.creamSecondary,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Icon(icon, color: color, size: 24),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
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
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              if (subtitle != null) ...[
                const SizedBox(height: 3),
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

/// Switch in the learner app's style (red track when on).
class GlassSwitch extends StatelessWidget {
  const GlassSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Switch(value: value, onChanged: onChanged);
}

/// Selectable pill used for filters: black with gold text when selected,
/// like the learner app's chips.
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
          borderRadius: BorderRadius.circular(AppRadius.pill),
          onTap: onTap,
          child: AnimatedContainer(
            duration: GlassMotion.of(context, 150),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              color: selected ? AppColors.darkBackground : GlassTokens.control,
              border: Border.all(
                color: selected ? AppColors.darkBackground : GlassTokens.hairline,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: selected ? AppColors.gold : GlassTokens.text,
                fontWeight: FontWeight.w700,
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

/// Small uppercase label set above a title or number.
class GlassOverline extends StatelessWidget {
  const GlassOverline(this.text, {super.key, this.color = GlassTokens.accent, this.rule = true});

  final String text;
  final Color color;

  /// Kept for API compatibility; the decorative rule is no longer drawn.
  final bool rule;

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      overflow: TextOverflow.ellipsis,
      style: GlassTokens.overline.copyWith(color: color),
    );
  }
}
