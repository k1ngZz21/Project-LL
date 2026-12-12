import 'package:flutter/material.dart';

import '../data/admin_store.dart';
import '../learnlite/learnlite_api.dart' show plainErrorText;
import '../glassy/glassy.dart';
import '../learnlite/models.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "28 Nov 14:05" in local time; "-" when unknown.
String formatWhen(DateTime? t) {
  if (t == null) return '-';
  String two(int v) => v.toString().padLeft(2, '0');
  final l = t.toLocal();
  return '${l.day} ${_months[l.month - 1]} ${two(l.hour)}:${two(l.minute)}';
}

/// "Chrome on Windows" from a user-agent string.
String deviceLabel(String? ua) {
  if (ua == null || ua.isEmpty) return 'Unknown device';
  if (ua.startsWith('Dart/')) return 'LearnLite Admin app';
  final os = ua.contains('Windows')
      ? 'Windows'
      : ua.contains('Android')
          ? 'Android'
          : ua.contains('iPhone') || ua.contains('iPad')
              ? 'iOS'
              : ua.contains('Mac OS')
                  ? 'macOS'
                  : ua.contains('Linux')
                      ? 'Linux'
                      : null;
  final browser = ua.contains('Edg/')
      ? 'Edge'
      : ua.contains('Firefox/')
          ? 'Firefox'
          : ua.contains('Chrome/')
              ? 'Chrome'
              : ua.contains('Safari/')
                  ? 'Safari'
                  : null;
  if (browser != null && os != null) return '$browser on $os';
  return browser ?? os ?? ua;
}

const _actionLabels = {
  'session.start': 'Signed in',
  'session.logout': 'Signed out',
  'session.replace': 'Session replaced after a reload',
  'session.denied': 'Sign-in refused',
  'session.rejected': 'Session rejected',
  'session.revoke': 'Session revoked',
  'session.revoke_all': 'All sessions revoked',
  'access.denied': 'Access denied',
  'permission.denied': 'Permission denied',
  'admin.create': 'Administrator added',
  'admin.update': 'Administrator changed',
  'role.permissions': 'Role permissions changed',
  'security.config': 'Security settings changed',
  'module.create': 'Module created',
  'module.update': 'Module edited',
  'module.publication': 'Module publication changed',
  'module.delete': 'Module deleted',
  'dictionary.create': 'Dictionary entry added',
  'dictionary.update': 'Dictionary entry edited',
  'dictionary.hide': 'Dictionary entry hidden',
  'resource.upload': 'Resource uploaded',
};

String actionLabel(String action) => _actionLabels[action] ?? action;

Color _outcomeColor(String outcome) => switch (outcome) {
      'success' => GlassTokens.success,
      'denied' => GlassTokens.warning,
      _ => GlassTokens.danger,
    };

enum _Tab { overview, sessions, admins, audit }

class SecurityPage extends StatefulWidget {
  const SecurityPage({super.key, required this.store});

  final AdminStore store;

  @override
  State<SecurityPage> createState() => _SecurityPageState();
}

class _SecurityPageState extends State<SecurityPage> {
  _Tab? _tab;

  AdminStore get _s => widget.store;

  List<_Tab> get _tabs => [
        if (_s.can('security.view')) _Tab.overview,
        _Tab.sessions,
        if (_s.can('admins.view')) _Tab.admins,
        if (_s.can('audit.view')) _Tab.audit,
      ];

