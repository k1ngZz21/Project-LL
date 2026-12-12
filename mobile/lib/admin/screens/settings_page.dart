import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/admin_store.dart';
import '../glassy/glassy.dart';
import '../learnlite/models.dart';
import 'admin_shell.dart' show RoleBadges, formatRemaining;
import 'security_page.dart' show formatWhen;

/// Permissions grouped the way the console is organised.
const _permissionGroups = [
  ('Content', ['dashboard.view', 'modules.view', 'modules.edit', 'modules.publish', 'modules.delete',
      'dictionary.view', 'dictionary.edit', 'dictionary.verify', 'dictionary.hide', 'resources.upload']),
  ('Learners', ['learners.view', 'learners.manage', 'incidents.view', 'incidents.manage',
      'notifications.send']),
  ('Security', ['admins.view', 'admins.manage', 'roles.manage', 'sessions.view_all', 'sessions.revoke',
      'audit.view', 'security.view', 'security.configure']),
];

const _permissionLabels = {
  'dashboard.view': 'See the dashboard',
  'modules.view': 'See modules',
  'modules.edit': 'Create and edit modules',
  'modules.publish': 'Publish modules',
  'modules.delete': 'Delete modules',
  'dictionary.view': 'See the dictionary',
  'dictionary.edit': 'Add and edit entries',
  'dictionary.verify': 'Verify entries',
  'dictionary.hide': 'Hide and restore entries',
  'resources.upload': 'Upload resources',
  'admins.view': 'See administrators',
  'admins.manage': 'Manage administrators',
  'roles.manage': 'Manage roles',
  'sessions.view_all': 'See all sessions',
  'sessions.revoke': 'Revoke sessions',
  'audit.view': 'Read the audit log',
  'security.view': 'Open the security overview',
  'security.configure': 'Change security settings',
  'learners.view': "See learners' progress",
  'learners.manage': 'Deactivate and reactivate learners',
  'incidents.view': 'Read security reports',
  'incidents.manage': 'Review and close security reports',
  'notifications.send': 'Send announcements',
};

/// Role, permissions and the current server session (Phase 2).
class _AccessPanel extends StatelessWidget {
  const _AccessPanel({required this.store, required this.row, required this.divider});

  final AdminStore store;
  final Widget Function(String, Widget) row;
  final Widget Function() divider;

