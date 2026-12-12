import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_colors.dart';
import '../data/admin_store.dart';
import '../glassy/glassy.dart';
import '../learnlite/models.dart';
import 'command_palette.dart';
import 'dashboard_page.dart';
import 'dictionary_page.dart';
import 'learners_page.dart';
import 'modules_page.dart';
import 'incidents_page.dart';
import 'notifications_page.dart';
import 'quick_actions.dart';
import 'security_page.dart';
import 'settings_page.dart';

enum AdminPage {
  dashboard,
  modules,
  dictionary,
  learners,
  notifications,
  incidents,
  security,
  settings,
}

class _NavItem {
  const _NavItem(
    this.page,
    this.label,
    this.subtitle,
    this.icon, [
    this.permission,
  ]);
  final AdminPage page;

  /// Sidebar section the page belongs to.
  String get group => switch (page) {
    AdminPage.dashboard => 'Overview',
    AdminPage.modules || AdminPage.dictionary => 'Content',
    AdminPage.learners || AdminPage.notifications => 'People',
    AdminPage.incidents || AdminPage.security || AdminPage.settings => 'System',
  };
  final String label;
  final String subtitle;
  final IconData icon;

  /// Permission needed to see the page; null means every administrator.
  final String? permission;
}

const _navItems = [
  _NavItem(
    AdminPage.dashboard,
    'Dashboard',
    'Overview of LearnLite content and activity',
    Icons.space_dashboard_rounded,
    'dashboard.view',
  ),
  _NavItem(
    AdminPage.modules,
    'Modules',
    'Lessons learners study, and what is published',
    Icons.menu_book_rounded,
    'modules.view',
  ),
  _NavItem(
    AdminPage.dictionary,
    'Dictionary',
    'Subanen vocabulary and its review status',
    Icons.translate_rounded,
    'dictionary.view',
  ),
  _NavItem(
    AdminPage.learners,
    'Learners',
    'Progress learners report when their phones sync',
    Icons.groups_rounded,
    'learners.view',
  ),
  _NavItem(
    AdminPage.notifications,
    'Announcements',
    'Messages learners see in the app',
    Icons.campaign_outlined,
    'notifications.send',
  ),
  _NavItem(
    AdminPage.incidents,
    'Incidents',
    'Security reports from learners and learner activity',
    Icons.report_gmailerrorred_rounded,
    'incidents.view',
  ),
  // Every administrator can see and end their own sessions here.
  _NavItem(
    AdminPage.security,
    'Security',
    'Sessions, administrators and the audit log',
    Icons.shield_outlined,
  ),
  _NavItem(
    AdminPage.settings,
    'Settings',
    'Your session, account and server status',
    Icons.tune_rounded,
  ),
];

/// How often the session clock is checked.
const _clockTick = Duration(seconds: 15);

/// When to start warning before the session's time limit.
const _expiryWarning = Duration(minutes: 10);

/// When to start warning before an idle timeout.
const _idleWarning = Duration(minutes: 5);

class AdminShell extends StatefulWidget {
  const AdminShell({super.key, required this.store});

  final AdminStore store;

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  AdminPage? _selected;
  Timer? _clock;
  bool _alertShown = false;

  /// Shortcut chosen from the floating button, waiting for its page.
  final _quick = QuickActionRequests();

  AdminStore get _store => widget.store;

  List<_NavItem> get _visible => [
    for (final i in _navItems)
      if (i.permission == null || _store.can(i.permission!)) i,
  ];

