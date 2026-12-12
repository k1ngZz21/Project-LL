import 'dart:async';

import 'package:flutter/material.dart';

import '../../admin/data/admin_store.dart';
import '../../admin/glassy/glassy.dart';
import '../../admin/learnlite/learnlite_api.dart' show ApiException;
import 'auth_models.dart' show AuthFailure;
import '../../admin/screens/admin_shell.dart';
import '../../admin/screens/confirm_password_dialog.dart';
import '../../core/app_log.dart';
import '../../core/auth/account_role.dart';
import '../../core/startup/startup_progress.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/learnlite_button.dart';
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
/// fully offline. When the server reports that the account was deactivated,
/// only a notice and the sign-out button are shown: nothing that uses the
/// server opens, and the server refuses the account on every request anyway.
class RoleRouter extends StatefulWidget {
  const RoleRouter({
    required this.uid,
    required this.learnerView,
    required this.roleClient,
    required this.adminStoreFactory,
    this.startup,
    this.roleUnavailableReason,
    this.onSignOut,
    this.recheckAfter = const Duration(seconds: 60),
    this.clock = DateTime.now,
    super.key,
  });

  /// When the app comes back to the foreground and at least this long has
  /// passed since the last role check, the server is asked again: a role
  /// removed, a suspension or a deactivation in the meantime takes effect
  /// without a restart. See [_RoleRouterState._recheck].
  final Duration recheckAfter;

  /// The current time; tests replace it.
  final DateTime Function() clock;

  /// Shown when the server reports the administrator account as suspended.
  static const suspendedMessage =
      'This administrator account is suspended. Ask a Super Admin to '
      'restore it.';

  /// Shown when an administrator's role was removed while the app was open.
  static const roleRemovedMessage =
      'This account no longer has administrator access on the server.';

  /// Signs out; offered on the notice for a deactivated account.
  final Future<void> Function()? onSignOut;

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

enum _Mode { checking, learner, openingAdmin, admin, deactivated }

class _RoleRouterState extends State<RoleRouter> {
  late _Mode _mode;
  AdminStore? _store;
  AccountRole? _role;
  late final AppLifecycleListener _lifecycle;

  /// When the role was last asked from the server; null before the first
  /// check or without a server.
  DateTime? _checkedAt;
  bool _rechecking = false;

  @override
  void initState() {
    super.initState();
    AdminAccess.clear();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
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
    _lifecycle.dispose();
    AdminAccess.clear();
    _store?.removeListener(_onStore);
    _store?.dispose();
    super.dispose();
  }

  Future<void> _check(AccountRoleClient client) async {
    _checkedAt = widget.clock();
    AdminAccess.adminAccessProblem.value = null;
    AdminAccess.retryAdminAccess = null;
    AdminAccessProblem? problem;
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
      // The server accepted the account: record this sign-in. Best effort;
      // the same sign-in sent again on the next start is recorded once.
      unawaited(client.recordSignInEvent('sign_in'));
      if (role.isAdmin) {
        // The Settings entry (openDashboard) is offered only once the server
        // has also started an admin session; see _openAdmin.
        await _openAdmin();
        widget.startup?.complete(StartupProgress.role);
        return;
      }
      if (role.isSuspended) {
        problem = const AdminAccessProblem(RoleRouter.suspendedMessage);
      }
    } on AccountRoleFailure catch (failure) {
      if (failure.isDeactivated) {
        widget.startup?.complete(StartupProgress.role);
        if (mounted) setState(() => _mode = _Mode.deactivated);
        return;
      }
      problem = AdminAccessProblem(
        failure.message,
        isNetwork: failure.isNetwork,
      );
    } catch (error) {
      appLog('LearnLite: role check failed: ${error.runtimeType}');
      problem = const AdminAccessProblem(
        'Administrator access could not be checked.',
      );
    }
    // The learner dashboard opens either way; it works offline. Nobody is
    // treated as an administrator unless the server confirmed the role and
    // started a session. A problem is recorded (and shown) instead of being
    // dropped, so an administrator is never moved to the learner view
    // without being told why.
    widget.startup?.complete(StartupProgress.role);
    if (!mounted) return;
    setState(() => _mode = _Mode.learner);
    if (problem != null) {
      _report(problem, retry: () => _retry(client));
    }
  }

