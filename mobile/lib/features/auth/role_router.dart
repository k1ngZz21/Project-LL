import 'dart:async';

import 'package:flutter/material.dart';

import '../../admin/data/admin_store.dart';
import '../../admin/glassy/glassy.dart';
import '../../admin/screens/admin_shell.dart';
import '../../core/app_log.dart';
import '../../core/auth/account_role.dart';
import '../../core/startup/startup_progress.dart';
import '../../widgets/startup_screen.dart';
import '../../core/localization/app_language.dart';

/// After the one shared LearnLite sign-in, sends the account to its
/// dashboard: administrators (Super Admin, Admin, Analyst, ...) to the admin
/// dashboard, everyone else to the learner dashboard ([learnerView]).
///
/// The role is asked from the classroom server (`GET /auth/role`) and the
/// admin dashboard opens only after the server also starts an admin session
/// for the account, so a role can never be granted by this device. Without a
/// configured or reachable server the learner dashboard opens, which works
/// fully offline.
class RoleRouter extends StatefulWidget {
  const RoleRouter({
    required this.uid,
    required this.learnerView,
    required this.roleClient,
    required this.adminStoreFactory,
    this.startup,
    this.roleUnavailableReason,
    super.key,
  });

  final String uid;

  /// Why [roleClient] is null because of this build's configuration (for
  /// example a missing classroom server address), or null when there is no
  /// such problem. Logged and shown once in Settings; routing is unchanged.
  final String? roleUnavailableReason;
  final Widget learnerView;

  /// Null when this build has no usable classroom server address.
  final AccountRoleClient? roleClient;
  final AdminStore Function() adminStoreFactory;

  /// Startup progress; the role check is its last stage.
  final StartupProgress? startup;

  @override
  State<RoleRouter> createState() => _RoleRouterState();
}

enum _Mode { checking, learner, openingAdmin, admin }

class _RoleRouterState extends State<RoleRouter> {
  late _Mode _mode;
  AdminStore? _store;
  AccountRole? _role;

  @override
  void initState() {
    super.initState();
    AdminAccess.clear();
    final client = widget.roleClient;
    if (client == null || !client.isConfigured) {
      final reason =
          widget.roleUnavailableReason ??
          (client != null
              ? 'The classroom server is not configured in this build.'
              : null);
      if (reason != null) {
        appLog('LearnLite: role check skipped: $reason');
        AdminAccess.roleCheckUnavailable.value = reason;
      }
      _mode = _Mode.learner;
      widget.startup?.skip(StartupProgress.role);
    } else {
      _mode = _Mode.checking;
      widget.startup?.begin(StartupProgress.role);
      unawaited(_check(client));
    }
  }

  @override
  void dispose() {
    AdminAccess.clear();
    _store?.removeListener(_onStore);
    _store?.dispose();
    super.dispose();
  }

  Future<void> _check(AccountRoleClient client) async {
    try {
      final role = await client.fetch();
      if (!mounted) return;
      if (role.uid.isNotEmpty && role.uid != widget.uid) {
        throw const AccountRoleFailure(
          'The role answer was for another account.',
        );
      }
      _role = role;
      AdminAccess.role.value = role;
      if (role.isAdmin) {
        AdminAccess.openDashboard = _openAdmin;
        await _openAdmin();
        widget.startup?.complete(StartupProgress.role);
        return;
      }
    } catch (_) {
      // Server missing, offline or old, or no token: learner dashboard,
      // which works offline. Nobody is treated as an administrator.
    }
    widget.startup?.complete(StartupProgress.role);
    if (mounted) setState(() => _mode = _Mode.learner);
  }

  Future<void> _openAdmin() async {
    if (!mounted || _mode == _Mode.openingAdmin || _mode == _Mode.admin) return;
    setState(() => _mode = _Mode.openingAdmin);
    final store = _store ??= widget.adminStoreFactory()..addListener(_onStore);
    try {
      await store.continueWithSignedInAccount();
      if (mounted) setState(() => _mode = _Mode.admin);
    } catch (error) {
      if (!mounted) return;
      setState(() => _mode = _Mode.learner);
      appLog('LearnLite: admin dashboard did not open: $error');
      // After the learner view (and its Scaffold) is built.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: TrText(
              'The admin dashboard could not be opened. Check your '
              'connection and try again.',
            ),
          ),
        );
      });
    }
  }

  void _onStore() {
    final store = _store;
    if (store == null || !mounted) return;
    if (_mode == _Mode.admin &&
        store.authState != AdminAuthState.authenticated) {
      setState(() => _mode = _Mode.learner);
    }
  }

  void _leave() {
    _store?.leaveDashboard();
    setState(() => _mode = _Mode.learner);
  }

  @override
  Widget build(BuildContext context) {
    switch (_mode) {
      case _Mode.learner:
        return widget.learnerView;
      case _Mode.checking:
      case _Mode.openingAdmin:
        final startup = widget.startup;
        return StartupScreen(
          progress: startup == null || startup.finished ? null : startup,
          status: _mode == _Mode.openingAdmin
              ? 'Opening the admin dashboard…'
              : 'Checking your account…',
        );
      case _Mode.admin:
        return Theme(
          data: glassyTheme(),
          child: GlassBackground(
            child: Column(
              children: [
                _AdminBanner(role: _role, onLearnerView: _leave),
                Expanded(child: AdminShell(store: _store!)),
              ],
            ),
          ),
        );
    }
  }
}

class _AdminBanner extends StatelessWidget {
  const _AdminBanner({required this.role, required this.onLearnerView});
  final AccountRole? role;
  final VoidCallback onLearnerView;

  @override
  Widget build(BuildContext context) => Material(
    color: GlassTokens.panel,
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        child: Row(
          children: [
            const Icon(
              Icons.admin_panel_settings_rounded,
              size: 18,
              color: GlassTokens.accent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Admin dashboard · ${role?.label ?? 'Administrator'}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            TextButton.icon(
              onPressed: onLearnerView,
              icon: const Icon(Icons.school_rounded, size: 18),
              label: const TrText('Learner view'),
            ),
          ],
        ),
      ),
    ),
  );
}