  _Tab get _current => _tabs.contains(_tab) ? _tab! : _tabs.first;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load(_current);
    });
  }

  void _load(_Tab t) {
    switch (t) {
      case _Tab.overview:
        if (!_s.security.loading) _s.loadSecurity();
      case _Tab.sessions:
        if (_s.sessions.data == null && !_s.sessions.loading) _s.loadSessions();
      case _Tab.admins:
        if (_s.admins.data == null && !_s.admins.loading) _s.loadAdmins();
      case _Tab.audit:
        if (_s.audit.data == null && !_s.audit.loading) _s.loadAudit();
        // Names for the actor column.
        if (_s.admins.data == null && _s.can('admins.view') && !_s.admins.loading) _s.loadAdmins();
    }
  }

  void _select(_Tab t) {
    setState(() => _tab = t);
    _load(t);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _s,
      builder: (context, _) {
        final narrow = MediaQuery.sizeOf(context).width < 700;
        final current = _current;
        final alerts = _s.security.data?.alerts.length ?? 0;
        return GlassPanel(
          padding: EdgeInsets.all(narrow ? 12 : 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final t in _tabs)
                    GlassChip(
                      label: switch (t) {
                        _Tab.overview => alerts > 0 ? 'Overview ($alerts)' : 'Overview',
                        _Tab.sessions => 'Sessions',
                        _Tab.admins => 'Administrators',
                        _Tab.audit => 'Audit log',
                      },
                      selected: t == current,
                      onTap: () => _select(t),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Divider(color: GlassTokens.overlay.withValues(alpha: 0.12), height: 1),
              Expanded(
                child: switch (current) {
                  _Tab.overview => _Overview(store: _s),
                  _Tab.sessions => _Sessions(store: _s),
                  _Tab.admins => _Admins(store: _s),
                  _Tab.audit => _Audit(store: _s),
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Spinner, error with retry, or [builder] with data.
Widget _loadable<T>(Loadable<T> state, VoidCallback retry, String what, Widget Function(T data) builder) {
  final data = state.data;
  if (data == null) {
    if (state.error != null) {
      return GlassMessage(
        icon: Icons.cloud_off_rounded,
        color: GlassTokens.danger,
        title: 'Could not load $what',
        message: state.error,
        action: GlassButton(label: 'Try again', icon: Icons.refresh_rounded, onPressed: retry),
      );
    }
    return const Center(child: CircularProgressIndicator());
  }
  return builder(data);
}

Widget _rowBox({required Widget child}) => Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: GlassTokens.overlay.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(GlassTokens.radiusSm),
        border: Border.all(color: GlassTokens.overlay.withValues(alpha: 0.08)),
      ),
      child: child,
    );

const _muted = TextStyle(color: GlassTokens.textMuted, fontSize: 12);

Future<void> _act(BuildContext context, Future<void> Function() action, String done) async {
  try {
    await action();
    if (context.mounted) showGlassToast(context, done);
  } catch (e) {
    if (context.mounted) showGlassError(context, e);
  }
}

// ---------------------------------------------------------------------------
// Overview
// ---------------------------------------------------------------------------

class _Overview extends StatelessWidget {
  const _Overview({required this.store});

  final AdminStore store;

  @override
  Widget build(BuildContext context) {
    return _loadable(store.security, store.loadSecurity, 'the security overview', (o) {
      final tiles = [
        ('Active sessions', o.activeSessions, Icons.devices_rounded),
        ('Sign-ins (24 h)', o.signIns24h, Icons.login_rounded),
        ('Refused sign-ins (24 h)', o.signInsDenied24h, Icons.block_rounded),
        ('Denied requests (24 h)', o.accessDenied24h, Icons.gpp_bad_outlined),
        ('Failed changes (24 h)', o.failures24h, Icons.error_outline_rounded),
        ('Active Super Admins', o.activeSuperAdmins, Icons.admin_panel_settings_outlined),
      ];
      final alerts = o.alerts;
      return ListView(
        padding: const EdgeInsets.only(top: 14),
        children: [
          if (alerts.isEmpty)
            _rowBox(
              child: const Row(
                children: [
                  Icon(Icons.verified_user_outlined, color: GlassTokens.success),
                  SizedBox(width: 10),
                  Expanded(child: Text('No security alerts. The audit log checks out.')),
                ],
              ),
            )
          else
            for (final a in alerts)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _rowBox(
                  child: Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded, color: GlassTokens.warning),
                      const SizedBox(width: 10),
                      Expanded(child: Text(a)),
                    ],
                  ),
                ),
              ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final (label, value, icon) in tiles)
                SizedBox(
                  width: 210,
                  child: _rowBox(
                    child: Row(
                      children: [
                        Icon(icon, size: 20, color: GlassTokens.accent),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('$value', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                              Text(label, style: _muted),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          const GlassSectionTitle('Protections'),
          const SizedBox(height: 8),
          _fact('Session limit', '${o.maxHours} h maximum, ends after ${o.idleMinutes} min without activity'),
          _fact(
            'Audit log',
            o.audit.ok
                ? '${o.audit.checked} records, chain intact'
                    '${o.audit.keyConfigured ? ', signed with a server key' : ' (not signed: LEARNLITE_AUDIT_HMAC_KEY is not set)'}'
                : 'Integrity problem at record ${o.audit.firstBadSeq ?? '?'}: ${o.audit.problem}',
          ),
          _fact(
            'Administrators',
            '${o.bootstrapSuperAdmins} from the server list, ${o.activeManaged} added here'
                '${o.suspended > 0 ? ', ${o.suspended} suspended' : ''}',
          ),
          _fact('Sign-in', 'Firebase account with a verified email; access is deny-by-default'),
        ],
      );
    });
  }

  static Widget _fact(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Wrap(
          spacing: 12,
          children: [
            SizedBox(width: 130, child: Text(label, style: const TextStyle(color: GlassTokens.textMuted))),
            Text(value),
          ],
        ),
      );
}

// ---------------------------------------------------------------------------
// Sessions
// ---------------------------------------------------------------------------

class _Sessions extends StatelessWidget {
  const _Sessions({required this.store});

  final AdminStore store;

  Future<void> _revoke(BuildContext context, AdminSessionInfo s) async {
    final ok = await confirmGlass(
      context,
      title: s.current ? 'End this session' : 'Revoke session',
      message: s.current
          ? 'End the session you are using now? You will be signed out.'
          : 'Revoke the session on ${deviceLabel(s.userAgent)}'
              '${s.email != null ? ' (${s.email})' : ''}? It is signed out on its next request.',
      confirmLabel: s.current ? 'End session' : 'Revoke',
      icon: Icons.block_rounded,
    );
    if (ok && context.mounted) await _act(context, () => store.revokeSession(s), 'Session revoked');
  }

  Future<void> _revokeAllMine(BuildContext context) async {
    final ok = await confirmGlass(
      context,
      title: 'Sign out everywhere',
      message: 'End every session of your account, including this one?',
      confirmLabel: 'Sign out everywhere',
      icon: Icons.logout_rounded,
    );
    if (ok && context.mounted) {
      await _act(context, () => store.revokeAllSessions(store.identity!.uid), 'All sessions ended');
    }
  }

  @override
  Widget build(BuildContext context) {
    final canAll = store.can('sessions.view_all');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (canAll) ...[
              GlassChip(
                label: 'My sessions',
                selected: !store.sessionsShowAll,
                onTap: () => store.loadSessions(all: false),
              ),
              GlassChip(
                label: 'All administrators',
                selected: store.sessionsShowAll,
                onTap: () => store.loadSessions(all: true),
              ),
            ],
            if (store.can('sessions.revoke'))
              GlassButton(
                label: 'Sign out everywhere',
                icon: Icons.logout_rounded,
                variant: GlassButtonVariant.ghost,
                onPressed: () => _revokeAllMine(context),
              ),
          ],
        ),
        if (store.sessions.loading && store.sessions.data != null) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(minHeight: 2),
        ],
        Expanded(
          child: _loadable(store.sessions, store.loadSessions, 'sessions', (list) {
            if (list.isEmpty) {
              return const GlassMessage(icon: Icons.devices_rounded, title: 'No sessions');
            }
            return ListView.separated(
              padding: const EdgeInsets.only(top: 12),
              itemCount: list.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final s = list[i];
                final own = s.uid == store.identity?.uid;
                final canRevoke = s.active && (own || store.can('sessions.revoke'));
                return _rowBox(
                  child: Row(
                    children: [
                      Icon(
                        s.active ? Icons.devices_rounded : Icons.history_rounded,
                        color: s.active ? GlassTokens.accent : GlassTokens.textMuted,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(deviceLabel(s.userAgent), style: const TextStyle(fontWeight: FontWeight.w700)),
                                if (s.current) const GlassBadge(label: 'This session', color: GlassTokens.accent),
                                GlassBadge(
                                  label: s.statusLabel,
                                  color: s.active ? GlassTokens.success : GlassTokens.textMuted,
                                ),
                              ],
                            ),
                            if (store.sessionsShowAll)
                              Text(s.email ?? s.uid, style: const TextStyle(fontSize: 13)),
                            const SizedBox(height: 2),
                            Text(
                              [
                                'Started ${formatWhen(s.createdAt)}',
                                'last active ${formatWhen(s.lastSeenAt)}',
                                if (s.active) 'expires ${formatWhen(s.expiresAt)}',
                                if (s.revokedAt != null) 'ended ${formatWhen(s.revokedAt)}',
                                if (s.ip != null) 'IP ${s.ip}',
                              ].join(' · '),
                              style: _muted,
                            ),
                          ],
                        ),
                      ),
                      if (canRevoke)
                        GlassIconButton(
                          icon: Icons.block_rounded,
                          tooltip: s.current ? 'End this session' : 'Revoke session',
                          color: GlassTokens.danger,
                          onPressed: () => _revoke(context, s),
                        ),
                    ],
                  ),
                );
              },
            );
          }),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Administrators