  /// Back in the foreground: asks the server for the role again when the
  /// last check is older than [RoleRouter.recheckAfter]. Not while a check
  /// or the dashboard's opening is already running, and not after a
  /// deactivation (only Sign out is left then).
  void _onResume() {
    final client = widget.roleClient;
    if (client == null || !client.isConfigured || _rechecking) return;
    if (_mode != _Mode.learner && _mode != _Mode.admin) return;
    final last = _checkedAt;
    if (last != null && widget.clock().difference(last) < widget.recheckAfter) {
      return;
    }
    unawaited(_recheck(client));
  }

  /// The role check on resume. The screen stays as it is while it runs.
  ///
  /// - Deactivated: the dashboard is left and only the notice remains.
  /// - Role removed or account suspended while on the admin dashboard: the
  ///   dashboard is left (its server session ended) and the reason is shown.
  /// - Still an administrator on the dashboard: the admin session is checked
  ///   too (`whoAmI`); a session the server refuses ends with its reason.
  /// - A learner who became an administrator: the dashboard opens through
  ///   the normal session start (the server decides once more).
  /// - Server unreachable or any other failure: nothing new is granted and
  ///   nothing is taken away. The server checks every admin request anyway.
  Future<void> _recheck(AccountRoleClient client) async {
    _rechecking = true;
    _checkedAt = widget.clock();
    try {
      final AccountRole role;
      try {
        role = await client.fetch();
      } on AccountRoleFailure catch (failure) {
        if (!mounted) return;
        if (failure.isDeactivated) {
          final wasAdmin = _mode == _Mode.admin;
          setState(() => _mode = _Mode.deactivated);
          if (wasAdmin) _store?.leaveDashboard();
          ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
          AdminAccess.openDashboard = null;
          AdminAccess.role.value = null;
        } else {
          appLog('LearnLite: role re-check failed: ${failure.message}');
        }
        return;
      } catch (error) {
        appLog('LearnLite: role re-check failed: ${error.runtimeType}');
        return;
      }
      if (!mounted) return;
      if (role.uid.isNotEmpty && role.uid != widget.uid) {
        if (_mode == _Mode.admin) {
          _endAdmin(
            const AdminAccessProblem(
              'The role answer was for another account.',
              openingDashboard: true,
            ),
            client,
          );
        }
        return;
      }
      final wasAdmin = _role?.isAdmin == true;
      _role = role;
      AdminAccess.role.value = role;
      if (!role.isAdmin) {
        AdminAccess.openDashboard = null;
        final problem = role.isSuspended
            ? const AdminAccessProblem(
                RoleRouter.suspendedMessage,
                openingDashboard: true,
              )
            : wasAdmin
            ? const AdminAccessProblem(
                RoleRouter.roleRemovedMessage,
                openingDashboard: true,
              )
            : null;
        if (_mode == _Mode.admin) {
          _endAdmin(
            problem ?? const AdminAccessProblem(RoleRouter.roleRemovedMessage),
            client,
          );
        } else if (problem != null) {
          _report(problem, retry: () => _retry(client));
        }
        return;
      }
      if (_mode == _Mode.admin) {
        await _store?.refreshIdentity();
      } else if (!wasAdmin) {
        await _openAdmin();
      }
    } finally {
      _rechecking = false;
    }
  }

  /// Leaves the admin dashboard because the server no longer allows it, and
  /// shows why. The admin session on the server is ended too.
  void _endAdmin(AdminAccessProblem problem, AccountRoleClient client) {
    // The mode changes first, so the store's sign-out notice (_onStore) does
    // not report a second, reasonless message.
    setState(() => _mode = _Mode.learner);
    _store?.leaveDashboard();
    AdminAccess.openDashboard = null;
    // Notices from the dashboard (such as "Signed in as administrator") are
    // no longer true and would hold this one back in the queue.
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    _report(problem, retry: () => _retry(client));
  }

  /// "Check again" from Settings: the role check runs once more.
  Future<void> _retry(AccountRoleClient client) async {
    if (!mounted || _mode != _Mode.learner) return;
    setState(() => _mode = _Mode.checking);
    await _check(client);
  }