  /// The selected page, or the first allowed one when the role no longer
  /// allows it (roles can change on the server mid-session).
  _NavItem get _current {
    final visible = _visible;
    return visible.firstWhere(
      (i) => i.page == _selected,
      orElse: () => visible.first,
    );
  }

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(_clockTick, (_) {
      _store.checkSessionClock();
      if (mounted) setState(() {}); // countdowns
    });
    _store.addListener(_onStoreChanged);
    HardwareKeyboard.instance.addHandler(_onKey);
    // The shell is created fresh on every sign-in (the login screen only
    // switches to it after the server started an admin session), so this
    // greets each new admin session exactly once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final email = _store.session?.email ?? '';
      final who = email.isEmpty
          ? 'Signed in as administrator.'
          : 'Signed in as administrator: $email';
      showGlassToast(
        context,
        _store.restoredSession ? 'Session resumed. $who' : who,
        icon: Icons.admin_panel_settings_rounded,
        color: GlassTokens.accent,
        duration: const Duration(seconds: 5),
      );
      _store.loadSecurity();
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _store.removeListener(_onStoreChanged);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _quick.dispose();
    super.dispose();
  }

  /// Security notification: once per session, after the overview loads.
  void _onStoreChanged() {
    final alerts = _store.security.data?.alerts;
    if (_alertShown || alerts == null || !mounted) return;
    _alertShown = true;
    if (alerts.isEmpty) return;
    showGlassToast(
      context,
      'Security: ${alerts.first}'
      '${alerts.length > 1 ? ' (+${alerts.length - 1} more)' : ''}. See the Security page.',
      icon: Icons.gpp_maybe_rounded,
      color: GlassTokens.warning,
      duration: const Duration(seconds: 8),
    );
  }

  Widget _page(AdminPage page) => switch (page) {
    AdminPage.dashboard => DashboardPage(store: _store, onNavigate: _select),
    AdminPage.modules => ModulesPage(store: _store),
    AdminPage.dictionary => DictionaryPage(store: _store, quickActions: _quick),
    AdminPage.learners => LearnersPage(store: _store, quickActions: _quick),
    AdminPage.notifications => NotificationsPage(store: _store),
    AdminPage.incidents => IncidentsPage(store: _store),
    AdminPage.security => SecurityPage(store: _store),
    AdminPage.settings => SettingsPage(store: _store),
  };

  void _select(AdminPage p) {
    // Going somewhere else drops a shortcut its page has not taken yet.
    _quick.clear();
    setState(() => _selected = p);
  }

  /// Opens the shortcut's page and hands the shortcut to it. Only offered
  /// for what the role allows; the page and the server check again.
  void _runQuickAction(QuickActionSpec spec) {
    if (!spec.permissions.every(_store.can)) return;
    setState(() => _selected = spec.page);
    _quick.request(spec.action);
  }

  /// Ctrl+K (Cmd+K on a Mac) opens the command palette from anywhere, even
  /// when nothing has keyboard focus. Ignored while a dialog is open.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.keyK) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    if (!keys.isControlPressed && !keys.isMetaPressed) return false;
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return false;
    _openPalette();
    return true;
  }

  void _openPalette() {
    showCommandPalette(
      context,
      commands: [
        for (final item in _visible)
          PaletteCommand(
            label: 'Go to ${item.label}',
            hint: item.subtitle,
            icon: item.icon,
            run: () => _select(item.page),
          ),
        PaletteCommand(
          label: 'Refresh this page',
          hint: _current.label,
          icon: Icons.refresh_rounded,
          run: _refresh,
        ),
        PaletteCommand(
          label: 'Sign out',
          hint: _store.session?.email ?? '',
          icon: Icons.logout_rounded,
          run: _store.signOut,
        ),
      ],
      searchDictionary: _store.can('dictionary.view')
          ? (query) {
              _store.loadDictionary(query);
              _select(AdminPage.dictionary);
            }
          : null,
    );
  }

  Future<void> _refresh() async {
    final s = _store;
    switch (_current.page) {
      case AdminPage.dashboard:
        await Future.wait([s.loadDashboard(), s.loadSecurity()]);
      case AdminPage.modules:
        await s.loadModules();
      case AdminPage.dictionary:
        await s.loadDictionary();
      case AdminPage.learners:
        await s.loadLearners();
      case AdminPage.notifications:
        await s.loadNotifications();
      case AdminPage.incidents:
        await s.loadIncidents();
      case AdminPage.security:
        await Future.wait([
          s.loadSecurity(),
          s.loadSessions(),
          s.loadAdmins(),
          s.loadAudit(),
        ]);
      case AdminPage.settings:
        await Future.wait([s.checkHealth(), s.refreshIdentity()]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 900;
    // The on-screen keyboard is open: the button would sit on the field.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;

    return ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        // Signed out (this frame only, while the login screen fades in).
        if (_store.identity == null) {
          return const Scaffold(body: SizedBox.shrink());
        }
        final current = _current;
        final visible = _visible;
        final quickActions = keyboard
            ? const <QuickActionSpec>[]
            : permittedQuickActions(_store);
        final showQuick = quickActions.isNotEmpty;
        // Space kept free below the page, so the button never covers the
        // end of a list or a form's last button.
        final quickRoom = showQuick ? quickActionButtonSize + 14 : 0.0;
        final content = Column(
          children: [
            _TopBar(
              item: current,
              store: _store,
              showMenu: !wide,
              onRefresh: _refresh,
              onNavigate: _select,
              onSearch: _openPalette,
            ),
            _SessionBanner(store: _store),
            const SizedBox(height: 20),
            Expanded(
              child: AnimatedSwitcher(
                duration: GlassMotion.of(context, 250),
                // Pages fill the area from the top. The default layout centres
                // them, which left a gap above short pages.
                layoutBuilder: (cur, previous) =>
                    Stack(fit: StackFit.expand, children: [...previous, ?cur]),
                child: KeyedSubtree(
                  key: ValueKey(current.page),
                  child: _page(current.page),
                ),
              ),
            ),
          ],
        );

        final scaffold = Scaffold(
          floatingActionButton: showQuick
              ? QuickActionButton(
                  actions: quickActions,
                  onSelected: _runQuickAction,
                )
              : null,
          // Phones: centred at the bottom, within thumb reach. Tablets and
          // desktops: the corner, clear of the sidebar and page titles.
          floatingActionButtonLocation: width < 600
              ? FloatingActionButtonLocation.centerFloat
              : FloatingActionButtonLocation.endFloat,
          drawer: wide
              ? null
              : Drawer(
                  backgroundColor: GlassTokens.panelRaised,
                  width: 280,
                  child: SafeArea(
                    child: Builder(
                      builder: (drawerContext) => _Sidebar(
                        items: visible,
                        current: current.page,
                        store: _store,
                        onSelect: (p) {
                          _select(p);
                          Navigator.of(drawerContext).pop();
                        },
                      ),
                    ),
                  ),
                ),
          body: wide
              ? Row(
                  children: [
                    SizedBox(
                      width: 256,
                      child: GlassFrost(
                        radius: 0,
                        child: _Sidebar(
                          items: visible,
                          current: current.page,
                          store: _store,
                          onSelect: _select,
                        ),
                      ),
                    ),
                    Expanded(
                      child: SafeArea(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            32,
                            22,
                            32,
                            24 + quickRoom,
                          ),
                          child: content,
                        ),
                      ),
                    ),
                  ],
                )
              : SafeArea(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + quickRoom),
                    child: content,
                  ),
                ),
        );
        return scaffold;
      },
    );
  }
}