// ---------------------------------------------------------------------------

class _Admins extends StatelessWidget {
  const _Admins({required this.store});

  final AdminStore store;

  /// Roles this admin may hand out: Super Admin and Admin need roles.manage.
  List<String> get _grantable => [
        for (final r in roleOrder)
          if (store.can('roles.manage') || !(r == 'SUPER_ADMIN' || r == 'ADMIN')) r,
      ];

  bool _canChange(AdminAccount a) =>
      store.can('admins.manage') &&
      !a.isYou &&
      !a.bootstrap &&
      (store.can('roles.manage') || !a.roles.any((r) => r == 'SUPER_ADMIN' || r == 'ADMIN'));

  Future<void> _add(BuildContext context) async {
    final added = await showGlassDialog<bool>(
      context: context,
      title: 'Add administrator',
      maxWidth: 520,
      dismissible: false,
      content: _AdminEditor(store: store, grantable: _grantable),
    );
    if (added == true && context.mounted) showGlassToast(context, 'Administrator added');
  }

  Future<void> _editRoles(BuildContext context, AdminAccount a) async {
    final saved = await showGlassDialog<bool>(
      context: context,
      title: 'Roles of ${a.email ?? a.uid}',
      maxWidth: 520,
      dismissible: false,
      content: _AdminEditor(store: store, grantable: _grantable, account: a),
    );
    if (saved == true && context.mounted) showGlassToast(context, 'Roles saved');
  }

