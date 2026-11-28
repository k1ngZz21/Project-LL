import 'dart:async';

import 'package:flutter/material.dart';

import '../data/admin_store.dart';
import '../glassy/glassy.dart';
import '../learnlite/models.dart';
import 'dashboard_page.dart';
import 'dictionary_page.dart';
import 'learners_page.dart';
import 'modules_page.dart';
import 'security_page.dart';
import 'settings_page.dart';

enum AdminPage { dashboard, modules, dictionary, learners, security, settings }

class _NavItem {
  const _NavItem(this.page, this.label, this.subtitle, this.icon, [this.permission]);
  final AdminPage page;
  final String label;
  final String subtitle;
  final IconData icon;

  /// Permission needed to see the page; null means every administrator.
  final String? permission;
}

const _navItems = [
  _NavItem(AdminPage.dashboard, 'Dashboard', 'Overview of LearnLite content and activity',
      Icons.space_dashboard_rounded, 'dashboard.view'),
  _NavItem(AdminPage.modules, 'Modules', 'Lessons learners study, and what is published',
      Icons.menu_book_rounded, 'modules.view'),
  _NavItem(AdminPage.dictionary, 'Dictionary', 'Subanen vocabulary and its review status',
      Icons.translate_rounded, 'dictionary.view'),
  _NavItem(AdminPage.learners, 'Learners', 'Progress learners report when their phones sync',
      Icons.groups_rounded, 'learners.view'),
  // Every administrator can see and end their own sessions here.
  _NavItem(AdminPage.security, 'Security', 'Sessions, administrators and the audit log',
      Icons.shield_outlined),
  _NavItem(AdminPage.settings, 'Settings', 'Your session, account and server status', Icons.tune_rounded),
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

  AdminStore get _store => widget.store;

  List<_NavItem> get _visible =>
      [for (final i in _navItems) if (i.permission == null || _store.can(i.permission!)) i];

  /// The selected page, or the first allowed one when the role no longer
  /// allows it (roles can change on the server mid-session).
  _NavItem get _current {
    final visible = _visible;
    return visible.firstWhere((i) => i.page == _selected, orElse: () => visible.first);
  }

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(_clockTick, (_) {
      _store.checkSessionClock();
      if (mounted) setState(() {}); // countdowns
    });
    _store.addListener(_onStoreChanged);
    // The shell is created fresh on every sign-in (the login screen only
    // switches to it after the server started an admin session), so this
    // greets each new admin session exactly once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final email = _store.session?.email ?? '';
      final who = email.isEmpty ? 'Signed in as administrator.' : 'Signed in as administrator: $email';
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
        AdminPage.dictionary => DictionaryPage(store: _store),
        AdminPage.learners => LearnersPage(store: _store),
        AdminPage.security => SecurityPage(store: _store),
        AdminPage.settings => SettingsPage(store: _store),
      };

  void _select(AdminPage p) => setState(() => _selected = p);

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
      case AdminPage.security:
        await Future.wait([s.loadSecurity(), s.loadSessions(), s.loadAdmins(), s.loadAudit()]);
      case AdminPage.settings:
        await Future.wait([s.checkHealth(), s.refreshIdentity()]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;

    return ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        // Signed out (this frame only, while the login screen fades in).
        if (_store.identity == null) return const Scaffold(body: SizedBox.shrink());
        final current = _current;
        final visible = _visible;
        final content = Column(
          children: [
            _TopBar(
              item: current,
              store: _store,
              showMenu: !wide,
              onRefresh: _refresh,
              onNavigate: _select,
            ),
            _SessionBanner(store: _store),
            const SizedBox(height: 16),
            Expanded(
              child: AnimatedSwitcher(
                duration: GlassMotion.of(context, 250),
                // Pages fill the area from the top. The default layout centres
                // them, which left a gap above short pages.
                layoutBuilder: (cur, previous) => Stack(
                  fit: StackFit.expand,
                  children: [...previous, ?cur],
                ),
                child: KeyedSubtree(key: ValueKey(current.page), child: _page(current.page)),
              ),
            ),
          ],
        );

        return Scaffold(
          drawer: wide
              ? null
              : Drawer(
                  backgroundColor: Colors.transparent,
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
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
                ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: wide
                  ? Row(
                      children: [
                        SizedBox(
                          width: 248,
                          child: _Sidebar(
                            items: visible,
                            current: current.page,
                            store: _store,
                            onSelect: _select,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(child: content),
                      ],
                    )
                  : content,
            ),
          ),
        );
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
      text = 'Your session reaches its time limit in ${formatRemaining(remaining)}. '
          'Save your work, then sign in again to continue.';
      action = GlassButton(
        label: 'Sign in again',
        icon: Icons.login_rounded,
        variant: GlassButtonVariant.ghost,
        onPressed: store.signOut,
      );
    } else if (idle <= _idleWarning) {
      text = 'You will be signed out for inactivity in ${formatRemaining(idle)}.';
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
              const Icon(Icons.timer_outlined, color: GlassTokens.warning, size: 20),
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
    final roles = identity.roles.isEmpty ? ['Administrator'] : identity.roles.map(roleLabel).toList();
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
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(14, 20, 14, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              BrandMark(size: 40),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('LearnLite', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    Text('Admin console', style: TextStyle(color: GlassTokens.textMuted, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          const WovenBand(height: 4),
          const SizedBox(height: 22),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _NavTile(
                item: item,
                selected: item.page == current,
                badge: item.page == AdminPage.security ? alerts : 0,
                onTap: () => onSelect(item.page),
              ),
            ),
          const Spacer(),
          _ServerPill(store: store),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      store.session?.email ?? '',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: GlassTokens.textMuted),
                    ),
                    if (identity != null)
                      Text(
                        identity.rolesLabel,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: GlassTokens.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 8)],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                Text(
                  store.config.normalizedBaseUrl,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: GlassTokens.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({required this.item, required this.selected, required this.onTap, this.badge = 0});

  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;

  /// Number of security alerts shown next to the label.
  final int badge;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      label: badge > 0 ? '${item.label}, $badge alert${badge == 1 ? '' : 's'}' : null,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
          onTap: onTap,
          child: AnimatedContainer(
            duration: GlassMotion.of(context, 200),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
              color: selected ? GlassTokens.accent.withValues(alpha: 0.12) : Colors.transparent,
              border: Border.all(
                color: selected ? GlassTokens.accent.withValues(alpha: 0.45) : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                Icon(item.icon, size: 20, color: selected ? GlassTokens.accent : GlassTokens.textMuted),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    item.label,
                    style: TextStyle(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? GlassTokens.text : GlassTokens.textMuted,
                    ),
                  ),
                ),
                if (badge > 0)
                  ExcludeSemantics(child: GlassBadge(label: '$badge', color: GlassTokens.warning)),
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
  });

  final _NavItem item;
  final AdminStore store;
  final bool showMenu;
  final Future<void> Function() onRefresh;
  final ValueChanged<AdminPage> onNavigate;

  @override
  State<_TopBar> createState() => _TopBarState();
}

