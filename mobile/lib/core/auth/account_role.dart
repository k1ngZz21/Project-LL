import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../app_log.dart';

/// What the LearnLite server says a signed-in account is, after the shared
/// Firebase sign-in. Roles come only from the server's registry
/// (`GET /auth/role`); the app never decides them and never trusts a role
/// stored on the device. Every admin request is checked again on the server.
@immutable
class AccountRole {
  const AccountRole({
    required this.uid,
    required this.isAdmin,
    required this.status,
    this.roles = const [],
    this.permissions = const {},
  });

  /// A learner: signed in, no administrator role.
  const AccountRole.learner(this.uid)
      : isAdmin = false,
        status = 'learner',
        roles = const [],
        permissions = const {};

  factory AccountRole.fromJson(Map<String, dynamic> json) => AccountRole(
        uid: json['uid'] as String? ?? '',
        isAdmin: json['is_admin'] == true,
        status: json['status'] as String? ?? 'learner',
        roles: [for (final r in (json['roles'] as List? ?? const [])) '$r'],
        permissions: {for (final p in (json['permissions'] as List? ?? const [])) '$p'},
      );

  final String uid;
  final bool isAdmin;

  /// `active` (administrator), `suspended`, or `learner`.
  final String status;
  final List<String> roles;
  final Set<String> permissions;

  bool get isSuperAdmin => roles.contains('SUPER_ADMIN');
  bool get isSuspended => status == 'suspended';

  /// The highest role, for display ("Super Admin", "Admin", "Analyst", ...).
  String get label {
    if (!isAdmin) return isSuspended ? 'Suspended administrator' : 'Learner';
    for (final role in const ['SUPER_ADMIN', 'ADMIN', 'CONTENT_MANAGER', 'MODERATOR', 'ANALYST']) {
      if (roles.contains(role)) return roleLabel(role);
    }
    return roles.isEmpty ? 'Administrator' : roleLabel(roles.first);
  }

  static String roleLabel(String role) => switch (role) {
        'SUPER_ADMIN' => 'Super Admin',
        'ADMIN' => 'Admin',
        'CONTENT_MANAGER' => 'Content Manager',
        'MODERATOR' => 'Moderator',
        'ANALYST' => 'Analyst',
        _ => role,
      };
}

/// Shown when the classroom server reports that an administrator has
/// deactivated this account. Same text as the server's message.
const accountDeactivatedMessage =
    'This LearnLite account has been deactivated. Contact your teacher or '
    'the LearnLite administrator.';

/// Response header the server sets on every refusal of a deactivated
/// account (`learner_security.ACCOUNT_STATUS_HEADER`, lower case as the
/// http package reports it).
const accountStatusHeader = 'x-learnlite-account-status';

/// Why the role could not be read. Routing then falls back to the learner
/// view, which never needs the server, unless [isDeactivated].
class AccountRoleFailure implements Exception {
  const AccountRoleFailure(
    this.message, {
    this.statusCode,
    this.isNetwork = false,
    this.isDeactivated = false,
  });
  final String message;
  final int? statusCode;

  /// The server refused the account because an administrator deactivated
  /// it. The app then shows only a notice and the sign-out button.
  final bool isDeactivated;

  /// True when the server was not reached or did not answer in time (no
  /// connection, a blocked cross-origin request in the browser, a timeout).
  /// The account may still be an administrator; it is just not known.
  final bool isNetwork;

  @override
  String toString() => message;
}

/// Why administrator access was not confirmed after sign-in
/// ([AdminAccess.adminAccessProblem]).
@immutable
class AdminAccessProblem {
  const AdminAccessProblem(
    this.message, {
    this.isNetwork = false,
    this.openingDashboard = false,
  });

  /// Shown to the person signed in.
  final String message;

  /// The server was not reached; the role is unknown, not refused.
  final bool isNetwork;

  /// The role was confirmed, but the admin dashboard (its server session)
  /// could not be opened or was ended by the server.
  final bool openingDashboard;
}

/// Reads [AccountRole] from the classroom server with the account's Firebase
/// ID token. Used by the student build to send administrators to the admin
/// dashboard after the shared sign-in.
class AccountRoleClient {
  AccountRoleClient({
    required String apiBaseUrl,
    required this.idToken,
    http.Client? client,
    this.timeout = const Duration(seconds: 6),
  })  : _base = apiBaseUrl.trim().endsWith('/')
            ? apiBaseUrl.trim().substring(0, apiBaseUrl.trim().length - 1)
            : apiBaseUrl.trim(),
        _client = client ?? http.Client();

  final String _base;
  final Future<String?> Function() idToken;
  final http.Client _client;
  final Duration timeout;

  bool get isConfigured => _base.isNotEmpty;