String formatRemaining(Duration d) {
  if (d.isNegative) return '0 min';
  if (d.inHours >= 1) {
    final m = d.inMinutes % 60;
    return '${d.inHours} h${m > 0 ? ' $m min' : ''}';
  }
  return d.inMinutes >= 1 ? '${d.inMinutes} min' : 'less than a minute';
}

/// Warns before the server ends the session, so work is not lost.
class _SessionBanner extends StatelessWidget {
  const _SessionBanner({required this.store});

  final AdminStore store;

  @override
  Widget build(BuildContext context) {
    final remaining = store.sessionRemaining;
    final idle = store.idleRemaining;
    if (remaining == null || idle == null) return const SizedBox.shrink();

    final String text;
    final Widget action;
    if (remaining <= _expiryWarning) {
      text =
          'Your session reaches its time limit in ${formatRemaining(remaining)}. '
          'Save your work, then sign in again to continue.';
      action = GlassButton(
        label: 'Sign in again',
        icon: Icons.login_rounded,
        variant: GlassButtonVariant.ghost,
        onPressed: store.signOut,
      );
    } else if (idle <= _idleWarning) {
      text =
          'You will be signed out for inactivity in ${formatRemaining(idle)}.';
      action = GlassButton(
        label: 'Stay signed in',
        icon: Icons.touch_app_rounded,
        variant: GlassButtonVariant.ghost,
        onPressed: store.stayActive,
      );
    } else {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        liveRegion: true,
        child: GlassPanel(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Icon(
                Icons.timer_outlined,
                color: GlassTokens.warning,
                size: 20,
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Text(text),
              ),
              action,
            ],
          ),
        ),
      ),
    );
  }
}