PopupMenuItem<String> _menuItem(String value, IconData icon, String label) => PopupMenuItem(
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
    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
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
                Text(
                  widget.item.label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
                if (!narrow)
                  Text(
                    widget.item.subtitle,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: GlassTokens.textMuted),
                  ),
              ],
            ),
          ),
          _refreshing
              ? const Padding(
                  padding: EdgeInsets.all(9),
                  child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                )
              : GlassIconButton(icon: Icons.refresh_rounded, tooltip: 'Refresh', onPressed: _refresh),
          const SizedBox(width: 10),
          PopupMenuButton<String>(
            tooltip: 'Account',
            color: GlassTokens.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
                  constraints: const BoxConstraints(minWidth: 220, maxWidth: 300),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.admin_panel_settings_rounded, size: 16, color: GlassTokens.accent),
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
                            style: const TextStyle(color: GlassTokens.textMuted, fontSize: 12),
                          ),
                        ),
                      const SizedBox(height: 4),
                      Text(email, style: const TextStyle(color: GlassTokens.text, fontSize: 13)),
                      if (identity?.bootstrap == true)
                        const Text(
                          'Super Admin set on the server (FIREBASE_ADMIN_UIDS)',
                          style: TextStyle(color: GlassTokens.textMuted, fontSize: 11),
                        ),
                      if (remaining != null)
                        Text(
                          'Session ends in ${formatRemaining(remaining)}',
                          style: const TextStyle(color: GlassTokens.textMuted, fontSize: 11),
                        ),
                    ],
                  ),
                ),
              ),
              const PopupMenuDivider(),
              _menuItem('session', Icons.badge_outlined, 'Session and permissions'),
              _menuItem('security', Icons.shield_outlined, 'Security'),
              const PopupMenuDivider(),
              _menuItem('logout', Icons.logout_rounded, 'Sign out'),
            ],
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: GlassTokens.accentGradient,
                border: Border.all(color: GlassTokens.accent.withValues(alpha: 0.7)),
              ),
              alignment: Alignment.center,
              child: Text(
                email.isEmpty ? 'A' : email[0].toUpperCase(),
                style: const TextStyle(fontWeight: FontWeight.w800, color: GlassTokens.accent),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