  Future<void> _toggleSuspend(BuildContext context, AdminAccount a) async {
    final suspend = a.status == 'active';
    if (suspend) {
      final ok = await confirmGlass(
        context,
        title: 'Suspend administrator',
        message: 'Suspend ${a.email ?? a.uid}? Their sessions end at once and they cannot sign in '
            'to the admin console until restored.',
        confirmLabel: 'Suspend',
        icon: Icons.pause_circle_outline,
      );
      if (!ok || !context.mounted) return;
    }
    await _act(
      context,
      () => store.updateAdmin(a, status: suspend ? 'suspended' : 'active'),
      suspend ? 'Administrator suspended' : 'Administrator restored',
    );
  }

  Future<void> _revokeSessions(BuildContext context, AdminAccount a) async {
    final ok = await confirmGlass(
      context,
      title: 'Revoke sessions',
      message: 'Sign ${a.email ?? a.uid} out of every device?',
      confirmLabel: 'Revoke all',
      icon: Icons.block_rounded,
    );
    if (ok && context.mounted) {
      await _act(context, () => store.revokeAllSessions(a.uid), 'Sessions revoked');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (store.can('admins.manage'))
              GlassButton(label: 'Add administrator', icon: Icons.person_add_alt_rounded, onPressed: () => _add(context)),
            const Text(
              'Administrators sign in with their own LearnLite Firebase account. Add them by Firebase UID.',
              style: _muted,
            ),
          ],
        ),
        Expanded(
          child: _loadable(store.admins, store.loadAdmins, 'administrators', (list) {
            return ListView.separated(
              padding: const EdgeInsets.only(top: 12),
              itemCount: list.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final a = list[i];
                final change = _canChange(a);
                return _rowBox(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(a.email ?? a.uid, style: const TextStyle(fontWeight: FontWeight.w700)),
                                if (a.isYou) const GlassBadge(label: 'You', color: GlassTokens.accent),
                                for (final r in a.roles) GlassBadge(label: roleLabel(r), color: GlassTokens.accent),
                                if (a.status != 'active')
                                  GlassBadge(
                                    label: a.status == 'removed' ? 'Removed from server list' : 'Suspended',
                                    color: GlassTokens.danger,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              [
                                if (a.email != null) 'UID ${a.uid}',
                                a.bootstrap ? 'Set by FIREBASE_ADMIN_UIDS' : 'Added in console',
                                'last sign-in ${formatWhen(a.lastLoginAt)}',
                                '${a.activeSessions} active session${a.activeSessions == 1 ? '' : 's'}',
                              ].join(' · '),
                              style: _muted,
                            ),
                          ],
                        ),
                      ),
                      if (change) ...[
                        GlassIconButton(
                          icon: Icons.manage_accounts_outlined,
                          tooltip: 'Change roles',
                          onPressed: () => _editRoles(context, a),
                        ),
                        const SizedBox(width: 8),
                        GlassIconButton(
                          icon: a.status == 'active' ? Icons.pause_circle_outline : Icons.play_circle_outline,
                          tooltip: a.status == 'active' ? 'Suspend' : 'Restore',
                          color: a.status == 'active' ? GlassTokens.danger : GlassTokens.success,
                          onPressed: () => _toggleSuspend(context, a),
                        ),
                      ],
                      if (!a.isYou && a.activeSessions > 0 && store.can('sessions.revoke') &&
                          (store.can('roles.manage') || !a.roles.any((r) => r == 'SUPER_ADMIN' || r == 'ADMIN'))) ...[
                        const SizedBox(width: 8),
                        GlassIconButton(
                          icon: Icons.block_rounded,
                          tooltip: 'Revoke all sessions',
                          color: GlassTokens.danger,
                          onPressed: () => _revokeSessions(context, a),
                        ),
                      ],
                    ],
                  ),
                );
              },
            );
          }),
        ),
      ],
    );
  }
}

