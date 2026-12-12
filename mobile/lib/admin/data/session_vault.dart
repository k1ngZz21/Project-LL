import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'session_vault_platform_stub.dart'
    if (dart.library.js_interop) 'session_vault_platform_web.dart' as platform;

/// What is kept on the device so a still-valid admin session can be resumed
/// after the page reloads. Restoring never trusts this record on its own:
/// Firebase must still hold the same signed-in account (the firebase_auth
/// plugin persists it, and the stored UID must match), a fresh ID token must
/// be issued, and the backend must accept the session secret
/// (GET /admin/session) before the dashboard opens. Roles, permissions and
/// Firebase tokens are never stored here; roles always come from the server.
class StoredAdminSession {
  const StoredAdminSession({
    required this.uid,
    required this.email,
    required this.sessionSecret,
    required this.sessionId,
    required this.startedAt,
    required this.expiresAt,
    required this.idleTimeout,
    required this.lastActivity,
  });

  /// Version 1 (the separate admin app) also stored a Firebase refresh
  /// token. Those records are not read: the admin signs in once more.
  static const _version = 2;

  final String uid;
  final String email;
  final String sessionSecret;
  final String sessionId;
  final DateTime startedAt;
  final DateTime expiresAt;
  final Duration idleTimeout;
  final DateTime lastActivity;

  String encode() => jsonEncode({
        'v': _version,
        'uid': uid,
        'email': email,
        'session_secret': sessionSecret,
        'session_id': sessionId,
        'started_at': startedAt.toUtc().toIso8601String(),
        'expires_at': expiresAt.toUtc().toIso8601String(),
        'idle_minutes': idleTimeout.inMinutes,
        'last_activity': lastActivity.toUtc().toIso8601String(),
      });

  /// Null for anything unreadable, from another version, or incomplete.
  static StoredAdminSession? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      if (j is! Map || j['v'] != _version) return null;
      String s(String k) {
        final v = j[k];
        if (v is! String || v.isEmpty) throw const FormatException();
        return v;
      }

      return StoredAdminSession(
        uid: s('uid'),
        email: s('email'),
        sessionSecret: s('session_secret'),
        sessionId: s('session_id'),
        startedAt: DateTime.parse(s('started_at')).toLocal(),
        expiresAt: DateTime.parse(s('expires_at')).toLocal(),
        idleTimeout: Duration(minutes: (j['idle_minutes'] as num).toInt()),
        lastActivity: DateTime.parse(s('last_activity')).toLocal(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Device storage for [StoredAdminSession].
abstract class SessionVault {
  Future<StoredAdminSession?> read();
  Future<void> write(StoredAdminSession session);
  Future<void> clear();
}

/// The vault the admin console uses on this platform: the browser tab's
/// sessionStorage on the web ([platform.platformSessionVault]), app-private
/// storage elsewhere.
SessionVault defaultSessionVault() => platform.platformSessionVault();

/// App storage via shared_preferences (localStorage on the web), which
/// the app already uses. The record holds only the server session secret,
/// which is useless without the Firebase sign-in of the same account, is
/// limited by the server's idle and maximum session time, and can be
/// revoked from the Security Center.
class PrefsSessionVault implements SessionVault {
  static const _key = 'learnlite_admin_session';

  @override
  Future<StoredAdminSession?> read() async =>
      StoredAdminSession.decode((await SharedPreferences.getInstance()).getString(_key));

  @override
  Future<void> write(StoredAdminSession session) async =>
      (await SharedPreferences.getInstance()).setString(_key, session.encode());

  @override
  Future<void> clear() async => (await SharedPreferences.getInstance()).remove(_key);
}

/// In-memory vault: for tests, and as the stand-in when nothing may be kept.
class MemorySessionVault implements SessionVault {
  MemorySessionVault([this._value]);

  String? _value;

  /// The raw stored record (tests inspect it).
  String? get raw => _value;

  @override
  Future<StoredAdminSession?> read() async => StoredAdminSession.decode(_value);

  @override
  Future<void> write(StoredAdminSession session) async => _value = session.encode();

  @override
  Future<void> clear() async => _value = null;
}
