import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_colors.dart';
import '../../app/app_theme.dart';
import '../data/admin_store.dart';
import '../glassy/glassy.dart';
import 'admin_shell.dart' show AdminPage;

/// Shortcuts the floating button offers. Each one opens a flow that already
/// exists on its page; the page checks the permission again before acting,
/// and the server checks it on every request.
enum QuickAction { newAnnouncement, newModule, newDictionaryEntry, manageLearnerAccounts, classReport }

class QuickActionSpec {
  const QuickActionSpec(this.action, this.label, this.hint, this.icon, this.page, this.permissions,
      {this.changesData = true});

  final QuickAction action;
  final String label;
  final String hint;
  final IconData icon;

  /// The page the action opens.
  final AdminPage page;

  /// Every permission the action needs, the page's own included.
  final List<String> permissions;

  /// False for shortcuts that only show information.
  final bool changesData;
}

const quickActionSpecs = [
  QuickActionSpec(
    QuickAction.newAnnouncement,
    'New announcement',
    'Write a message learners see on Home',
    Icons.campaign_outlined,
    AdminPage.notifications,
    ['notifications.send'],
  ),
  QuickActionSpec(
    QuickAction.newModule,
    'New module',
    'Start a module and its lessons',
    Icons.menu_book_rounded,
    AdminPage.modules,
    ['modules.view', 'modules.edit'],
  ),
  QuickActionSpec(
    QuickAction.newDictionaryEntry,
    'Add dictionary entry',
    'Add a Subanen word',
    Icons.translate_rounded,
    AdminPage.dictionary,
    ['dictionary.view', 'dictionary.edit'],
  ),
  QuickActionSpec(
    QuickAction.manageLearnerAccounts,
    'Manage learner accounts',
    'Deactivate or reactivate an account',
    Icons.manage_accounts_outlined,
    AdminPage.learners,
    ['learners.view', 'learners.manage'],
  ),
  QuickActionSpec(
    QuickAction.classReport,
    'Class report',
    'Progress, module completion, missed words',
    Icons.insights_rounded,
    AdminPage.learners,
    ['learners.view'],
    changesData: false,
  ),
];

/// The shortcuts this administrator's role allows. Empty when the role
/// allows no change at all: a read-only role (Analyst) gets no floating
/// button, even though it may read the class report from the sidebar.
List<QuickActionSpec> permittedQuickActions(AdminStore store) {
  final allowed = [
    for (final spec in quickActionSpecs)
      if (spec.permissions.every(store.can)) spec,
  ];
  return allowed.any((s) => s.changesData) ? allowed : const [];
}

/// Hands a chosen shortcut from the shell to the page that runs it. The
/// page may not exist yet when the shortcut is chosen, so the request waits
/// until that page takes it.
class QuickActionRequests extends ChangeNotifier {
  QuickAction? _pending;

  void request(QuickAction action) {
    _pending = action;
    notifyListeners();
  }

  /// True once, if [action] is the one waiting.
  bool take(QuickAction action) {
    if (_pending != action) return false;
    _pending = null;
    return true;
  }

  /// Forgets a waiting shortcut (the administrator went elsewhere).
  void clear() => _pending = null;
}

/// Size of the button; also the space the shell keeps free below the page.
const quickActionButtonSize = 56.0;

/// Round red button with a plus that opens the quick-action menu.
class QuickActionButton extends StatefulWidget {
  const QuickActionButton({super.key, required this.actions, required this.onSelected});

  final List<QuickActionSpec> actions;
  final ValueChanged<QuickActionSpec> onSelected;

  @override
  State<QuickActionButton> createState() => _QuickActionButtonState();
}

class _QuickActionButtonState extends State<QuickActionButton> {
  bool _open = false;

  Future<void> _openMenu() async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || _open) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    setState(() => _open = true);
    final chosen = await showGeneralDialog<QuickActionSpec>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close quick actions',
      barrierColor: AppColors.ink.withValues(alpha: 0.22),
      transitionDuration: GlassMotion.of(context, 200),
      pageBuilder: (_, _, _) => _QuickActionMenu(anchor: anchor, actions: widget.actions),
      transitionBuilder: (context, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      ),
    );
    if (!mounted) return;
    setState(() => _open = false);
    if (chosen != null) widget.onSelected(chosen);
  }

  @override
  Widget build(BuildContext context) {
    // Grows in once when it first appears; none with reduced motion.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: GlassMotion.of(context, 320),
      curve: Curves.easeOutBack,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0, 1),
        child: Transform.scale(scale: 0.6 + 0.4 * t, child: child),
      ),
      // Hidden from the tree while the menu shows its own copy on top.
      child: Visibility.maintain(
        visible: !_open,
        child: _PlusButton(
          tooltip: 'Quick actions',
          semanticsLabel: 'Quick actions',
          turned: false,
          onPressed: _openMenu,
        ),
      ),
    );
  }
}

/// The circle itself: LearnLite red with a thin gold rim and a soft red and
/// gold glow. [turned] rotates the plus into a close mark.
class _PlusButton extends StatefulWidget {
  const _PlusButton({
    required this.tooltip,
    required this.semanticsLabel,
    required this.turned,
    required this.onPressed,
    this.animateTurn = false,
  });

