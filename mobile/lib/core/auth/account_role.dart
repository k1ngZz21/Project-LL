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

/// Why the role could not be read. Routing then falls back to the learner
/// view, which never needs the server.
class AccountRoleFailure implements Exception {
  const AccountRoleFailure(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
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
      throw const AccountRoleFailure('Signing in took too long. Check your internet connection.');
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
      throw const AccountRoleFailure('The classroom server did not answer in time.');
    } catch (error) {
      appLog('LearnLite: role check failed (${error.runtimeType})');
      throw const AccountRoleFailure('The classroom server could not be reached.');
    }
    if (response.statusCode == 403) {
      throw const AccountRoleFailure('Verify your email before continuing.', statusCode: 403);
    }
    if (response.statusCode == 404) {
      // An older server without role detection: nobody is treated as admin.
      throw const AccountRoleFailure('This classroom server does not support role detection.',
          statusCode: 404);
    }
    if (response.statusCode != 200) {
      throw AccountRoleFailure('The classroom server refused the role check.',
          statusCode: response.statusCode);
    }
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException();
      return AccountRole.fromJson(decoded);
    } on FormatException {
      throw const AccountRoleFailure('The classroom server sent an invalid answer.');
    }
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

  static void clear() {
    role.value = null;
    openDashboard = null;
    roleCheckUnavailable.value = null;
  }
}