  @override
  Widget build(BuildContext context) {
    final identity = store.identity!;
    final session = store.adminSession!;
    final remaining = store.sessionRemaining ?? Duration.zero;
    final idle = store.idleRemaining ?? Duration.zero;
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlassSectionTitle(
            'Your session and access',
            subtitle: 'Assigned by the LearnLite server',
            trailing: GlassButton(
              label: 'Reload roles',
              icon: Icons.sync_rounded,
              variant: GlassButtonVariant.ghost,
              onPressed: store.refreshIdentity,
            ),
          ),
          const SizedBox(height: 8),
          row('Role', RoleBadges(identity: identity)),
          for (final r in identity.roles)
            if (roleInfo[r] != null)
              Padding(
                padding: const EdgeInsets.only(left: 150, bottom: 4),
                child: Text(
                  '${roleLabel(r)}: ${roleInfo[r]!.$2}',
                  style: const TextStyle(color: GlassTokens.textMuted, fontSize: 12),
                ),
              ),
          if (identity.bootstrap)
            const Padding(
              padding: EdgeInsets.only(left: 150, bottom: 4),
              child: Text(
                'Granted by FIREBASE_ADMIN_UIDS on the server; it cannot be changed in this console.',
                style: TextStyle(color: GlassTokens.textMuted, fontSize: 12),
              ),
            ),
          divider(),
          row('Signed in', Text(formatWhen(session.startedAt))),
          divider(),
          row('Session ends', Text('${formatWhen(session.expiresAt)}  (in ${formatRemaining(remaining)})')),
          divider(),
          row(
            'Inactivity limit',
            Text('${session.idleTimeout.inMinutes} min without activity '
                '(${formatRemaining(idle)} left)'),
          ),
          divider(),
          row(
            'Session ID',
            SelectableText(
              session.id,
              style: const TextStyle(
                fontFamily: 'Consolas',
                fontFamilyFallback: ['Menlo', 'Roboto Mono', 'Courier New', 'monospace'],
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(height: 14),
          const Text('What you can do', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          for (final (group, perms) in _permissionGroups) ...[
            Text(group, style: const TextStyle(color: GlassTokens.textMuted, fontSize: 12)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final p in perms)
                  Semantics(
                    label: '${_permissionLabels[p]}: ${identity.can(p) ? 'allowed' : 'not allowed'}',
                    excludeSemantics: true,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          identity.can(p) ? Icons.check_circle_rounded : Icons.remove_circle_outline,
                          size: 14,
                          color: identity.can(p) ? GlassTokens.success : GlassTokens.textMuted,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            _permissionLabels[p] ?? p,
                            style: TextStyle(
                              fontSize: 12,
                              color: identity.can(p) ? GlassTokens.text : GlassTokens.textMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.store});

  final AdminStore store;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  @override
  void initState() {
    super.initState();
    final s = widget.store;
    if (s.health.data == null && !s.health.loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) s.checkHealth();
      });
    }
  }

  Widget _row(String label, Widget value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 150,
            child: Text(label, style: const TextStyle(color: GlassTokens.textMuted)),
          ),
          Expanded(child: value),
        ],
      ),
    );
  }

  Widget _divider() => Divider(color: GlassTokens.overlay.withValues(alpha: 0.08), height: 1);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final s = widget.store;
        final h = s.health;
        final session = s.session;
        final (statusColor, statusText) = h.loading
            ? (GlassTokens.textMuted, 'Checking…')
            : h.data?.ok == true
                ? (GlassTokens.success, 'Online')
                : (GlassTokens.danger, h.error ?? 'Unknown');
        return SingleChildScrollView(
          child: Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GlassPanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        GlassSectionTitle(
                          'LearnLite server',
                          subtitle: 'backend/learnlite_api in the LearnLite project',
                          trailing: GlassButton(
                            label: 'Check now',
                            icon: Icons.wifi_tethering_rounded,
                            variant: GlassButtonVariant.ghost,
                            onPressed: h.loading ? null : s.checkHealth,
                          ),
                        ),
                        const SizedBox(height: 8),
                        _row('Address', SelectableText(s.config.normalizedBaseUrl)),
                        _divider(),
                        _row(
                          'Status',
                          Row(
                            children: [
                              Icon(Icons.circle, size: 10, color: statusColor),
                              const SizedBox(width: 8),
                              Expanded(child: Text(statusText)),
                            ],
                          ),
                        ),
                        if (h.data != null) ...[
                          _divider(),
                          _row(
                            'Firebase sign-in',
                            Text(h.data!.firebaseEnabled ? 'Enabled' : 'Disabled (set FIREBASE_ENABLED=true)'),
                          ),
                          _divider(),
                          _row('Tutor model', Text(h.data!.model)),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (s.identity != null && s.adminSession != null) ...[
                    _AccessPanel(store: s, row: _row, divider: _divider),
                    const SizedBox(height: 16),
                  ],
                  GlassPanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const GlassSectionTitle('Account', subtitle: 'Firebase Authentication'),
                        const SizedBox(height: 8),
                        _row('Firebase project', Text(s.config.firebaseProjectId)),
                        _divider(),
                        _row('Email', Text(session?.email ?? '-')),
                        _divider(),
                        _row(
                          'UID',
                          Row(
                            children: [
                              Expanded(
                                child: SelectableText(
                                  session?.uid ?? '-',
                                  style: const TextStyle(
                                    fontFamily: 'Consolas',
                                    fontFamilyFallback: ['Menlo', 'Roboto Mono', 'Courier New', 'monospace'],
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              GlassIconButton(
                                icon: Icons.copy_rounded,
                                tooltip: 'Copy UID',
                                onPressed: session == null
                                    ? null
                                    : () {
                                        Clipboard.setData(ClipboardData(text: session.uid));
                                        showGlassToast(context, 'UID copied');
                                      },
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Align(
                          alignment: Alignment.centerRight,
                          child: GlassButton(
                            label: 'Sign out',
                            icon: Icons.logout_rounded,
                            variant: GlassButtonVariant.danger,
                            onPressed: s.signOut,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const GlassPanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        GlassSectionTitle('Where changes go'),
                        SizedBox(height: 10),
                        Text(
                          'Edits are saved in the LearnLite server database. Phones download '
                          'published modules and active dictionary entries through content '
                          'sync: automatically when a signed-in learner opens the app (at most '
                          'every 30 minutes), or with Downloads > Sync now. Unpublishing a '
                          'module or hiding an entry removes it from phones at their next sync; '
                          'learner progress is kept.',
                          style: TextStyle(color: GlassTokens.textMuted, height: 1.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