  Future<void> _openAdmin() async {
    if (!mounted || _mode == _Mode.openingAdmin || _mode == _Mode.admin) return;
    setState(() => _mode = _Mode.openingAdmin);
    final store = _store ??= widget.adminStoreFactory()..addListener(_onStore);
    Object? failure;
    try {
      await store.continueWithSignedInAccount();
    } catch (error) {
      failure = error;
    }
    // The server opens the admin dashboard only for a password typed in the
    // last few minutes; a sign-in kept on this device from earlier must be
    // confirmed first.
    if (failure is ApiException && failure.isReauthRequired && mounted) {
      final email = await store.signedInEmail();
      if (!mounted) return;
      // The prompt is shown over the learner view, which stays usable.
      setState(() => _mode = _Mode.learner);
      final confirmed = await showConfirmPasswordDialog(
        context,
        email: email,
        confirm: store.confirmPasswordAndContinue,
      );
      if (confirmed) {
        failure = null;
      } else {
        failure = const ApiException(
          'Confirm your password to open the admin dashboard.',
          statusCode: 401,
        );
      }
    }
    if (!mounted) return;
    if (failure == null) {
      AdminAccess.adminAccessProblem.value = null;
      AdminAccess.retryAdminAccess = null;
      AdminAccess.openDashboard = _openAdmin;
      setState(() => _mode = _Mode.admin);
      return;
    }
    final error = failure;
    setState(() => _mode = _Mode.learner);
    appLog('LearnLite: admin dashboard did not open: $error');
    // ApiException and AuthFailure messages are written for people (for
    // example "Admin routes are off on the LearnLite server..."); anything
    // else gets a generic message, never raw exception text.
    final message = switch (error) {
      ApiException(:final message) => message,
      AuthFailure(:final message) => message,
      _ => 'Check your connection and try again.',
    };
    _report(
      AdminAccessProblem(
        message,
        isNetwork:
            (error is ApiException && error.statusCode == null) ||
            (error is AuthFailure && error.isOffline),
        openingDashboard: true,
      ),
      retry: _openAdmin,
    );
  }

  void _onStore() {
    final store = _store;
    if (store == null || !mounted) return;
    if (_mode == _Mode.admin &&
        store.authState != AdminAuthState.authenticated) {
      setState(() => _mode = _Mode.learner);
      // Leaving on purpose ("Learner view", sign-out) has no reason; an
      // ended, revoked or refused session does, and is shown.
      final reason = store.signOutReason;
      if (reason != null && reason.isNotEmpty) {
        ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
        _report(
          AdminAccessProblem(reason, openingDashboard: true),
          retry: _openAdmin,
        );
      }
    }
  }

  /// Records [problem] for Settings (with [retry]) and, unless it is only a
  /// missing connection, shows it at once. Connection failures are not
  /// announced on every start: a learner offline is the normal case, and
  /// Settings still explains it.
  void _report(
    AdminAccessProblem problem, {
    required Future<void> Function() retry,
  }) {
    appLog('LearnLite: admin access not confirmed: ${problem.message}');
    AdminAccess.adminAccessProblem.value = problem;
    AdminAccess.retryAdminAccess = retry;
    if (problem.isNetwork && !problem.openingDashboard) return;
    // After the learner view (and its Scaffold) is built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          key: const ValueKey('admin-access-problem'),
          content: TrText(
            problem.openingDashboard
                ? 'The admin dashboard could not be opened: {reason}'
                : 'Administrator access could not be confirmed: {reason}',
            args: {'reason': problem.message},
          ),
        ),
      );
    });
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
      case _Mode.deactivated:
        return _DeactivatedNotice(onSignOut: widget.onSignOut);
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

/// Shown instead of the dashboards when an administrator has deactivated the
/// account. Plain text only; no technical details.
class _DeactivatedNotice extends StatefulWidget {
  const _DeactivatedNotice({required this.onSignOut});
  final Future<void> Function()? onSignOut;

  @override
  State<_DeactivatedNotice> createState() => _DeactivatedNoticeState();
}

class _DeactivatedNoticeState extends State<_DeactivatedNotice> {
  bool _signingOut = false;

  Future<void> _signOut() async {
    final signOut = widget.onSignOut;
    if (signOut == null || _signingOut) return;
    setState(() => _signingOut = true);
    try {
      await signOut();
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    key: const ValueKey('account-deactivated'),
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: EmptyState(
            icon: Icons.lock_outline_rounded,
            title: 'Account deactivated',
            message: accountDeactivatedMessage,
            action: widget.onSignOut == null
                ? null
                : LearnLiteButton(
                    label: 'Sign out',
                    icon: Icons.logout_rounded,
                    isLoading: _signingOut,
                    onPressed: _signOut,
                  ),
          ),
        ),
      ),
    ),
  );
}