  final String tooltip;
  final String semanticsLabel;
  final bool turned;
  final VoidCallback onPressed;

  /// Turns from plus to close when first shown (the menu's copy).
  final bool animateTurn;

  @override
  State<_PlusButton> createState() => _PlusButtonState();
}

class _PlusButtonState extends State<_PlusButton> {
  bool _pressed = false;
  bool _hover = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final opaque = glassOpaque(context);
    final lit = _hover || _focused;
    final turn = widget.turned ? math.pi / 4 : 0.0;
    final icon = const Icon(Icons.add_rounded, size: 28, color: AppColors.white);
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        label: widget.semanticsLabel,
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: glassFocusRing(_focused, quickActionButtonSize / 2),
          child: AnimatedScale(
            scale: _pressed ? 0.92 : 1,
            duration: GlassMotion.of(context, 120),
            curve: Curves.easeOut,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: widget.onPressed,
                onHighlightChanged: (v) => setState(() => _pressed = v),
                onHover: (v) => setState(() => _hover = v),
                onFocusChange: (v) => setState(() => _focused = v),
                focusColor: Colors.transparent,
                hoverColor: Colors.transparent,
                splashColor: AppColors.white.withValues(alpha: 0.18),
                child: AnimatedContainer(
                  duration: GlassMotion.of(context, 150),
                  width: quickActionButtonSize,
                  height: quickActionButtonSize,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: lit ? AppColors.redDark : AppColors.primary,
                    border: Border.all(
                      color: opaque ? AppColors.redDark : GlassTokens.goldHairline,
                      width: 1.5,
                    ),
                    boxShadow: opaque
                        ? null
                        : [
                            ...AppShadows.raised,
                            BoxShadow(
                              color: AppColors.primary.withValues(alpha: lit ? 0.42 : 0.30),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                            BoxShadow(
                              color: AppColors.gold.withValues(alpha: 0.22),
                              blurRadius: 10,
                              spreadRadius: -2,
                            ),
                          ],
                  ),
                  child: widget.animateTurn
                      ? TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: turn),
                          duration: GlassMotion.of(context, 200),
                          curve: Curves.easeOut,
                          builder: (_, a, child) => Transform.rotate(angle: a, child: child),
                          child: icon,
                        )
                      : Transform.rotate(angle: turn, child: icon),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The open menu: a raised glass panel above the button, and a copy of the
/// button (now a close mark) at the same place.
class _QuickActionMenu extends StatelessWidget {
  const _QuickActionMenu({required this.anchor, required this.actions});

  /// Where the floating button is, in screen coordinates.
  final Rect anchor;
  final List<QuickActionSpec> actions;

  static const _gap = 12.0;
  static const _margin = 12.0;
  static const _width = 300.0;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final width = math.min(_width, size.width - 2 * _margin);
    // Centred over the button, kept on screen.
    final left = (anchor.center.dx - width / 2).clamp(_margin, size.width - width - _margin);
    final bottom = size.height - anchor.top + _gap;
    final maxHeight = math.max(120.0, anchor.top - _gap - padding.top - _margin);

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop()},
      child: Stack(
        children: [
          Positioned(
            left: left,
            width: width,
            bottom: bottom,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: _MenuPanel(actions: actions),
            ),
          ),
          Positioned.fromRect(
            // Same rect as the button, focus-ring padding included.
            rect: anchor,
            child: _PlusButton(
              tooltip: 'Close quick actions',
              semanticsLabel: 'Close quick actions',
              turned: true,
              animateTurn: true,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuPanel extends StatelessWidget {
  const _MenuPanel({required this.actions});

  final List<QuickActionSpec> actions;

  @override
  Widget build(BuildContext context) {
    final reduced = GlassMotion.reduced(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: reduced ? 1 : 0, end: 1),
      duration: GlassMotion.of(context, 200),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Transform.translate(offset: Offset(0, 12 * (1 - t)), child: child),
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: 'Quick actions',
        child: GlassPanel(
          opacity: 0.2,
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Material(
            type: MaterialType.transparency,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 6, 16, 6),
                    child: GlassOverline('QUICK ACTIONS'),
                  ),
                  for (var i = 0; i < actions.length; i++)
                    _MenuItem(spec: actions[i], autofocus: i == 0),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({required this.spec, this.autofocus = false});

  final QuickActionSpec spec;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${spec.label}. ${spec.hint}',
      excludeSemantics: true,
      child: InkWell(
        autofocus: autofocus,
        onTap: () => Navigator.of(context).pop(spec),
        focusColor: AppColors.primary.withValues(alpha: 0.10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.primary.withValues(alpha: 0.10),
                  ),
                  child: Icon(spec.icon, size: 19, color: AppColors.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        spec.label,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: GlassTokens.text),
                      ),
                      const SizedBox(height: 2),
                      Text(spec.hint, style: const TextStyle(fontSize: 12, color: GlassTokens.textMuted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