/// Role badge used in the sidebar, account menu and settings.
class RoleBadges extends StatelessWidget {
  const RoleBadges({super.key, required this.identity});

  final AdminIdentity identity;

  @override
  Widget build(BuildContext context) {
    final roles = identity.roles.isEmpty
        ? ['Administrator']
        : identity.roles.map(roleLabel).toList();
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final r in roles) GlassBadge(label: r, color: GlassTokens.accent),
      ],
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.items,
    required this.current,
    required this.store,
    required this.onSelect,
  });

  final List<_NavItem> items;
  final AdminPage current;
  final AdminStore store;
  final ValueChanged<AdminPage> onSelect;

  @override
  Widget build(BuildContext context) {
    final identity = store.identity;
    final alerts = store.security.data?.alerts.length ?? 0;
    final email = store.session?.email ?? '';
    final groups = <String, List<_NavItem>>{};
    for (final item in items) {
      groups.putIfAbsent(item.group, () => []).add(item);
    }
    // Dark glass (frosted where it is placed), the black of the learner
    // app's top bar; text and icons switch to the on-dark colours for
    // everything inside.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: glassOpaque(context)
            ? AppColors.darkBackground
            : GlassTokens.sidebar,
      ),
      child: IconTheme.merge(
        data: const IconThemeData(color: GlassTokens.onDark),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: GlassTokens.onDark),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 22, 20, 8),
                child: Row(
                  children: [
                    BrandMark(size: 38),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'LearnLite',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'ADMIN CONSOLE',
                            style: TextStyle(
                              color: GlassTokens.goldOnDark,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  children: [
                    for (final entry in groups.entries) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
                        child: Text(
                          entry.key.toUpperCase(),
                          style: GlassTokens.overline.copyWith(
                            color: GlassTokens.onDarkMuted,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      for (final item in entry.value)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: _NavTile(
                            item: item,
                            selected: item.page == current,
                            badge: item.page == AdminPage.security ? alerts : 0,
                            onTap: () => onSelect(item.page),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 16),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: GlassTokens.onDark.withValues(alpha: 0.12),
                    ),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _ServerPill(store: store),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        _Avatar(
                          letter: email.isEmpty ? 'A' : email[0].toUpperCase(),
                          size: 34,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                email,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (identity != null)
                                Text(
                                  identity.rolesLabel,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: GlassTokens.goldOnDark,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        GlassIconButton(
                          icon: Icons.logout_rounded,
                          tooltip: 'Sign out',
                          color: GlassTokens.danger,
                          onPressed: store.signOut,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Round monogram in LearnLite red with a gold rim.
class _Avatar extends StatelessWidget {
  const _Avatar({required this.letter, this.size = 36});

  final String letter;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: GlassTokens.accent2,
      ),
      child: Text(
        letter,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: Colors.white,
          fontSize: size * 0.4,
        ),
      ),
    );
  }
}

class _ServerPill extends StatelessWidget {
  const _ServerPill({required this.store});

  final AdminStore store;

  @override
  Widget build(BuildContext context) {
    final h = store.health;
    final (color, label) = h.loading
        ? (GlassTokens.textMuted, 'Checking server…')
        : h.data?.ok == true
        ? (GlassTokens.success, 'Server online')
        : h.error != null
        ? (GlassTokens.danger, 'Server offline')
        : (GlassTokens.textMuted, 'Server unknown');
    return Row(
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 9),
        Text(
          label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            store.config.normalizedBaseUrl.replaceFirst(
              RegExp('^https?://'),
              '',
            ),
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 12,
              color: GlassTokens.onDarkMuted,
            ),
          ),
        ),
      ],
    );
  }
}