  Future<AccountRole> fetch() async {
    if (!isConfigured) {
      throw const AccountRoleFailure('The classroom server is not configured in this build.');
    }
    // Bounded too: on a poor connection a Firebase token refresh can wait
    // indefinitely, which held the learner on the startup screen even though
    // lessons work offline.
    final String? token;
    try {
      token = await idToken().timeout(timeout);
    } on TimeoutException {
      throw const AccountRoleFailure(
        'Signing in took too long. Check your internet connection.',
        isNetwork: true,
      );
    }
    if (token == null || token.isEmpty) {
      throw const AccountRoleFailure('Sign in again.');
    }
    final http.Response response;
    try {
      response = await _client
          .get(
            Uri.parse('$_base/auth/role'),
            headers: {'Authorization': 'Bearer $token', 'Accept': 'application/json'},
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const AccountRoleFailure('The classroom server did not answer in time.',
          isNetwork: true);
    } catch (error) {
      // In a browser this is also what a request blocked by CORS looks like:
      // the page never sees the server's answer.
      appLog('LearnLite: role check failed (${error.runtimeType})');
      throw const AccountRoleFailure('The classroom server could not be reached.',
          isNetwork: true);
    }
    final status = response.statusCode;
    if (status == 401) {
      throw const AccountRoleFailure(
        'The classroom server could not confirm your sign-in. Sign out and sign in again.',
        statusCode: 401,
      );
    }
    if (status == 403 && response.headers[accountStatusHeader] == 'deactivated') {
      throw const AccountRoleFailure(
        accountDeactivatedMessage,
        statusCode: 403,
        isDeactivated: true,
      );
    }
    if (status == 403) {
      throw const AccountRoleFailure('Verify your email before continuing.', statusCode: 403);
    }
    if (status == 404) {
      // An older server without role detection: nobody is treated as admin.
      throw const AccountRoleFailure('This classroom server does not support role detection.',
          statusCode: 404);
    }
    if (status == 429) {
      throw const AccountRoleFailure('The classroom server is busy. Wait a minute and try again.',
          statusCode: 429);
    }
    if (status != 200) {
      // 503 carries a reason worth showing (for example: the server cannot
      // reach Google to check sign-ins). Other errors get a generic message.
      final detail = status == 503 ? _detail(response.body) : null;
      throw AccountRoleFailure(
        detail ?? 'The classroom server refused the role check (error $status).',
        statusCode: status,
      );
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return AccountRole.fromJson(decoded);
    } on FormatException {
      throw const AccountRoleFailure('The classroom server sent an invalid answer.');
    }
  }

  /// Records a sign-in or sign-out of this account on the classroom server
  /// (`POST /auth/sign-in-events`). The server takes the account and the
  /// sign-in time from the verified token, so sending the same sign-in again
  /// changes nothing. Best effort: returns false on any problem and never
  /// throws, so signing in or out never waits on the server.
  Future<bool> recordSignInEvent(String kind) async {
    if (!isConfigured || (kind != 'sign_in' && kind != 'sign_out')) return false;
    try {
      final token = await idToken().timeout(timeout);
      if (token == null || token.isEmpty) return false;
      final response = await _client
          .post(
            Uri.parse('$_base/auth/sign-in-events'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'kind': kind}),
          )
          .timeout(timeout);
      return response.statusCode == 200;
    } catch (error) {
      appLog('LearnLite: $kind record not sent (${error.runtimeType})');
      return false;
    }
  }

  /// The server's `detail` text, if the body is FastAPI's error shape and
  /// the text is short enough to show.
  static String? _detail(String body) {
    try {
      final decoded = jsonDecode(body);
      final detail = decoded is Map ? decoded['detail'] : null;
      if (detail is String && detail.isNotEmpty && detail.length <= 300) return detail;
    } on FormatException {
      // Not JSON.
    }
    return null;
  }
}

/// The signed-in account's role in the student build, and how to open the
/// admin dashboard. Set by the role router after sign-in; read by Settings.
/// Only a convenience for showing the entry: the dashboard itself opens only
/// after the server starts an admin session.
abstract final class AdminAccess {
  static final ValueNotifier<AccountRole?> role = ValueNotifier(null);
  static VoidCallback? openDashboard;

  /// Why this build could not ask the classroom server for the role (for
  /// example no LEARNLITE_API_BASE_URL at build time), or null. Settings
  /// shows it once; dismissing it sets it back to null. It never changes
  /// routing: the learner view opens either way.
  static final ValueNotifier<String?> roleCheckUnavailable = ValueNotifier(null);

  /// Why administrator access could not be confirmed on this sign-in: the
  /// role check failed (server unreachable, blocked, refused), the account
  /// is a suspended administrator, or the server refused to start the admin
  /// session. Null when there is no problem. It never grants anything: the
  /// learner view stays open and no admin entry is shown until the server
  /// confirms the role and starts a session. Settings shows it with
  /// [retryAdminAccess].
  static final ValueNotifier<AdminAccessProblem?> adminAccessProblem = ValueNotifier(null);

  /// Checks the role again (and opens the admin dashboard if the server now
  /// confirms it), or null when there is nothing to retry.
  static Future<void> Function()? retryAdminAccess;

  static void clear() {
    role.value = null;
    openDashboard = null;
    roleCheckUnavailable.value = null;
    adminAccessProblem.value = null;
    retryAdminAccess = null;
  }
}