/// Adds an administrator, or changes the roles of [account].
class _AdminEditor extends StatefulWidget {
  const _AdminEditor({required this.store, required this.grantable, this.account});

  final AdminStore store;
  final List<String> grantable;
  final AdminAccount? account;

  @override
  State<_AdminEditor> createState() => _AdminEditorState();
}

class _AdminEditorState extends State<_AdminEditor> {
  final _formKey = GlobalKey<FormState>();
  final _uid = TextEditingController();
  final _email = TextEditingController();
  late final Set<String> _roles = {...?widget.account?.roles};
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _uid.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_roles.isEmpty) {
      setState(() => _error = 'Choose at least one role.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final roles = [for (final r in roleOrder) if (_roles.contains(r)) r];
    try {
      final a = widget.account;
      if (a == null) {
        await widget.store.createAdmin(uid: _uid.text, email: _email.text, roles: roles);
      } else {
        await widget.store.updateAdmin(a, roles: roles);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = plainErrorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final adding = widget.account == null;
    return Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (adding) ...[
            GlassTextField(
              controller: _uid,
              label: 'Firebase UID *',
              icon: Icons.fingerprint_rounded,
              validator: (v) => RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(v?.trim() ?? '')
                  ? null
                  : 'Enter the account\'s Firebase UID (Settings shows your own).',
            ),
            const SizedBox(height: 10),
            GlassTextField(controller: _email, label: 'Email (for display)', icon: Icons.alternate_email),
            const SizedBox(height: 14),
          ],
          const Text('Roles', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          for (final r in widget.grantable)
            CheckboxListTile(
              value: _roles.contains(r),
              onChanged: _saving
                  ? null
                  : (v) => setState(() => v == true ? _roles.add(r) : _roles.remove(r)),
              title: Text(roleLabel(r)),
              subtitle: Text(roleInfo[r]?.$2 ?? '', style: _muted),
              activeColor: GlassTokens.accent,
              checkColor: GlassTokens.surface,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
            ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: GlassTokens.danger)),
          ],
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 10,
            children: [
              GlassButton(
                label: 'Cancel',
                variant: GlassButtonVariant.ghost,
                onPressed: _saving ? null : () => Navigator.of(context).pop(false),
              ),
              GlassButton(
                label: _saving ? 'Saving…' : (adding ? 'Add administrator' : 'Save roles'),
                icon: Icons.check_rounded,
                onPressed: _saving ? null : _save,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Audit log
// ---------------------------------------------------------------------------

class _Audit extends StatelessWidget {
  const _Audit({required this.store});

  final AdminStore store;

  @override
  Widget build(BuildContext context) {
    final names = {for (final a in store.admins.data ?? const <AdminAccount>[]) a.uid: a.email ?? a.uid};
    final check = store.auditCheck;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final (value, label) in const [
              ('', 'All'),
              ('success', 'Success'),
              ('failure', 'Failed'),
              ('denied', 'Denied'),
            ])
              GlassChip(
                label: label,
                selected: store.auditOutcome == value,
                onTap: () => store.loadAudit(outcome: value),
              ),
            GlassButton(
              label: check.loading ? 'Checking…' : 'Check integrity',
              icon: Icons.fact_check_outlined,
              variant: GlassButtonVariant.ghost,
              onPressed: check.loading ? null : store.verifyAudit,
            ),
          ],
        ),
        if (check.data != null || check.error != null) ...[
          const SizedBox(height: 10),
          _rowBox(
            child: Row(
              children: [
                Icon(
                  check.data?.ok == true ? Icons.verified_user_outlined : Icons.gpp_bad_outlined,
                  color: check.data?.ok == true ? GlassTokens.success : GlassTokens.danger,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    check.error ??
                        (check.data!.ok
                            ? 'All ${check.data!.checked} records check out: none changed, missing or reordered.'
                            : 'Problem at record ${check.data!.firstBadSeq ?? '?'}: ${check.data!.problem}'),
                  ),
                ),
              ],
            ),
          ),
        ],
        Expanded(
          child: _loadable(store.audit, store.loadAudit, 'the audit log', (page) {
            if (page.items.isEmpty) {
              return const GlassMessage(icon: Icons.receipt_long_outlined, title: 'No records in this filter');
            }
            return ListView.separated(
              padding: const EdgeInsets.only(top: 12),
              itemCount: page.items.length + 1,
              separatorBuilder: (_, _) => Divider(color: GlassTokens.overlay.withValues(alpha: 0.06), height: 1),
              itemBuilder: (_, i) {
                if (i == page.items.length) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Center(
                      child: page.nextBeforeSeq == null
                          ? const Text('Start of the log', style: _muted)
                          : GlassButton(
                              label: store.audit.loading ? 'Loading…' : 'Load older records',
                              variant: GlassButtonVariant.ghost,
                              onPressed: store.audit.loading ? null : () => store.loadAudit(more: true),
                            ),
                    ),
                  );
                }
                final r = page.items[i];
                final actor = r.actorUid == null ? 'System' : names[r.actorUid] ?? r.actorUid!;
                final reason = r.detail['reason'];
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 44, child: Text('#${r.seq}', style: _muted)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(actionLabel(r.action), style: const TextStyle(fontWeight: FontWeight.w600)),
                                if (r.outcome != 'success')
                                  GlassBadge(label: r.outcome, color: _outcomeColor(r.outcome)),
                              ],
                            ),
                            Text(
                              [
                                formatWhen(r.createdAt),
                                actor,
                                if (r.targetType != null) '${r.targetType} ${r.targetId ?? ''}'.trim(),
                                if (reason is String) 'reason: $reason',
                              ].join(' · '),
                              style: _muted,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          }),
        ),
      ],
    );
  }
}