class _NavTile extends StatefulWidget {
  const _NavTile({
    required this.item,
    required this.selected,
    required this.onTap,
    this.badge = 0,
  });

  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;

  /// Number of security alerts shown next to the label.
  final int badge;

  @override
  State<_NavTile> createState() => _NavTileState();
}

class _NavTileState extends State<_NavTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final selected = widget.selected;
    final badge = widget.badge;
    return Semantics(
      selected: selected,
      button: true,
      label: badge > 0
          ? '${item.label}, $badge alert${badge == 1 ? '' : 's'}'
          : null,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
          onTap: widget.onTap,
          onHover: (v) => setState(() => _hover = v),
          hoverColor: Colors.transparent,
          child: AnimatedContainer(
            duration: GlassMotion.of(context, 180),
            padding: const EdgeInsets.fromLTRB(0, 10, 12, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
              color: selected
                  ? GlassTokens.onDark.withValues(alpha: 0.10)
                  : _hover
                  ? GlassTokens.onDark.withValues(alpha: 0.05)
                  : null,
            ),
            child: Row(
              children: [
                // Gold indicator on the active page.
                AnimatedContainer(
                  duration: GlassMotion.of(context, 180),
                  width: 3,
                  height: 18,
                  margin: const EdgeInsets.only(right: 11),
                  decoration: BoxDecoration(
                    color: selected
                        ? GlassTokens.goldOnDark
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Icon(
                  item.icon,
                  size: 19,
                  color: selected
                      ? GlassTokens.goldOnDark
                      : GlassTokens.onDarkMuted,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    item.label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected || _hover
                          ? GlassTokens.onDark
                          : GlassTokens.onDarkMuted,
                    ),
                  ),
                ),
                if (badge > 0)
                  ExcludeSemantics(
                    child: GlassBadge(
                      label: '$badge',
                      color: GlassTokens.goldOnDark,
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

class _TopBar extends StatefulWidget {
  const _TopBar({
    required this.item,
    required this.store,
    required this.showMenu,
    required this.onRefresh,
    required this.onNavigate,
    required this.onSearch,
  });

  final _NavItem item;
  final AdminStore store;
  final bool showMenu;
  final Future<void> Function() onRefresh;
  final ValueChanged<AdminPage> onNavigate;
  final VoidCallback onSearch;

  @override
  State<_TopBar> createState() => _TopBarState();
}

PopupMenuItem<String> _menuItem(String value, IconData icon, String label) =>
    PopupMenuItem(
      value: value,
      child: Row(
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 10),
          Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );

class _TopBarState extends State<_TopBar> {
  bool _refreshing = false;

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    await widget.onRefresh();
    if (mounted) setState(() => _refreshing = false);
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final email = store.session?.email ?? '';
    final identity = store.identity;
    final remaining = store.sessionRemaining;
    final narrow = MediaQuery.sizeOf(context).width < 560;
    final wideSearch = MediaQuery.sizeOf(context).width >= 1100;
    return Container(
      padding: const EdgeInsets.only(bottom: 16),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: GlassTokens.hairline)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (widget.showMenu) ...[
            GlassIconButton(
              icon: Icons.menu_rounded,
              tooltip: 'Menu',
              onPressed: () => Scaffold.of(context).openDrawer(),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!narrow) ...[
                  GlassOverline('${widget.item.group}  ·  ${_today()}'),
                  const SizedBox(height: 8),
                ],
                Text(
                  widget.item.label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: narrow ? 21 : 28,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                    height: 1.1,
                  ),
                ),
                if (!narrow) ...[
                  const SizedBox(height: 5),
                  Text(
                    widget.item.subtitle,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      color: GlassTokens.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (wideSearch) ...[
            _SearchButton(onTap: widget.onSearch),
            const SizedBox(width: 10),
          ] else ...[
            GlassIconButton(
              icon: Icons.search_rounded,
              tooltip: 'Search (Ctrl+K)',
              onPressed: widget.onSearch,
            ),
            const SizedBox(width: 8),
          ],
          _refreshing
              ? const Padding(
                  padding: EdgeInsets.all(9),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : GlassIconButton(
                  icon: Icons.refresh_rounded,
                  tooltip: 'Refresh',
                  onPressed: _refresh,
                ),
          const SizedBox(width: 10),
          PopupMenuButton<String>(
            tooltip: 'Account',
            color: GlassTokens.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            onSelected: (v) {
              switch (v) {
                case 'logout':
                  store.signOut();
                case 'session':
                  widget.onNavigate(AdminPage.settings);
                case 'security':
                  widget.onNavigate(AdminPage.security);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                enabled: false,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 220,
                    maxWidth: 300,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.admin_panel_settings_rounded,
                            size: 16,
                            color: GlassTokens.accent,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              identity?.primaryRole ?? 'Administrator',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: GlassTokens.accent,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (identity != null && identity.roles.length > 1)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            'Also: ${identity.roles.skip(1).map(roleLabel).join(', ')}',
                            style: const TextStyle(
                              color: GlassTokens.textMuted,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        email,
                        style: const TextStyle(
                          color: GlassTokens.text,
                          fontSize: 13,
                        ),
                      ),
                      if (identity?.bootstrap == true)
                        const Text(
                          'Super Admin set on the server (FIREBASE_ADMIN_UIDS)',
                          style: TextStyle(
                            color: GlassTokens.textMuted,
                            fontSize: 11,
                          ),
                        ),
                      if (remaining != null)
                        Text(
                          'Session ends in ${formatRemaining(remaining)}',
                          style: const TextStyle(
                            color: GlassTokens.textMuted,
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const PopupMenuDivider(),
              _menuItem(
                'session',
                Icons.badge_outlined,
                'Session and permissions',
              ),
              _menuItem('security', Icons.shield_outlined, 'Security'),
              const PopupMenuDivider(),
              _menuItem('logout', Icons.logout_rounded, 'Sign out'),
            ],
            child: _Avatar(
              letter: email.isEmpty ? 'A' : email[0].toUpperCase(),
              size: 36,
            ),
          ),
        ],
      ),
    );
  }
}

String _today() {
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  const days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  final now = DateTime.now();
  return '${days[now.weekday - 1]}, ${now.day} ${months[now.month - 1]}';
}

/// "Search or jump to…" field that opens the command palette.
class _SearchButton extends StatelessWidget {
  const _SearchButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Search or jump to a page (Ctrl+K)',
      excludeSemantics: true,
      child: Material(
        color: GlassTokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
          side: const BorderSide(color: GlassTokens.hairline),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.search_rounded,
                  size: 17,
                  color: GlassTokens.textMuted,
                ),
                const SizedBox(width: 8),
                const SizedBox(
                  width: 170,
                  child: Text(
                    'Search or jump to…',
                    style: TextStyle(
                      fontSize: 13,
                      color: GlassTokens.textMuted,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: GlassTokens.overlay.withValues(alpha: 0.16),
                    ),
                  ),
                  child: const Text(
                    'Ctrl K',
                    style: TextStyle(
                      fontSize: 11,
                      color: GlassTokens.textMuted,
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
}
